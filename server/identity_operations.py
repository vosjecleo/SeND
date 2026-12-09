"""Durable idempotency and provenance for SeND Identity API v1 writes.

The provisioner callbacks execute in the same PostgreSQL transaction as the
identity writes, against the same primary used by the pinned Synapse release.
No external HTTP call or password hashing is permitted inside the transaction.
"""
import hmac
import re
import secrets
import uuid

from send_identity import IdentityError, ReviewRequired


class IdempotencyConflict(IdentityError):
    pass


class InviteUnavailable(IdentityError):
    pass


class RecoveryUnavailable(IdentityError):
    pass


class UsernameUnavailable(IdentityError):
    pass


def username_for(value):
    if not isinstance(value, str) or not re.fullmatch(r'[A-Za-z0-9._=/-]{1,63}', value):
        raise ValueError('Invalid username')
    return value.lower()


def idempotency_for(value):
    if isinstance(value, str):
        if re.fullmatch(r'[0-9a-fA-F]{32}', value):
            return value.lower()
        if re.fullmatch(r'[0-9a-fA-F-]{36}', value):
            parsed = uuid.UUID(value)
            if parsed.version == 4:
                return parsed.hex
    raise ValueError('Invalid idempotency key')


def _equal(a, b):
    return a is None and b is None or (
        a is not None and b is not None and hmac.compare_digest(a, b))


