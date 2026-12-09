import json
import threading
import unittest
from datetime import date, datetime, timezone
from unittest.mock import AsyncMock, Mock

from identity_flows import (AuthenticatedSession, FlowExpired, FlowLimited,
                            FlowMissing, FlowNotReady, ReauthRequired,
                            VerificationFlows)
from send_identity import (IdentityDecision, IdentityError, IdentitySecrets,
                           NotEligible, VerifierUnavailable, WalletCancelled)


class Verifier:
    def __init__(self):
        self.started = 0
        self.fetched = 0
        self.result = None

    def start(self, *, source):
        self.started += 1
        return 'private-verifier-token', {
            'u': 'https://deltie.net/send-yivi/irma/session/wallet-token',
            'irmaqr': 'disclosing',
        }

    def decision(self, token, keys, *, minimum_age, today, source):
        assert token == 'private-verifier-token'
        self.fetched += 1
        self.age = minimum_age
        self.date = today
        if isinstance(self.result, Exception):
            raise self.result
        return self.result


class FlowTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.now = 10
        midnight = datetime(2026, 12, 4, 23, 0, tzinfo=timezone.utc)
        self.wall = midnight.timestamp()
        self.verifier = Verifier()
        self.broker = VerificationFlows(
            self.verifier, IdentitySecrets(b'a' * 32, b'b' * 32),
            minimum_age=21, capacity=3, now=lambda: self.now,
            wall_now=lambda: self.wall)
        self.owner = AuthenticatedSession('@alice:deltie.net', 'token-row-1')

    def poll(self, started, caller=None):
        return self.broker.poll(started['session_id'], started['flow_token'], caller=caller)

    def test_exact_v1_wire_shape_and_autonomous_verifier_fetch(self):
        started = self.broker.start('registration')
        self.assertEqual(set(started), {'session_id', 'flow_token', 'purpose',
                         'status', 'wallet', 'expires_at', 'poll_after_seconds'})
        self.assertEqual(started['expires_at'], '2026-12-04T23:05:00Z')
        self.assertEqual(started['wallet']['protocol'], 'irma')
        with self.assertRaises(FlowLimited):
            self.poll(started)
        self.now += 2
        self.assertEqual(self.poll(started)['status'], 'pending')
        self.assertEqual(self.verifier.fetched, 0)
        self.verifier.result = IdentityDecision(b'person', None, b'index', b'ciphertext')
        # No client poll is necessary for the verifier to finish.
        self.assertTrue(self.broker.refresh_one())
        self.assertEqual(self.verifier.age, 21)
        self.assertEqual(self.verifier.date, date(2026, 12, 5))
        redacted = self.poll(started)
        self.assertEqual(redacted['status'], 'ready')
        self.assertEqual(set(redacted), {'session_id', 'purpose', 'status', 'expires_at'})
        self.assertNotIn('private-verifier-token', json.dumps(started | redacted))
        self.assertFalse(self.broker.refresh_one())

    def test_fresh_auth_is_purpose_bound_single_use_and_session_bound(self):
        ticket = self.broker.issue_after_native_reauth(self.owner, 'verify_existing')
        same_account_other_token = AuthenticatedSession(self.owner.mxid, 'token-row-2')
        other_account = AuthenticatedSession('@bob:deltie.net', self.owner.token_session)
        for purpose, caller in [('replace_recovery_email', self.owner),
                                ('verify_existing', same_account_other_token),
                                ('verify_existing', other_account)]:
            with self.assertRaises(ReauthRequired):
                self.broker.start(purpose, caller=caller, reauth_token=ticket['reauth_token'])
        started = self.broker.start(
            'verify_existing', caller=self.owner, reauth_token=ticket['reauth_token'])
        with self.assertRaises(ReauthRequired):
            self.broker.start(
                'verify_existing', caller=self.owner, reauth_token=ticket['reauth_token'])
        self.now += 2
        for caller in (None, same_account_other_token, other_account):
            with self.assertRaises(FlowMissing):
                self.poll(started, caller)
        with self.assertRaises(FlowMissing):
            self.broker.poll(started['session_id'], 'x' * 43, caller=self.owner)
        self.assertEqual(self.poll(started, self.owner)['purpose'], 'verify_existing')

    def test_metadata_lifetime_and_case_capacity(self):
        started = self.broker.start('registration')
        self.broker.start('registration')
        self.broker.start('registration')
        with self.assertRaises(FlowLimited):
            self.broker.start('registration')
        self.now += 300
        self.assertEqual(self.poll(started)['status'], 'expired')
        self.assertFalse(self.broker.refresh_one())
        self.now += 300
        with self.assertRaises(FlowExpired):
            self.poll(started)
        self.assertEqual(self.broker.start('registration')['status'], 'pending')

    def test_upstream_errors_are_sanitised_and_unavailable_can_retry(self):
        for failure, status in (
                (NotEligible('private age'), 'ineligible'),
                (WalletCancelled('private issuer context'), 'cancelled'),
                (IdentityError('private identity'), 'contact_support')):
            started = self.broker.start('registration')
            self.verifier.result = failure
            self.assertTrue(self.broker.refresh_one())
            output = json.dumps(self.poll(started))
            self.assertIn(status, output)
            self.assertNotIn('private', output)
        self.now += 600
        started = self.broker.start('registration')
        self.verifier.result = VerifierUnavailable('private detail')
        self.broker.refresh_one()
        self.assertFalse(self.broker.refresh_one())
        self.now += 2
        self.assertEqual(self.poll(started)['status'], 'pending')
        self.verifier.result = IdentityDecision(b'x', None, b'x', b'x')
        self.broker.refresh_one()
        self.assertEqual(self.poll(started)['status'], 'ready')

    def test_inflight_result_cannot_extend_deadline_or_refetch_same_session(self):
        started = self.broker.start('registration')
        entered, finish = threading.Event(), threading.Event()

        def delayed(*args, **kwargs):
            entered.set()
            if not finish.wait(3):
                raise RuntimeError('Test verifier timed out')
            return IdentityDecision(b'x', None, b'x', b'x')

        self.verifier.decision = delayed
        worker = threading.Thread(target=self.broker.refresh_one)
        worker.start()
        try:
            self.assertTrue(entered.wait(3))
            self.assertFalse(self.broker.refresh_one())
            self.now += 300
            self.assertEqual(self.poll(started)['status'], 'expired')
        finally:
            finish.set()
            worker.join(3)
        self.assertFalse(worker.is_alive())
        self.assertEqual(self.poll(started)['status'], 'expired')

    def test_expired_reauth_and_unapproved_sources_are_rejected(self):
        with self.assertRaises(IdentityError):
            self.broker.start('registration', source='passport')
        self.assertEqual(self.verifier.started, 0)
        ticket = self.broker.issue_after_native_reauth(self.owner, 'verify_existing')
        self.now += 300
        with self.assertRaises(ReauthRequired):
            self.broker.start(
                'verify_existing', caller=self.owner, reauth_token=ticket['reauth_token'])

    async def test_confirmation_only_uses_bound_session_and_retries_without_reapplying(self):
        ticket = self.broker.issue_after_native_reauth(self.owner, 'verify_existing')
        started = self.broker.start(
            'verify_existing', caller=self.owner, reauth_token=ticket['reauth_token'])
        args = (started['session_id'], started['flow_token'])
        expected = {'verification': 'yivi_verified', 'recovery_email_configured': True,
                    'verified_at': '2026-12-04T23:00:00Z'}
        store = Mock(verify_existing=AsyncMock(), change_recovery_address=AsyncMock(),
                     account_status=AsyncMock(return_value=expected))
        with self.assertRaises(FlowNotReady):
            await self.broker.confirm_existing(*args, caller=self.owner, store=store)
        decision = IdentityDecision(b'x', None, b'y', b'z')
        self.verifier.result = decision
        self.broker.refresh_one()
        with self.assertRaises(FlowMissing):
            await self.broker.confirm_existing(
                *args, caller=AuthenticatedSession(self.owner.mxid, 'other'), store=store)
        for _ in range(2):
            self.assertEqual(await self.broker.confirm_existing(
                *args, caller=self.owner, store=store), expected)
        store.verify_existing.assert_awaited_once_with(self.owner.mxid, decision)
        store.change_recovery_address.assert_not_awaited()
        self.assertEqual(self.poll(started, self.owner)['status'], 'consumed')
