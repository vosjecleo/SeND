"""Transport-neutral handlers for the hosted Identity API v1."""
import re
from collections import defaultdict, deque
from math import ceil
from time import monotonic

from identity_flows import (FlowExpired, FlowLimited, FlowMissing, FlowNotReady,
                            GrantExpired, ReauthRequired)
from identity_operations import (IdempotencyConflict, InviteUnavailable,
                                 RecoveryUnavailable, UsernameUnavailable, username_for)
from send_identity import CREDENTIAL_SOURCES, IdentityError, NotEligible, ReviewRequired, VerifierUnavailable


class ApiError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


class ProtocolError(ApiError):
    def __init__(self):
        super().__init__(400, 'M_INVALID_PARAM', 'Check the request fields.')


class FeatureDisabled(ApiError):
    def __init__(self):
        super().__init__(503, 'M_FEATURE_DISABLED', 'This feature is not available.')


class WeakPassword(ApiError):
    def __init__(self):
        super().__init__(400, 'M_WEAK_PASSWORD', 'Choose a password that meets the homeserver policy.')


ERRORS = {
    FlowExpired: (410, 'M_FLOW_EXPIRED', 'Start verification again.'),
    GrantExpired: (410, 'M_GRANT_EXPIRED', 'Start a new registration attempt.'),
    FlowLimited: (429, 'M_LIMIT_EXCEEDED', 'Wait before trying again.'),
    FlowMissing: (404, 'M_NOT_FOUND', 'Verification session not found.'),
    FlowNotReady: (409, 'M_FLOW_NOT_READY', 'Verification is not ready.'),
    ReauthRequired: (401, 'M_REAUTH_REQUIRED', 'Verify your sign-in again.'),
    NotEligible: (403, 'M_IDENTITY_INELIGIBLE', 'This verification does not meet the requirements.'),
    ReviewRequired: (409, 'M_REVIEW_REQUIRED', 'Choose account recovery or contact support.'),
    InviteUnavailable: (400, 'M_INVITE_UNAVAILABLE', 'This invitation is unavailable.'),
    RecoveryUnavailable: (400, 'M_RECOVERY_UNAVAILABLE', 'This recovery link is unavailable.'),
    UsernameUnavailable: (409, 'M_USER_IN_USE', 'Choose another username.'),
    IdempotencyConflict: (409, 'M_IDEMPOTENCY_CONFLICT', 'Start a new confirmed attempt.'),
    VerifierUnavailable: (503, 'M_TEMPORARY_UNAVAILABLE', 'Try again later.'),
}

_SESSION = re.compile(r'/verification/sessions/([A-Za-z0-9_-]{22})(?:/([a-z-]+))?')
FEATURES = ('yivi_registration', 'invite_registration', 'existing_account_verification',
            'email_recovery', 'manual_review')


class RequestLimits:
    """Bounded process-local source and global windows; deploy at one writer."""

    def __init__(self, keys, now=monotonic):
        self.keys, self.now = keys, now
        self._sources = {}
        self._global = defaultdict(deque)

    @staticmethod
    def _trim(bucket, cutoff):
        while bucket and bucket[0] <= cutoff:
            bucket.popleft()

    def take(self, source, group):
        rate, maximum = {'read': (90, 3000), 'write': (25, 800),
                         'recovery': (5, 120), 'wallet': (8, 200)}[group]
        now = self.now()
        limit = self._global[group]
        self._trim(limit, now - 60)
        if len(limit) >= maximum:
            raise FlowLimited('Too many requests', ceil(limit[0] + 60 - now))
        key = self.keys.index(b'request-source', group, source)
        if key not in self._sources and len(self._sources) >= 4096:
            self._sources = {k: v for k, v in self._sources.items() if v[-1] > now - 60}
            if len(self._sources) >= 4096:
                raise FlowLimited('Too many requests', 60)
        local = self._sources.setdefault(key, deque())
        self._trim(local, now - 60)
        if len(local) >= rate:
            raise FlowLimited('Too many requests', ceil(local[0] + 60 - now))
        local.append(now)
        limit.append(now)