class IdentityOperations:
    def __init__(self, store, provision, reset_password):
        self.store = store
        self.provision = provision
        self.reset_password = reset_password

    def request(self, operation, key, credential, flow=None, username=None):
        domain = {'invite': b'invite', 'recovery': b'recovery',
                  'yivi': b'registration-grant'}[operation]
        keys = self.store.keys
        return (keys.index(b'idempotency', idempotency_for(key)), operation,
                keys.capability(domain, credential),
                None if flow is None else keys.capability(b'flow', flow), username)

    @staticmethod
    def _existing(txn, request, now):
        key, operation, credential, scope, username = request
        txn.execute('SELECT operation,credential,scope,username,mxid,expires '
                    'FROM send_identity_operations WHERE request_key=?', (key,))
        row = txn.fetchone()
        if row is None:
            return None
        old_op, old_credential, old_scope, old_user, mxid, expires = row
        if (operation != old_op or not _equal(credential, old_credential)
                or not _equal(scope, old_scope)
                or username is not None and username != old_user or now >= expires):
            raise IdempotencyConflict('This operation cannot use that retry key')
        # A committed row always has a receipt. A missing receipt is an
        # invariant failure and cannot authorise a second write.
        if mxid is None:
            raise IdentityError('Operation not available')
        return mxid

    async def lookup(self, request):
        return await self.store.run(
            'send_identity_operation_lookup',
            lambda txn: self._existing(txn, request, self.store.now()))

    def _begin(self, txn, request, now):
        existing = self._existing(txn, request, now)
        if existing is not None:
            return existing
        key, operation, credential, scope, username = request
        txn.execute(
            'INSERT INTO send_identity_operations '
            '(request_key,operation,credential,scope,username,expires) VALUES (?,?,?,?,?,?) '
            'ON CONFLICT DO NOTHING RETURNING request_key',
            (key, operation, credential, scope, username, now + 86400))
        if txn.fetchone() is not None:
            return None
        # PostgreSQL may have just blocked on the other writer, so re-read
        # the winning receipt before deciding how to respond.
        existing = self._existing(txn, request, now)
        if existing is not None:
            return existing
        if operation == 'invite':
            raise InviteUnavailable('Invitation is unavailable')
        if operation == 'recovery':
            raise RecoveryUnavailable('Recovery link is unavailable')
        raise IdempotencyConflict('This registration attempt is unavailable')

    async def register(self, request, mxid, password_hash, *, decision=None,
                       within_deadline=None):
        key, method, credential, _, _ = request
        if method not in ('invite', 'yivi'):
            raise ValueError('Registration operation required')
        attempt = secrets.token_urlsafe(32)

        def create(txn):
            now = self.store.now()
            existing = self._begin(txn, request, now)
            if existing is not None:
                return existing, False
            if method == 'yivi':
                if decision is None or within_deadline is None or not within_deadline():
                    # The HTTP layer maps this to a grant expiry.
                    from identity_flows import GrantExpired
                    raise GrantExpired('Registration grant expired or unavailable')
                self.store._reserve(txn, mxid, attempt, method, now)
                self.store._record_verification(txn, mxid, decision, now)
            else:
                self.store._reserve(txn, mxid, attempt, method, now)
                txn.execute(
                    'UPDATE send_identity_invites SET reserved_by=? WHERE code_hash=? '
                    'AND (expires IS NULL OR expires>?) AND revoked_at IS NULL '
                    'AND reserved_by IS NULL RETURNING expires', (attempt, credential, now))
                expiry = txn.fetchone()
                if expiry is None or expiry[0] is not None and expiry[0] <= self.store.now():
                    raise InviteUnavailable('Invitation is unavailable')

            if method == 'yivi' and not within_deadline():
                from identity_flows import GrantExpired
                raise GrantExpired('Registration grant expired or unavailable')
            self.provision(txn, mxid, password_hash)
            # A matching durable receipt and the new users row commit together.
            if method == 'invite':
                txn.execute('UPDATE send_identity_invites SET redeemed_at=?,redeemed_for=? '
                            'WHERE reserved_by=?', (now, mxid, attempt))
            txn.execute('UPDATE send_identity_registration SET provisioned_at=? WHERE attempt=?',
                        (now, attempt))
            txn.execute('UPDATE send_identity_operations SET mxid=? WHERE request_key=?',
                        (mxid, key))
            return mxid, True

        return await self.store.run('send_identity_atomic_registration', create)

    async def recover(self, request, password_hash):
        key, method, credential, _, _ = request
        if method != 'recovery':
            raise ValueError('Recovery operation required')

        def reset(txn):
            now = self.store.now()
            existing = self._begin(txn, request, now)
            if existing is not None:
                return existing, False
            txn.execute('SELECT mxid,email_lookup FROM send_identity_recovery '
                        'WHERE token_hash=? AND expires>?', (credential, now))
            target = txn.fetchone()
            if target is None:
                raise RecoveryUnavailable('Recovery link is unavailable')
            mxid, lookup = target
            # Serialize against email replacement. Both operations lock the
            # verified row before changing or consuming recovery tokens.
            txn.execute('UPDATE send_identity_verified SET verified_at=verified_at '
                        'WHERE mxid=? AND email_lookup=? RETURNING mxid', (mxid, lookup))
            if txn.fetchone() is None:
                raise RecoveryUnavailable('Recovery link is unavailable')
            txn.execute('DELETE FROM send_identity_recovery '
                        'WHERE token_hash=? AND mxid=? AND email_lookup=? AND expires>? '
                        'RETURNING mxid', (credential, mxid, lookup, self.store.now()))
            if txn.fetchone() is None or not self.reset_password(txn, mxid, password_hash):
                raise RecoveryUnavailable('Recovery link is unavailable')
            txn.execute('UPDATE send_identity_operations SET mxid=? WHERE request_key=?',
                        (mxid, key))
            return mxid, True

        return await self.store.run('send_identity_atomic_recovery', reset)

    async def clean_expired(self):
        now = self.store.now()

        def clean(txn):
            txn.execute('DELETE FROM send_identity_operations WHERE expires<=?', (now,))
            txn.execute('DELETE FROM send_identity_recovery WHERE expires<=?', (now,))
            txn.execute('DELETE FROM send_identity_mail_limits WHERE not_before<=?', (now,))
            txn.execute('DELETE FROM send_identity_invites WHERE expires<=? AND reserved_by IS NULL',
                        (now,))
            txn.execute('DELETE FROM send_identity_cases WHERE created_at<=?',
                        (now - 90 * 86400,))

        await self.store.run('send_identity_expiry', clean)
