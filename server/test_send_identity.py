import asyncio
import sqlite3
import tempfile
import unittest
from datetime import date
from pathlib import Path
from unittest.mock import patch

from send_identity import (BRP, EMAIL, IDENTITY, NATIONALITY, BIRTH_CITY,
                           DOCUMENT_IDENTITIES, IdentityError,
                           IdentitySecrets, IdentityStore, IrmaRequestor,
                           NotEligible, ReviewRequired, reduce_proof)

TOKEN = 'requestor-session-abc'
TODAY = date(2026, 12, 5)


def attr(name, value):
    return {'id': name, 'status': 'PRESENT', 'rawvalue': value}


def proof(given='Éva   Anne', prefix='van', family='Dijk',
          birth='05-12-2008', email='Eva@example.org', nationality=None,
          city='Béla Ville'):
    groups = [
        [attr(name, value) for name, value in zip(IDENTITY, (given, prefix, family, birth))],
        [attr(EMAIL, email)],
    ]
    if city is not None:
        groups[0].append(attr(BIRTH_CITY, city))
    if nationality:
        groups[0].append(attr(NATIONALITY, nationality))
    return {'token': TOKEN, 'status': 'DONE', 'type': 'disclosing',
            'proofStatus': 'VALID', 'disclosed': groups}


class ProofTests(unittest.TestCase):
    def setUp(self):
        self.keys = IdentitySecrets(b'a' * 32, b'b' * 32)

    def reduce(self, value, **kwargs):
        return reduce_proof(value, TOKEN, self.keys, minimum_age=18, today=TODAY, **kwargs)

    def test_exact_birthday_and_normalisation(self):
        a = self.reduce(proof(nationality='yes'), nationality_requested=True)
        b = self.reduce(proof(given='e\u0301va anne', family='DIJK', birth='2008-12-05',
                              email='different@example.org', nationality='no'),
                        nationality_requested=True)
        self.assertEqual(a.person, b.person)
        self.assertNotEqual(a.nationality, b.nationality)
        self.assertNotEqual(a.email_lookup, b.email_lookup)
        no_nationality = self.reduce(proof(nationality=''), nationality_requested=True)
        self.assertEqual(a.person, no_nationality.person)
        self.assertIsNone(no_nationality.nationality)
        self.assertNotIn(b'Eva@example.org', a.email_encrypted)
        self.assertEqual(self.keys.decrypt_email(a.email_encrypted, a.person, a.email_lookup),
                         'Eva@example.org')
        with self.assertRaises(IdentityError):
            self.keys.decrypt_email(a.email_encrypted, a.person, b.email_lookup)

    def test_underage_and_configurable_threshold(self):
        with self.assertRaises(NotEligible):
            self.reduce(proof(birth='06-12-2008'))
        with self.assertRaises(NotEligible):
            reduce_proof(proof(), TOKEN, self.keys, minimum_age=21, today=TODAY)
        for invalid in ('00-12-1990', '1990-00-00', '2027-01-01'):
            with self.assertRaises(IdentityError):
                self.reduce(proof(birth=invalid))

    def test_verified_birth_city_is_optional_and_cannot_override_a_match(self):
        baseline = self.reduce(proof())
        equivalent = self.reduce(proof(city='  BE\u0301LA   VILLE  '))
        other = self.reduce(proof(city='Another city'))
        self.assertEqual(baseline.birth_city, equivalent.birth_city)
        self.assertEqual(baseline.person, other.person)
        self.assertNotEqual(baseline.birth_city, other.birth_city)
        self.assertEqual(baseline.person, self.keys.index(
            b'person-name-date-v1', 'eva anne', 'van dijk', '2008-12-05'))
        for absent in (None, '', '  '):
            decision = self.reduce(proof(city=absent))
            self.assertEqual(decision.person, baseline.person)
            self.assertIsNone(decision.birth_city)
        with self.assertRaises(IdentityError):
            self.reduce(proof(city='Béla\u200b Ville'))
        value = proof()
        value['disclosed'][0][-1]['id'] = BRP + 'countryofbirth'
        with self.assertRaises(IdentityError):
            self.reduce(value)

    def test_passport_and_identity_card_share_the_brp_match(self):
        expected = self.reduce(proof(given='Éva-Anne', family='D’Áijk')).person
        for source, fields in DOCUMENT_IDENTITIES.items():
            value = proof()
            value['disclosed'][0] = [
                attr(name, raw) for name, raw in
                zip(fields, ('EVA ANNE', 'VAN DAIJK', '2008-12-05', 'yes'))
            ]
            decision = self.reduce(value, source=source)
            self.assertEqual(expected, decision.person)
            self.assertIsNone(decision.birth_city)
            with self.assertRaises(IdentityError):
                self.reduce(value, source='brp')
            value['disclosed'][0][-1]['rawvalue'] = 'no'
            with self.assertRaises(IdentityError):
                self.reduce(value, source=source)

    def test_invalid_session_proof_and_unauthorised_or_missing_attribute(self):
        for changes in ({'proofStatus': 'EXPIRED'}, {'status': 'CANCELLED'},
                        {'type': 'issuing'}, {'token': 'another-session'}):
            with self.assertRaises(IdentityError):
                self.reduce(proof() | changes)
        for issuer in ('irma-demo.gemeente.personalData.', 'pbdf.nijmegen.personalData.'):
            value = proof()
            value['disclosed'][0][0]['id'] = issuer + 'firstnames'
            with self.assertRaises(IdentityError):
                self.reduce(value)
        value = proof()
        value['disclosed'][0].pop(0)
        with self.assertRaises(IdentityError):
            self.reduce(value)

    def test_requestor_only_requests_allowlisted_attributes_and_validates_pointer(self):
        client = IrmaRequestor('http://127.0.0.1:8088', 'https://verify.example.org',
                               'requestor-secret', nationality=True)
        pointer = {'irmaqr': 'disclosing',
                   'u': 'https://verify.example.org/send-yivi/irma/session/wallet-session-123'}
        with patch.object(client, '_json', return_value={'token': TOKEN, 'sessionPtr': pointer}) as call:
            self.assertEqual(client.start(), (TOKEN, pointer))
            self.assertEqual(call.call_args.args[1]['disclose'],
                             [[[*IDENTITY, BIRTH_CITY, NATIONALITY],
                               [*IDENTITY, BIRTH_CITY], [*IDENTITY, NATIONALITY],
                               list(IDENTITY)], [[EMAIL]]])
            for source, fields in DOCUMENT_IDENTITIES.items():
                client.start(source=source)
                self.assertEqual(call.call_args.args[1]['disclose'],
                                 [[[*fields[:-1], {'type': fields[-1], 'value': 'yes'}]],
                                  [[EMAIL]]])
        for uri in [
            'https://wrong.example.org/send-yivi/irma/session/wallet-session-123',
            'https://verify.example.org/irma/session/wallet-session-123',
            'https://verify.example.org/send-yivi/irma/session/wallet-session-123/extra',
            'https://verify.example.org/send-yivi/irma/session/wallet-session-123?debug=1',
        ]:
            pointer['u'] = uri
            with patch.object(client, '_json', return_value={'token': TOKEN, 'sessionPtr': pointer}):
                with self.assertRaises(IdentityError):
                    client.start()
        ongoing = {'status': 'CONNECTED', 'type': 'disclosing', 'token': TOKEN}
        with patch.object(client, '_json', return_value=ongoing):
            self.assertIsNone(client.decision(TOKEN, self.keys, minimum_age=18, today=TODAY))
        with patch.object(client, '_json', return_value=ongoing | {'token': 'other'}):
            with self.assertRaises(IdentityError):
                client.decision(TOKEN, self.keys, minimum_age=18, today=TODAY)


class StorageTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.db = Path(directory.name) / 'identity.sqlite'
        self.schema = Path(__file__).with_name('identity_schema.sql').read_text()
        with sqlite3.connect(self.db) as db:
            db.executescript(self.schema)
        self.keys = IdentitySecrets(b'c' * 32, b'd' * 32)
        self.now = 1800000000
        self.store = IdentityStore(self.run_interaction, self.keys, lambda: self.now)

    async def run_interaction(self, _desc, work):
        def transact():
            with sqlite3.connect(self.db, timeout=3) as db:
                db.execute('BEGIN IMMEDIATE')
                return work(db.cursor())
        return await asyncio.to_thread(transact)

    def decision(self, **kwargs):
        return reduce_proof(proof(**kwargs), TOKEN, self.keys, minimum_age=18, today=TODAY)

    async def test_duplicate_identity_is_atomic_and_manual_invite_stays_unverified(self):
        results = await asyncio.gather(*[
            self.store.reserve_verified_registration(
                f'@{i}:example.org', self.decision(email=f'user{i}@example.org'))
            for i in range(2)
        ], return_exceptions=True)
        self.assertEqual(sum(isinstance(r, str) for r in results), 1)
        self.assertEqual(sum(isinstance(r, ReviewRequired) for r in results), 1)
        loser = f'@{results.index(next(r for r in results if isinstance(r, ReviewRequired)))}:example.org'
        code = await self.store.issue_invitation(60)
        attempt = await self.store.reserve_invited_registration(loser, code)
        with sqlite3.connect(self.db) as db:
            self.assertEqual(db.execute('SELECT method FROM send_identity_registration WHERE mxid=?',
                                        (loser,)).fetchone(), ('invite',))
            self.assertEqual(db.execute('SELECT count(*) FROM send_identity_verified').fetchone(), (1,))
            self.assertEqual(db.execute('SELECT redeemed_for FROM send_identity_invites').fetchone(),
                             (None,))
        with self.assertRaises(ReviewRequired):
            await self.store.finish_registration(loser, 'unrelated-provisioning-attempt')
        self.assertEqual(await self.store.finish_registration(loser, attempt), 'invite')
        self.now += 1
        self.assertEqual(await self.store.finish_registration(loser, attempt), 'invite')
        with sqlite3.connect(self.db) as db:
            self.assertEqual(db.execute(
                'SELECT redeemed_for,redeemed_at FROM send_identity_invites').fetchone(),
                (loser, self.now - 1))

    async def test_email_conflict_and_existing_account_opt_in(self):
        # No migration records are inserted for existing unverified users.
        with sqlite3.connect(self.db) as db:
            self.assertEqual(db.execute('SELECT count(*) FROM send_identity_verified').fetchone(), (0,))
        owner = '@existing:example.org'
        self.assertEqual((await self.store.account_status(owner))['verification'], 'unverified')
        await self.store.verify_existing(owner, self.decision())
        original = await self.store.account_status(owner)
        self.assertEqual(original['verification'], 'yivi_verified')
        self.assertEqual(set(original), {'verification', 'verified_at', 'recovery_email_configured'})
        self.now += 1
        await self.store.verify_existing(owner, self.decision(email='eva@EXAMPLE.ORG'))
        self.assertEqual(await self.store.account_status(owner), original)
        with self.assertRaises(ReviewRequired):
            await self.store.verify_existing(owner, self.decision(email='different@example.net'))
        with self.assertRaises(ReviewRequired):
            await self.store.reserve_verified_registration(
                '@other:example.org', self.decision(given='someone else', email='eva@example.org'))

    async def test_invite_expiry_revocation_and_concurrent_redemption(self):
        code = await self.store.issue_invitation(60)
        results = await asyncio.gather(*[
            self.store.reserve_invited_registration(f'@{i}:example.org', code) for i in range(2)
        ], return_exceptions=True)
        self.assertEqual(sum(isinstance(r, str) for r in results), 1)
        self.assertEqual(sum(isinstance(r, IdentityError) for r in results), 1)
        expired = await self.store.issue_invitation(1)
        revoked = await self.store.issue_invitation(60)
        await self.store.revoke_invitation(revoked)
        self.now += 1
        for invalid in (expired, revoked):
            with self.assertRaises(IdentityError):
                await self.store.reserve_invited_registration('@unused:example.org', invalid)

    async def test_recovery_requires_mailbox_and_is_expiring_single_use(self):
        owner = '@existing:example.org'
        attempt = await self.store.reserve_verified_registration(owner, self.decision())
        self.assertIsNone(await self.store.prepare_recovery('Eva@example.org'))
        await self.store.finish_registration(owner, attempt)
        self.assertIsNone(await self.store.prepare_recovery('unknown@example.org'))
        address, token = await self.store.prepare_recovery('eva@EXAMPLE.ORG')
        self.assertEqual(address, 'Eva@example.org')
        self.assertIsNone(await self.store.prepare_recovery(address))
        results = await asyncio.gather(*[self.store.take_recovery(token) for _ in range(2)],
                                       return_exceptions=True)
        self.assertEqual(results.count(owner), 1)
        self.assertEqual(sum(isinstance(r, IdentityError) for r in results), 1)
        self.assertIsNone(await self.store.prepare_recovery(address))
        self.now += 60
        _, token = await self.store.prepare_recovery(address)
        self.now += 900
        with self.assertRaises(IdentityError):
            await self.store.take_recovery(token)

    async def test_email_change_revokes_pending_recovery_links(self):
        owner = '@existing:example.org'
        await self.store.verify_existing(owner, self.decision())
        _, token = await self.store.prepare_recovery('Eva@example.org')
        with self.assertRaises(ReviewRequired):
            await self.store.change_recovery_address(
                owner, self.decision(given='another person', email='new@example.net'))
        await self.store.change_recovery_address(owner, self.decision(email='new@example.net'))
        with self.assertRaises(IdentityError):
            await self.store.take_recovery(token)
        self.assertIsNone(await self.store.prepare_recovery('Eva@example.org'))
        self.assertIsNotNone(await self.store.prepare_recovery('new@example.net'))
