import asyncio
import sqlite3
import tempfile
import unittest
from pathlib import Path

from identity_api import FeatureDisabled, IdentityApi, RequestLimits
from identity_flows import FlowLimited, VerificationFlows
from identity_operations import IdentityOperations, IdempotencyConflict, InviteUnavailable
from send_identity import IdentityDecision, IdentitySecrets, IdentityStore, ReviewRequired


class FixtureAdapter:
    uncertain_errors = (ConnectionError,)

    async def hash_password(self, password):
        return 'fixture-password-hash:' + password

    async def check_username(self, username, *, creating=False):
        return None

    def post_registration(self, mxid):
        pass

    async def worker(self, fn, *args, **kwargs):
        return fn(*args, **kwargs)


class Verifier:
    def start(self, *, source):
        return 'internal', {'u': 'https://deltie.net/send-yivi/irma/session/wallet-session-123',
                            'irmaqr': 'disclosing'}

    def decision(self, *args, **kwargs):
        return IdentityDecision(b'p' * 32, None, b'e' * 32, b'encrypted-fixture')


class LimitsTests(unittest.TestCase):
    def test_recovery_limit_reports_remaining_window_and_is_source_scoped(self):
        now = 32000
        limits = RequestLimits(IdentitySecrets(b'a' * 32, b'b' * 32), now=lambda: now)
        for _ in range(5):
            limits.take('source-a', 'recovery')
        now += 11
        with self.assertRaises(FlowLimited) as error:
            limits.take('source-a', 'recovery')
        self.assertEqual(error.exception.retry_after, 49)
        limits.take('source-b', 'recovery')
        now += 49
        limits.take('source-a', 'recovery')


class ApiTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        state = tempfile.TemporaryDirectory()
        self.addCleanup(state.cleanup)
        self.db_path = Path(state.name) / 'identity.sqlite'
        with sqlite3.connect(self.db_path) as db:
            db.executescript(Path(__file__).with_name('identity_schema.sql').read_text())
            db.execute('CREATE TABLE fixture_users (mxid TEXT PRIMARY KEY, hash TEXT)')
        self.keys = IdentitySecrets(b'a' * 32, b'b' * 32)
        self.now = 1800000000
        self.adapter = FixtureAdapter()
        self.store = IdentityStore(self.interaction, self.keys, lambda: self.now)
        self.flows = VerificationFlows(Verifier(), self.keys, now=lambda: self.now)
        self.ops = IdentityOperations(self.store, self._create, self._reset)
        self.api = IdentityApi(self.flows, self.ops, minimum_age=18, sources=('brp',),
                               features={'yivi_registration': True, 'invite_registration': True,
                                         'manual_review': True, 'email_recovery': True})

    async def interaction(self, _, fn):
        def transact():
            with sqlite3.connect(self.db_path, timeout=5) as db:
                db.execute('BEGIN IMMEDIATE')
                return fn(db.cursor())
        return await asyncio.to_thread(transact)

    @staticmethod
    def _create(txn, mxid, hash_):
        txn.execute('INSERT INTO fixture_users VALUES (?,?)', (mxid, hash_))

    @staticmethod
    def _reset(txn, mxid, hash_):
        txn.execute('UPDATE fixture_users SET hash=? WHERE mxid=? RETURNING mxid', (hash_, mxid))
        return txn.fetchone() is not None

    async def dispatch(self, path, body=None, headers=None):
        return await self.api.dispatch(
            'POST' if body is not None else 'GET', path, headers or {},
            body or {}, 'synthetic-source', self.adapter)

    async def _grant(self, username):
        _, start = await self.dispatch('/verification/sessions', {'purpose': 'registration'})
        self.flows.refresh_one()
        headers = {'x-send-flow-token': start['flow_token']}
        path = '/verification/sessions/' + start['session_id']
        _, response = await self.dispatch(path + '/authorize-registration',
                                          {'username': username}, headers)
        return path, headers, response['registration_grant']

    async def test_yivi_replay_existing_conflict_and_manual_case(self):
        _, headers, grant = await self._grant('Alice')
        headers['idempotency-key'] = 'a' * 32
        body = {'registration_grant': grant, 'password': 'first'}
        self.assertEqual(await self.dispatch('/registrations', body, headers),
                         (201, {'status': 'created', 'user_id': '@alice:deltie.net',
                                'registration_method': 'yivi'}))
        # A retry cannot replace the original password.
        self.assertEqual((await self.dispatch(
            '/registrations', body | {'password': 'second'}, headers))[0], 200)
        with sqlite3.connect(self.db_path) as db:
            self.assertEqual(db.execute('SELECT hash FROM fixture_users').fetchone(),
                             ('fixture-password-hash:first',))
        with self.assertRaises(IdempotencyConflict):
            await self.dispatch('/registrations', body, headers | {'x-send-flow-token': 's' * 43})
        path, headers, grant = await self._grant('second')
        headers['idempotency-key'] = 'b' * 32
        with self.assertRaises(ReviewRequired):
            await self.dispatch('/registrations', {'registration_grant': grant,
                                                  'password': 'third'}, headers)
        self.assertEqual((await self.dispatch(path, headers=headers))[1]['status'], 'contact_support')
        review_body = {'reason': 'verification_conflict'}
        first = await self.dispatch(path + '/manual-review', review_body, headers)
        self.assertEqual(first[0], 202)
        self.assertEqual(first, await self.dispatch(path + '/manual-review', review_body, headers))

    async def test_concurrent_invite_and_idempotency_scope(self):
        code = await self.store.issue_invitation()

        async def create(key, username):
            return await self.dispatch(
                '/registrations/invitations',
                {'invitation_code': code, 'username': username, 'password': 'synthetic'},
                {'idempotency-key': key})

        results = await asyncio.gather(create('a' * 32, 'alpha'), create('b' * 32, 'beta'),
                                       return_exceptions=True)
        self.assertEqual(sum(isinstance(r, InviteUnavailable) for r in results), 1)
        winner = next(r for r in results if isinstance(r, tuple))
        name = winner[1]['user_id'][1:].split(':')[0]
        key = ('a' if name == 'alpha' else 'b') * 32
        self.assertEqual(await create(key, name), (200, winner[1]))
        with self.assertRaises(IdempotencyConflict):
            await create(key, 'different')
        self.assertEqual((await self.store.account_status(winner[1]['user_id']))['verification'],
                         'invitation')

    async def test_recovery_replay_is_idempotent_and_compares_originating_token(self):
        owner = '@existing:deltie.net'
        decision = IdentityDecision(
            b'p' * 32, None, b'e' * 32, b'encrypted-fixture')
        await self.store.verify_existing(owner, decision)
        token = 'x' * 43
        digest = self.keys.capability(b'recovery', token)
        with sqlite3.connect(self.db_path) as db:
            db.execute('INSERT INTO fixture_users VALUES (?,?)', (owner, 'original'))
            db.execute('INSERT INTO send_identity_recovery VALUES (?,?,?,?,?)',
                       (owner, b'e' * 32, digest, self.now, self.now + 900))
        body = {'recovery_token': token, 'new_password': 'replacement'}
        headers = {'idempotency-key': 'e' * 32}
        self.assertEqual(await self.dispatch('/recovery/email/complete', body, headers),
                         (200, {'status': 'password_reset'}))
        self.assertEqual((await self.dispatch('/recovery/email/complete',
                                              body | {'new_password': 'not-used'}, headers))[0], 200)
        with self.assertRaises(IdempotencyConflict):
            await self.dispatch('/recovery/email/complete',
                                body | {'recovery_token': 'y' * 43}, headers)
        with sqlite3.connect(self.db_path) as db:
            self.assertEqual(db.execute('SELECT hash FROM fixture_users').fetchone(),
                             ('fixture-password-hash:replacement',))

    async def test_disabled_gate_cannot_provision_and_public_policy_is_safe(self):
        self.api = IdentityApi(self.flows, self.ops, minimum_age=21, features={})
        code, policy = await self.dispatch('/policy')
        self.assertEqual(code, 200)
        self.assertEqual(policy['minimum_age'], 21)
        self.assertEqual(policy['yivi_sources'], [])
        self.assertFalse(any(policy['features'].values()))
        with self.assertRaises(FeatureDisabled):
            await self.dispatch('/registrations/invitations', {})
