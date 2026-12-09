"""Server-only identity primitives. No routes or registration settings are enabled.

The IRMA requestor interface must be private and use in-memory sessions.
Never pass a wallet result, a civil attribute, or an email to application logs.
"""
import hmac
import json
import re
import secrets
import unicodedata
import urllib.request
from dataclasses import dataclass
from datetime import date, datetime, timezone
from urllib.parse import urlsplit

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

BRP = 'pbdf.gemeente.personalData.'
EMAIL = 'pbdf.sidn-pbdf.email.email'
IDENTITY = (BRP + 'firstnames', BRP + 'prefix', BRP + 'familyname',
            BRP + 'dateofbirth')
BIRTH_CITY = BRP + 'cityofbirth'
NATIONALITY = BRP + 'nationality'
DOCUMENT_IDENTITIES = {
    source: tuple(f'pbdf.pbdf.{credential}.{field}' for field in
                  ('firstName', 'lastName', 'dateOfBirth', 'activeAuthentication'))
    for source, credential in (('passport', 'passport'), ('identity_card', 'idcard'))
}
CREDENTIAL_SOURCES = ('brp', *DOCUMENT_IDENTITIES)
_TOKEN = re.compile(r'[A-Za-z0-9_-]{16,128}\Z')
_CAPABILITY = re.compile(r'[A-Za-z0-9_-]{43}\Z')
_MAX_RESPONSE = 65536


class IdentityError(Exception):
    """Fixed public categories only; never interpolate verifier output."""


class NotEligible(IdentityError):
    pass


class ReviewRequired(IdentityError):
    pass


class VerifierUnavailable(IdentityError):
    pass


class WalletCancelled(IdentityError):
    pass


class WalletExpired(IdentityError):
    pass


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def _origin(url):
    parsed = urlsplit(url)
    if (not parsed.hostname or parsed.username or parsed.password or
            parsed.query or parsed.fragment):
        raise ValueError('Invalid verifier URL')
    return parsed.scheme, parsed.hostname, parsed.port or (
        443 if parsed.scheme == 'https' else 80)


class IrmaRequestor:
    """Speak directly to an operator-controlled production IRMA verifier."""

    def __init__(self, base_url, public_url, requestor_token, nationality=False,
                 wallet_path='/send-yivi/irma/session/'):
        private = _origin(base_url)
        if private[0] != 'https' and private not in (
                ('http', '127.0.0.1', private[2]), ('http', '::1', private[2])):
            raise ValueError('Private verifier must use HTTPS or loopback')
        self.public_origin = _origin(public_url)
        if self.public_origin[0] != 'https':
            raise ValueError('Wallet endpoint must use HTTPS')
        if (not isinstance(wallet_path, str) or
                not re.fullmatch(r'/(?:[A-Za-z0-9_-]+/)*irma/session/', wallet_path)):
            raise ValueError('Configure the exact wallet session path')
        self.wallet_path = re.compile(re.escape(wallet_path) + r'[A-Za-z0-9_-]{16,128}')
        if not requestor_token or any(c.isspace() for c in requestor_token):
            raise ValueError('Configure requestor authentication')
        self.base = base_url.rstrip('/')
        self.auth = requestor_token
        self.nationality = nationality
        self.opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}), _NoRedirect())

    def _json(self, path, body=None):
        try:
            request = urllib.request.Request(
                self.base + path, data=None if body is None else json.dumps(body).encode(),
                headers={'Authorization': self.auth, 'Content-Type': 'application/json',
                         'Accept': 'application/json'})
            with self.opener.open(request, timeout=5) as response:
                data = response.read(_MAX_RESPONSE + 1)
            if len(data) > _MAX_RESPONSE or not isinstance(value := json.loads(data), dict):
                raise ValueError
            return value
        except Exception:
            raise VerifierUnavailable('Verifier unavailable') from None

    def start(self, *, source='brp'):
        if source not in CREDENTIAL_SOURCES:
            raise IdentityError('Unsupported credential source')
        # Also bind optional BRP attributes to the same credential instance.
        if source == 'brp':
            options = []
            if self.nationality:
                options.append([*IDENTITY, BIRTH_CITY, NATIONALITY])
            options.append([*IDENTITY, BIRTH_CITY])
            if self.nationality:
                options.append([*IDENTITY, NATIONALITY])
            options.append(list(IDENTITY))
        else:
            fields = list(DOCUMENT_IDENTITIES[source])
            # Only accept a document for which the issuer attests active authentication.
            fields[-1] = {'type': fields[-1], 'value': 'yes'}
            options = [fields]
        groups = [options, [[EMAIL]]]
        result = self._json('/session', {
            '@context': 'https://irma.app/ld/request/disclosure/v2',
            'disclose': groups,
        })
        token, pointer = result.get('token'), result.get('sessionPtr')
        try:
            url = pointer['u']
            parsed = urlsplit(url)
            if (not isinstance(token, str) or not _TOKEN.fullmatch(token) or
                    pointer['irmaqr'] != 'disclosing' or
                    _origin(url) != self.public_origin or
                    not self.wallet_path.fullmatch(parsed.path)):
                raise ValueError
        except (ValueError, KeyError, TypeError, AttributeError):
            raise IdentityError('Invalid verifier session') from None
        # Return the requestor token to the internal caller only.
        return token, {'u': url, 'irmaqr': 'disclosing'}

    def decision(self, token, secrets_, *, minimum_age, today, source='brp'):
        if not isinstance(token, str) or not _TOKEN.fullmatch(token):
            raise IdentityError('Invalid verification')
        result = self._json('/session/' + token + '/result')
        if result.get('token') != token or result.get('type') != 'disclosing':
            raise IdentityError('Invalid verification')
        if result.get('status') in ('INITIALIZED', 'CONNECTED', 'PAIRING'):
            return None
        if result.get('status') == 'CANCELLED':
            raise WalletCancelled('Wallet cancelled')
        if result.get('status') == 'TIMEOUT':
            raise WalletExpired('Wallet session expired')
        return reduce_proof(
            result, token, secrets_, minimum_age=minimum_age, today=today,
            source=source, nationality_requested=source == 'brp' and self.nationality)