class IdentityApi:
    def __init__(self, flows, operations, *, minimum_age, features, sources=(),
                 support=None, recovery_queue=None):
        self.flows, self.ops = flows, operations
        self.minimum_age = minimum_age
        self.features = {name: features.get(name) is True for name in FEATURES}
        self.sources = list(sources)
        if any(source not in CREDENTIAL_SOURCES for source in self.sources):
            raise ValueError('Unknown identity credential adapter')
        if not self.sources and (
                self.features['yivi_registration'] or self.features['existing_account_verification']):
            raise ValueError('Enable an accepted production source first')
        self.support = support or {}
        self.recovery_queue = recovery_queue
        self.limits = RequestLimits(operations.store.keys)

    def policy(self):
        return {
            'api_version': 1, 'homeserver': 'https://matrix.deltie.net',
            'server_name': 'deltie.net', 'minimum_age': self.minimum_age,
            'yivi_sources': self.sources if (
                self.features['yivi_registration'] or self.features[
                    'existing_account_verification']) else [],
            'features': self.features,
            **({'support': self.support} if self.support else {}),
        }

    def _feature(self, name):
        if not self.features[name]:
            raise FeatureDisabled()

    @staticmethod
    def _fields(body, required, optional=()):
        if not isinstance(body, dict) or set(body) - set(required) - set(optional) or (
                set(required) - set(body)):
            raise ProtocolError()
        return body

    @staticmethod
    def _password(password):
        if not isinstance(password, str) or not 1 <= len(password) <= 512:
            raise WeakPassword()
        return password

    @staticmethod
    def _username(value):
        try:
            return username_for(value)
        except ValueError:
            raise ApiError(400, 'M_INVALID_USERNAME', 'Choose a valid Matrix username.') from None

    async def dispatch(self, method, path, headers, body, source, adapter):
        limiter = ('recovery' if path.startswith('/recovery/') else
                   'wallet' if method == 'POST' and path == '/verification/sessions' else
                   'read' if method == 'GET' else 'write')
        self.limits.take(source, limiter)
        flow = headers.get('x-send-flow-token')
        key = headers.get('idempotency-key')
        retry = {'status': 'pending', 'poll_after_seconds': 3}

        if (method, path) == ('GET', '/policy'):
            return 200, self.policy()
        if (method, path) == ('GET', '/account/verification'):
            caller = await adapter.authenticate()
            return 200, await self.ops.store.account_status(caller.mxid)
        if (method, path) == ('POST', '/account/reauth'):
            self._feature('existing_account_verification')
            self._fields(body, ('purpose',), ('auth',))
            if body['purpose'] not in ('verify_existing', 'replace_recovery_email'):
                raise ProtocolError()
            caller = await adapter.authenticate()
            return await adapter.reauthenticate(caller, body, self.flows)
        if (method, path) == ('POST', '/verification/sessions'):
            self._fields(body, ('purpose',), ('source',))
            purpose, selected = body['purpose'], body.get('source')
            if selected is not None and selected not in self.sources:
                raise ProtocolError()
            if purpose == 'registration':
                self._feature('yivi_registration')
                return 201, await adapter.worker(self.flows.start, purpose, source=selected)
            if purpose not in ('verify_existing', 'replace_recovery_email'):
                raise ProtocolError()
            self._feature('existing_account_verification')
            caller = await adapter.authenticate()
            return 201, await adapter.worker(
                self.flows.start, purpose, caller=caller, source=selected,
                reauth_token=headers.get('x-send-reauth-token'))

        if match := _SESSION.fullmatch(path):
            locator, action = match.groups()
            if method == 'GET' and action is None:
                caller = await adapter.authenticate() if headers.get('authorization') else None
                return 200, self.flows.poll(locator, flow, caller=caller)
            if method == 'POST' and action == 'authorize-registration':
                self._feature('yivi_registration')
                self._fields(body, ('username',))
                username = self._username(body['username'])
                await adapter.check_username(username)
                return 201, self.flows.authorize_registration(locator, flow, username)
            if method == 'POST' and action == 'confirm':
                self._feature('existing_account_verification')
                self._fields(body, ())
                caller = await adapter.authenticate()
                return 200, await self.flows.confirm_existing(
                    locator, flow, caller=caller, store=self.ops.store)
            if method == 'POST' and action == 'manual-review':
                self._feature('manual_review')
                self._fields(body, ('reason',))
                if body['reason'] not in ('verification_conflict', 'credential_unavailable', 'other'):
                    raise ProtocolError()
                caller = await adapter.authenticate() if headers.get('authorization') else None
                return 202, await self.flows.manual_review(
                    locator, flow, body['reason'], caller=caller, store=self.ops.store)

        if method == 'POST' and path in ('/registrations', '/registrations/invitations'):
            invited = path.endswith('/invitations')
            self._feature('invite_registration' if invited else 'yivi_registration')
            if invited:
                self._fields(body, ('invitation_code', 'username', 'password'))
                username = self._username(body['username'])
                try:
                    request = self.ops.request('invite', key, body['invitation_code'], username=username)
                except IdentityError:
                    raise InviteUnavailable('Invitation is unavailable') from None
            else:
                self._fields(body, ('registration_grant', 'password'))
                if flow is None:
                    raise FlowMissing('Verification session not found')
                try:
                    request = self.ops.request('yivi', key, body['registration_grant'], flow)
                except IdentityError:
                    raise GrantExpired('Registration grant expired or unavailable') from None
            if existing := await self.ops.lookup(request):
                return 200, self._created(existing, invited)
            if not invited:
                username = self.flows.registration_username(request[3], request[2])
            password_hash = await adapter.hash_password(self._password(body['password']))

            async def create(decision=None, check=None):
                return await self.ops.register(
                    request, '@' + username + ':deltie.net', password_hash,
                    decision=decision, within_deadline=check)

            try:
                await adapter.check_username(username, creating=True)
                mxid, fresh = (await create() if invited else
                               await self.flows.apply_registration(
                                   request[3], request[2], username, create))
            except (FlowNotReady, UsernameUnavailable, GrantExpired):
                if existing := await self.ops.lookup(request):
                    return 200, self._created(existing, invited)
                raise
            except adapter.uncertain_errors:
                return 202, retry
            if fresh:
                adapter.post_registration(mxid)
            return (201 if fresh else 200), self._created(mxid, invited)

        if (method, path) == ('POST', '/recovery/email/start'):
            self._feature('email_recovery')
            self._fields(body, ('email',))
            address = body['email']
            if isinstance(address, str) and len(address) <= 254:
                self.recovery_queue.enqueue(address)
            return 202, {'status': 'accepted'}
        if (method, path) == ('POST', '/recovery/email/complete'):
            self._feature('email_recovery')
            self._fields(body, ('recovery_token', 'new_password'))
            try:
                request = self.ops.request('recovery', key, body['recovery_token'])
            except IdentityError:
                raise RecoveryUnavailable('Recovery link is unavailable') from None
            if await self.ops.lookup(request):
                return 200, {'status': 'password_reset'}
            password_hash = await adapter.hash_password(self._password(body['new_password']))
            try:
                await self.ops.recover(request, password_hash)
            except adapter.uncertain_errors:
                return 202, retry
            return 200, {'status': 'password_reset'}
        raise FlowMissing('Verification endpoint not found')

    @staticmethod
    def _created(mxid, invited):
        return {'status': 'created', 'user_id': mxid,
                'registration_method': 'invite' if invited else 'yivi'}