def _civil_name(value, optional=False):
    if (not isinstance(value, str) or len(value) > 400 or
            any(unicodedata.category(c).startswith('C') for c in value)):
        raise IdentityError('Invalid verification')
    normal = ' '.join(unicodedata.normalize('NFC', value).casefold().split())
    if not normal and not optional:
        raise IdentityError('Invalid verification')
    return normal


def _person_name(value):
    """Conservative common spellings across civil records and travel documents."""
    out = []
    latin = False
    for char in unicodedata.normalize('NFD', value):
        if unicodedata.category(char).startswith('M'):
            if not latin:
                out.append(char)
            continue
        latin = 'LATIN' in unicodedata.name(char, '')
        if char in ("'", '\u2018', '\u2019', '\u02bc'):
            continue
        out.append(' ' if unicodedata.category(char) == 'Pd' else char)
    normal = ' '.join(unicodedata.normalize('NFC', ''.join(out)).split())
    if not normal:
        raise IdentityError('Invalid verification')
    return normal


def _birth_date(value):
    try:
        if re.fullmatch(r'[0-9]{2}-[0-9]{2}-[0-9]{4}', value):
            day, month, year = map(int, value.split('-'))
            return date(year, month, day)
        if re.fullmatch(r'[0-9]{4}-[0-9]{2}-[0-9]{2}', value):
            return date.fromisoformat(value)
    except (ValueError, TypeError):
        pass
    raise IdentityError('Invalid verification')


def _email(value):
    # Do not resolve aliases or strip plus tags. Preserve the verified mailbox
    # spelling for delivery, but conservatively match case variants.
    if (not isinstance(value, str) or
            not re.fullmatch(r'[A-Za-z0-9.!#$%&\x27*+/=?^_`{|}~-]{1,64}@[A-Za-z0-9.-]{1,253}', value)
            or len(value) > 254):
        raise IdentityError('Invalid recovery address')
    local, domain = value.rsplit('@', 1)
    if (local.startswith('.') or local.endswith('.') or '..' in local or
            len(domain.split('.')) < 2 or any(
                not re.fullmatch(r'[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?', part)
                for part in domain.split('.'))):
        raise IdentityError('Invalid recovery address')
    return value


@dataclass(frozen=True, repr=False)
class IdentityDecision:
    person: bytes
    nationality: bytes | None
    email_lookup: bytes
    email_encrypted: bytes
    birth_city: bytes | None = None


class IdentitySecrets:
    def __init__(self, hmac_key, email_key):
        if (len(hmac_key) != 32 or len(email_key) != 32 or
                hmac.compare_digest(hmac_key, email_key)):
            raise ValueError('Configure two independent 32-byte identity keys')
        self._key = hmac_key
        self._seal = AESGCM(email_key)

    def index(self, purpose, *values):
        payload = json.dumps(values, ensure_ascii=False, separators=(',', ':')).encode()
        return hmac.digest(self._key, b'SeND identity v1\0' + purpose + b'\0' + payload, 'sha256')

    def capability(self, purpose, code):
        if not isinstance(code, str) or not _CAPABILITY.fullmatch(code):
            raise IdentityError('Invalid or expired code')
        return self.index(purpose, code)

    def encrypt_email(self, value, person, lookup):
        nonce = secrets.token_bytes(12)
        return nonce + self._seal.encrypt(
            nonce, value.encode(), b'SeND recovery v1\0' + person + lookup)

    def decrypt_email(self, ciphertext, person, lookup):
        try:
            return self._seal.decrypt(
                ciphertext[:12], ciphertext[12:],
                b'SeND recovery v1\0' + person + lookup).decode()
        except Exception:
            raise IdentityError('Recovery unavailable') from None


def reduce_proof(result, requestor_token, keys, *, minimum_age, today,
                 source='brp', nationality_requested=False):
    if type(minimum_age) is not int or not 1 <= minimum_age <= 120:
        raise ValueError('Invalid minimum age policy')
    if (result.get('status') != 'DONE' or result.get('type') != 'disclosing' or
            result.get('proofStatus') != 'VALID' or
            result.get('token') != requestor_token):
        raise IdentityError('Invalid verification')
    groups = result.get('disclosed')
    if source not in CREDENTIAL_SOURCES or not isinstance(groups, list) or len(groups) != 2:
        raise IdentityError('Invalid verification')

    def read(group, fields, optional=()):
        if not isinstance(group, list) or not len(fields) <= len(group) <= len(fields) + len(optional):
            raise IdentityError('Invalid verification')
        values = {}
        for item in group:
            if (not isinstance(item, dict) or item.get('status') != 'PRESENT' or
                    not isinstance(item.get('id'), str) or item['id'] not in (*fields, *optional) or
                    item['id'] in values or not isinstance(item.get('rawvalue'), str)):
                raise IdentityError('Invalid verification')
            values[item['id']] = item['rawvalue']
        if not set(fields).issubset(values):
            raise IdentityError('Invalid verification')
        return values

    city = ''
    claim = None
    if source == 'brp':
        optional = (BIRTH_CITY, NATIONALITY) if nationality_requested else (BIRTH_CITY,)
        civil = read(groups[0], IDENTITY, optional)
        given = _civil_name(civil[IDENTITY[0]])
        prefix = _civil_name(civil[IDENTITY[1]], optional=True)
        family = _civil_name(civil[IDENTITY[2]])
        family = ' '.join(filter(None, (prefix, family)))
        birth = _birth_date(civil[IDENTITY[3]])
        city = _civil_name(civil.get(BIRTH_CITY, ''), optional=True)
        claim = civil.get(NATIONALITY)
    else:
        fields = DOCUMENT_IDENTITIES[source]
        civil = read(groups[0], fields)
        given, family = (_civil_name(civil[field]) for field in fields[:2])
        birth = _birth_date(civil[fields[2]])
        if civil[fields[3]] != 'yes':
            raise IdentityError('Invalid verification')
    if birth > today:
        raise IdentityError('Invalid verification')
    age = today.year - birth.year - ((today.month, today.day) < (birth.month, birth.day))
    if age < minimum_age:
        raise NotEligible('Age requirement not met')

    person = keys.index(b'person-name-date-v1', _person_name(given),
                        _person_name(family), birth.isoformat())
    city_digest = keys.index(b'birth-city-v1', person.hex(), city) if city else None
    discriminator = None
    if claim is not None:
        if claim not in ('yes', 'no'):
            raise IdentityError('Invalid verification')
        discriminator = keys.index(b'dutch-nationality', person.hex(), claim)
    email = _email(read(groups[1], (EMAIL,))[EMAIL])
    lookup = keys.index(b'email', email.lower())
    return IdentityDecision(person, discriminator, lookup,
                            keys.encrypt_email(email, person, lookup), city_digest)


class IdentityStore:
    """Short transactions through an injected Synapse-style run interaction.

    The deployed broker uses IdentityOperations to commit reservations with
    the account write. This store holds the identity-specific write helpers.
    """

    def __init__(self, run, keys, now, recovery_eligible=None):
        self.run = run
        self.keys = keys
        self.now = now
        self.recovery_eligible = recovery_eligible

    @staticmethod
    def _record_verification(txn, mxid, decision, now, repeat=False):
        txn.execute(
            'INSERT INTO send_identity_verified '
            '(mxid,person,nationality,birth_city,email_lookup,email_encrypted,age_eligible,verified_at) '
            'VALUES (?,?,?,?,?,?,TRUE,?) ON CONFLICT DO NOTHING RETURNING mxid',
            (mxid, decision.person, decision.nationality, decision.birth_city, decision.email_lookup,
             decision.email_encrypted, now))
        if txn.fetchone() is None:
            if repeat:
                txn.execute(
                    'SELECT person,email_lookup FROM send_identity_verified WHERE mxid=?',
                    (mxid,))
                existing = txn.fetchone()
                if (existing is not None and hmac.compare_digest(existing[0], decision.person)
                        and hmac.compare_digest(existing[1], decision.email_lookup)):
                    if decision.birth_city is not None:
                        txn.execute(
                            'UPDATE send_identity_verified SET birth_city=? '
                            'WHERE mxid=? AND person=? AND birth_city IS NULL',
                            (decision.birth_city, mxid, decision.person))
                    return
            raise ReviewRequired('Verification could not be completed')

    async def verify_existing(self, mxid, decision):
        """Caller must first authenticate the existing account and reauthenticate."""
        now = self.now()
        return await self.run(
            'send_identity_verify_existing',
            lambda txn: self._record_verification(txn, mxid, decision, now, repeat=True))

    async def account_status(self, mxid):
        """Only for the authenticated local account, never an arbitrary lookup."""
        def query(txn):
            txn.execute(
                'SELECT v.verified_at, r.method, r.provisioned_at '
                'FROM (SELECT ? AS mxid) a '
                'LEFT JOIN send_identity_verified v ON v.mxid=a.mxid '
                'LEFT JOIN send_identity_registration r ON r.mxid=a.mxid', (mxid,))
            verified, method, provisioned = txn.fetchone()
            if verified is not None and (method is None or provisioned is not None):
                return {
                    'verification': 'yivi_verified',
                    'verified_at': datetime.fromtimestamp(verified, timezone.utc).isoformat(
                        timespec='seconds').replace('+00:00', 'Z'),
                    'recovery_email_configured': True,
                }
            return {
                'verification': 'invitation' if method == 'invite' and provisioned is not None else 'unverified',
                'verified_at': None,
                'recovery_email_configured': False,
            }

        return await self.run('send_identity_account_status', query)

    async def reserve_verified_registration(self, mxid, decision):
        now = self.now()
        attempt = secrets.token_urlsafe(32)

        def reserve(txn):
            self._reserve(txn, mxid, attempt, 'yivi', now)
            self._record_verification(txn, mxid, decision, now)
            return attempt

        return await self.run('send_identity_reserve_yivi', reserve)

    @staticmethod
    def _reserve(txn, mxid, attempt, method, now):
        txn.execute(
            'INSERT INTO send_identity_registration (mxid,attempt,method,reserved_at) '
            'VALUES (?,?,?,?) ON CONFLICT DO NOTHING RETURNING mxid',
            (mxid, attempt, method, now))
        if txn.fetchone() is None:
            raise ReviewRequired('Registration could not be completed')

    async def issue_invitation(self, lifetime=None, *, note=None, case_reference=None):
        """Administrative caller only; return the plaintext once."""
        if lifetime is not None and (type(lifetime) is not int or not 1 <= lifetime <= 30 * 86400):
            raise ValueError('Invalid invitation lifetime')
        if note is not None and (not isinstance(note, str) or len(note) > 200):
            raise ValueError('Invalid invitation note')
        code = secrets.token_urlsafe(32)
        digest = self.keys.capability(b'invite', code)
        expires = None if lifetime is None else self.now() + lifetime

        def issue(txn):
            if case_reference is not None:
                txn.execute('SELECT reference FROM send_identity_cases WHERE reference=? AND status=\'approved\'',
                            (case_reference,))
                if txn.fetchone() is None:
                    raise ReviewRequired('Review is not approved')
            txn.execute(
                'INSERT INTO send_identity_invites (code_hash,expires,note,case_reference) VALUES (?,?,?,?)',
                (digest, expires, note, case_reference))

        await self.run('send_identity_issue_invite', issue)
        return code

    async def revoke_invitation(self, code):
        digest = self.keys.capability(b'invite', code)
        await self.run(
            'send_identity_revoke_invite',
            lambda txn: txn.execute(
                'UPDATE send_identity_invites SET revoked_at=? '
                'WHERE code_hash=? AND revoked_at IS NULL AND reserved_by IS NULL',
                (self.now(), digest)))

    async def reserve_invited_registration(self, mxid, code):
        digest = self.keys.capability(b'invite', code)
        now = self.now()
        attempt = secrets.token_urlsafe(32)

        def reserve(txn):
            self._reserve(txn, mxid, attempt, 'invite', now)
            txn.execute(
                'UPDATE send_identity_invites SET reserved_by=? '
                'WHERE code_hash=? AND (expires IS NULL OR expires>?) AND revoked_at IS NULL '
                'AND reserved_by IS NULL RETURNING code_hash', (attempt, digest, now))
            if txn.fetchone() is None:
                # Rolls back the MXID reservation too.
                raise IdentityError('Invalid or expired code')
            return attempt

        return await self.run('send_identity_reserve_invite', reserve)

    async def open_review(self, flow_hash, reason, eligibility):
        reference = secrets.token_urlsafe(16)

        def open_case(txn):
            txn.execute(
                'INSERT INTO send_identity_cases (reference,flow_hash,reason,eligibility,created_at) '
                'VALUES (?,?,?,?,?) ON CONFLICT(flow_hash) DO NOTHING',
                (reference, flow_hash, reason, eligibility, self.now()))
            txn.execute('SELECT reference FROM send_identity_cases WHERE flow_hash=?', (flow_hash,))
            return {'status': 'submitted', 'case_reference': txn.fetchone()[0]}

        return await self.run('send_identity_open_review', open_case)

    async def decide_review(self, reference, *, approve):
        """Administrative caller only; the management UI is separate."""
        if type(approve) is not bool:
            raise ValueError('Invalid review decision')

        def decide(txn):
            txn.execute(
                'UPDATE send_identity_cases SET status=?,decided_at=? '
                'WHERE reference=? AND status=\'open\' RETURNING reference',
                ('approved' if approve else 'declined', self.now(), reference))
            return txn.fetchone() is not None

        return await self.run('send_identity_decide_review', decide)

    async def forget_closed_account(self, mxid):
        """Operator erasure hook; does not remove any Matrix event or upload."""
        def forget(txn):
            txn.execute('DELETE FROM send_identity_recovery WHERE mxid=?', (mxid,))
            txn.execute('DELETE FROM send_identity_verified WHERE mxid=?', (mxid,))
            txn.execute('DELETE FROM send_identity_operations WHERE mxid=?', (mxid,))
            txn.execute('DELETE FROM send_identity_invites WHERE redeemed_for=?', (mxid,))
            txn.execute('DELETE FROM send_identity_registration WHERE mxid=?', (mxid,))

        await self.run('send_identity_forget_account', forget)

    async def finish_registration(self, confirmed_mxid, confirmed_attempt):
        """Only for a receipt from the trusted provisioner for this attempt.

        A lookup that merely finds the account is not a trusted receipt.
        No public caller may supply either receipt field directly.
        """
        now = self.now()

        def finish(txn):
            txn.execute(
                'UPDATE send_identity_registration SET provisioned_at=COALESCE(provisioned_at,?) '
                'WHERE mxid=? AND attempt=? RETURNING method,provisioned_at',
                (now, confirmed_mxid, confirmed_attempt))
            record = txn.fetchone()
            if record is None:
                raise ReviewRequired('Registration could not be completed')
            method, provisioned = record
            if method == 'invite':
                txn.execute(
                    'UPDATE send_identity_invites SET redeemed_at=?,redeemed_for=? '
                    'WHERE reserved_by=? AND (redeemed_for IS NULL OR redeemed_for=?) '
                    'RETURNING redeemed_for',
                    (provisioned, confirmed_mxid, confirmed_attempt, confirmed_mxid))
                if txn.fetchone() is None:
                    raise ReviewRequired('Registration could not be completed')
            return method

        return await self.run('send_identity_finish', finish)

    async def change_recovery_address(self, mxid, decision):
        """After fresh auth and a new verified email disclosure for the same person."""
        def change(txn):
            txn.execute(
                'SELECT mxid FROM send_identity_verified WHERE mxid=? AND person=?',
                (mxid, decision.person))
            if txn.fetchone() is None:
                raise ReviewRequired('Verification could not be completed')
            txn.execute(
                'SELECT mxid FROM send_identity_verified WHERE email_lookup=? AND mxid<>?',
                (decision.email_lookup, mxid))
            if txn.fetchone() is not None:
                raise ReviewRequired('Verification could not be completed')
            txn.execute(
                'UPDATE send_identity_verified SET email_lookup=?,email_encrypted=?,'
                'birth_city=COALESCE(birth_city,?) '
                'WHERE mxid=? AND person=?', (decision.email_lookup, decision.email_encrypted,
                                            decision.birth_city, mxid, decision.person))
            txn.execute('DELETE FROM send_identity_recovery WHERE mxid=?', (mxid,))

        try:
            await self.run('send_identity_change_email', change)
        except Exception as error:
            if getattr(getattr(error, 'diag', None), 'constraint_name', None) == (
                    'send_identity_verified_email_unique'):
                raise ReviewRequired('Verification could not be completed') from None
            raise

    async def prepare_recovery(self, address):
        """Internal mail-queue use only; expose neither return value to a browser."""
        try:
            lookup = self.keys.index(b'email', _email(address).lower())
        except IdentityError:
            return None
        now = self.now()
        code = secrets.token_urlsafe(32)
        digest = self.keys.capability(b'recovery', code)

        def prepare(txn):
            txn.execute(
                'SELECT v.mxid,v.person,v.email_encrypted FROM send_identity_verified v '
                'LEFT JOIN send_identity_registration r ON v.mxid=r.mxid '
                'WHERE v.email_lookup=? AND (r.mxid IS NULL OR r.provisioned_at IS NOT NULL)',
                (lookup,))
            record = txn.fetchone()
            if record is None:
                return None
            owner, person, ciphertext = record
            if self.recovery_eligible is not None and not self.recovery_eligible(txn, owner):
                return None
            txn.execute(
                'INSERT INTO send_identity_mail_limits (email_lookup,not_before) VALUES (?,?) '
                'ON CONFLICT(email_lookup) DO UPDATE SET not_before=excluded.not_before '
                'WHERE send_identity_mail_limits.not_before<=? RETURNING not_before',
                (lookup, now + 60, now))
            if txn.fetchone() is None:
                return None
            txn.execute(
                'INSERT INTO send_identity_recovery (mxid,email_lookup,token_hash,issued_at,expires) '
                'VALUES (?,?,?,?,?) ON CONFLICT(mxid) DO UPDATE SET '
                'email_lookup=excluded.email_lookup,token_hash=excluded.token_hash,'
                'issued_at=excluded.issued_at,expires=excluded.expires '
                'WHERE send_identity_recovery.issued_at<=? RETURNING mxid',
                (owner, lookup, digest, now, now + 900, now - 60))
            if txn.fetchone() is None:
                return None
            return self.keys.decrypt_email(ciphertext, person, lookup), code

        return await self.run('send_identity_prepare_recovery', prepare)

    async def take_recovery(self, code):
        """Only for a password-reset handler; matching an identity is never enough."""
        digest = self.keys.capability(b'recovery', code)

        def take(txn):
            txn.execute(
                'DELETE FROM send_identity_recovery WHERE token_hash=? AND expires>? '
                'AND EXISTS (SELECT 1 FROM send_identity_verified v '
                'WHERE v.mxid=send_identity_recovery.mxid '
                'AND v.email_lookup=send_identity_recovery.email_lookup) RETURNING mxid',
                (digest, self.now()))
            record = txn.fetchone()
            if record is None:
                raise IdentityError('Invalid or expired code')
            return record[0]

        return await self.run('send_identity_take_recovery', take)
