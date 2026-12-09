"""Bounded in-memory part of the SeND Identity API v1 broker.

The HTTP adapter must supply real Synapse authentication and source/global
limits. Only the server-side scheduler may call refresh_one; public polling
doesn't start a verifier request.
"""
import hmac
import re
import secrets
from dataclasses import dataclass
from datetime import datetime, timezone
from threading import Lock
from time import monotonic, time
from zoneinfo import ZoneInfo

from send_identity import (IdentityDecision, IdentityError, NotEligible,
                           ReviewRequired, VerifierUnavailable, WalletCancelled,
                           WalletExpired)

_LOCATOR = re.compile(r'[A-Za-z0-9_-]{22}')
_AMSTERDAM = ZoneInfo('Europe/Amsterdam')
_FRESH_PURPOSES = frozenset(('verify_existing', 'replace_recovery_email'))
_TTL = 300
_INTERVAL = 2


class FlowMissing(IdentityError):
    pass


class FlowExpired(IdentityError):
    pass


class FlowLimited(IdentityError):
    def __init__(self, message, retry_after=2):
        super().__init__(message)
        self.retry_after = retry_after


class ReauthRequired(IdentityError):
    pass


class FlowNotReady(IdentityError):
    pass


class GrantExpired(IdentityError):
    pass


@dataclass(frozen=True, repr=False)
class AuthenticatedSession:
    """Trusted account and token-session identifiers resolved by Synapse.

    Never construct this from an MXID posted in a JSON body. token_session
    names the authenticated token session, not the token secret or device ID.
    """
    mxid: str
    token_session: str


@dataclass(repr=False)
class _Case:
    purpose: str
    flow_hash: bytes
    binding: bytes | None
    expires: float
    expires_at: str
    next_refresh: float
    next_poll: float
    source: str
    upstream: str | None = None
    decision: IdentityDecision | None = None
    status: str = 'pending'
    busy: bool = True
    username: str | None = None
    grant: bytes | None = None
    grant_expires: float = 0


@dataclass(frozen=True, repr=False)
class _Ticket:
    purpose: str
    binding: bytes
    expires: float


class VerificationFlows:
    """No passwords, Matrix access tokens, wallet results, or civil data stored."""

    def __init__(self, verifier, keys, *, minimum_age=18, capacity=128,
                 now=monotonic, wall_now=time, sources=('brp',)):
        if type(minimum_age) is not int or not 1 <= minimum_age <= 120:
            raise ValueError('Invalid minimum age policy')
        if type(capacity) is not int or not 1 <= capacity <= 1024:
            raise ValueError('Invalid flow capacity')
        self._verifier = verifier
        self._keys = keys
        self._age = minimum_age
        self._capacity = capacity
        self._sources = tuple(sources)
        self._now = now
        self._wall_now = wall_now
        self._lock = Lock()
        self._cases = {}
        self._reauth = {}

    def _binding(self, caller):
        if caller is None:
            return None
        if (not isinstance(caller, AuthenticatedSession) or
                not re.fullmatch(r'@[^:\s]+:deltie\.net', caller.mxid) or
                not isinstance(caller.token_session, str) or not caller.token_session):
            raise FlowMissing('Verification session not found')
        return self._keys.index(b'matrix-session', caller.mxid, caller.token_session)

    def _expires_at(self):
        return datetime.fromtimestamp(self._wall_now() + _TTL, timezone.utc).isoformat(
            timespec='seconds').replace('+00:00', 'Z')

    def _prune(self, now):
        for locator, case in list(self._cases.items()):
            if now >= case.expires + _TTL:
                del self._cases[locator]
            elif now >= case.expires:
                case.upstream = None
                case.decision = None
                case.status = 'expired'
        for digest, ticket in list(self._reauth.items()):
            if now >= ticket.expires:
                del self._reauth[digest]

    def issue_after_native_reauth(self, caller, purpose):
        """Only for the API adapter after Synapse's native UIA succeeded."""
        binding = self._binding(caller)
        if binding is None or purpose not in _FRESH_PURPOSES:
            raise ReauthRequired('Reauthentication required')
        secret = secrets.token_urlsafe(32)
        digest = self._keys.capability(b'reauth', secret)
        with self._lock:
            now = self._now()
            self._prune(now)
            if len(self._reauth) >= self._capacity:
                raise FlowLimited('Too many verification requests')
            self._reauth[digest] = _Ticket(purpose, binding, now + _TTL)
            return {'reauth_token': secret, 'expires_at': self._expires_at()}

    def start(self, purpose, *, caller=None, reauth_token=None, source=None):
        source = source if source is not None else next(iter(self._sources), None)
        if source not in self._sources:
            raise IdentityError('Unsupported credential source')
        binding = self._binding(caller)
        if purpose == 'registration':
            if binding is not None or reauth_token is not None:
                raise IdentityError('Invalid verification request')
            reauth = None
        elif purpose in _FRESH_PURPOSES and binding is not None:
            try:
                reauth = self._keys.capability(b'reauth', reauth_token)
            except IdentityError:
                raise ReauthRequired('Reauthentication required') from None
        else:
            raise ReauthRequired('Reauthentication required')

        flow_token = secrets.token_urlsafe(32)
        locator = secrets.token_urlsafe(16)
        with self._lock:
            now = self._now()
            self._prune(now)
            if len(self._cases) >= self._capacity:
                raise FlowLimited('Too many verification requests')
            if reauth is not None:
                ticket = self._reauth.get(reauth)
                if (ticket is None or ticket.purpose != purpose or
                        not hmac.compare_digest(ticket.binding, binding)):
                    raise ReauthRequired('Reauthentication required')
                del self._reauth[reauth]
            case = _Case(purpose, self._keys.capability(b'flow', flow_token),
                         binding, now + _TTL, self._expires_at(), now, now + _INTERVAL, source)
            self._cases[locator] = case

        try:
            upstream, pointer = self._verifier.start(source=case.source)
        except Exception:
            with self._lock:
                self._cases.pop(locator, None)
            raise VerifierUnavailable('Verifier unavailable') from None

        with self._lock:
            now = self._now()
            if now >= case.expires:
                self._cases.pop(locator, None)
                raise FlowExpired('Verification session expired')
            case.upstream = upstream
            case.busy = False
            return {
                **self._public(locator, case), 'flow_token': flow_token,
                'wallet': {'protocol': 'irma', 'session_pointer': pointer},
            }

    @staticmethod
    def _public(locator, case):
        result = {'session_id': locator, 'purpose': case.purpose,
                  'status': case.status, 'expires_at': case.expires_at}
        if case.status == 'pending':
            result['poll_after_seconds'] = _INTERVAL
        return result

    def _authenticated_case(self, locator, flow_token, caller):
        # Caller holds the lock. A locator by itself never authenticates.
        try:
            binding = self._binding(caller)
            flow_hash = self._keys.capability(b'flow', flow_token)
        except IdentityError:
            raise FlowMissing('Verification session not found') from None
        if not isinstance(locator, str) or not _LOCATOR.fullmatch(locator):
            raise FlowMissing('Verification session not found')
        case = self._cases.get(locator)
        if (case is None or not hmac.compare_digest(case.flow_hash, flow_hash)
                or (case.binding is None) != (binding is None)
                or case.binding is not None and not hmac.compare_digest(case.binding, binding)):
            raise FlowMissing('Verification session not found')
        return case

    def poll(self, locator, flow_token, *, caller=None):
        with self._lock:
            now = self._now()
            case = self._authenticated_case(locator, flow_token, caller)
            self._prune(now)
            if now >= case.expires + _TTL:
                raise FlowExpired('Verification session expired')
            if case.status == 'pending':
                if now < case.next_poll:
                    raise FlowLimited('Wait before polling again')
                case.next_poll = now + _INTERVAL
            return self._public(locator, case)

    async def confirm_existing(self, locator, flow_token, *, caller, store):
        """Only after the adapter verifies the live Matrix session again."""
        with self._lock:
            now = self._now()
            case = self._authenticated_case(locator, flow_token, caller)
            self._prune(now)
            if now >= case.expires:
                raise FlowExpired('Verification session expired')
            if case.purpose not in _FRESH_PURPOSES or caller is None:
                raise FlowMissing('Verification session not found')
            if case.status == 'contact_support':
                raise ReviewRequired('Verification could not be completed')
            replay = case.status == 'consumed'
            if not replay:
                if case.status != 'ready' or case.decision is None or case.busy:
                    raise FlowNotReady('Verification session is not ready')
                case.busy = True
                decision = case.decision

        if not replay:
            status = 'ready'
            try:
                if case.purpose == 'verify_existing':
                    await store.verify_existing(caller.mxid, decision)
                else:
                    await store.change_recovery_address(caller.mxid, decision)
                status = 'consumed'
            except ReviewRequired:
                status = 'contact_support'
                raise
            finally:
                with self._lock:
                    case.busy = False
                    if self._now() < case.expires:
                        case.status = status
                        if status != 'ready':
                            case.decision = None
        return await store.account_status(caller.mxid)

    def authorize_registration(self, locator, token, username):
        secret = secrets.token_urlsafe(32)
        with self._lock:
            now = self._now()
            case = self._authenticated_case(locator, token, None)
            self._prune(now)
            if now >= case.expires:
                raise FlowExpired('Verification session expired')
            if case.status != 'ready' or case.purpose != 'registration' or case.busy:
                raise FlowNotReady('Verification session is not ready')
            if case.username is not None and case.username != username:
                raise FlowNotReady('Start a new verification for a different username')
            case.username = username
            case.grant = self._keys.capability(b'registration-grant', secret)
            case.grant_expires = min(case.expires, now + 120)
            expires_at = datetime.fromtimestamp(
                self._wall_now() + case.grant_expires - now, timezone.utc
            ).isoformat(timespec='seconds').replace('+00:00', 'Z')
        return {'registration_grant': secret, 'username': username, 'expires_at': expires_at}

    @staticmethod
    def _grant_matches(case, scope, grant):
        return (case.purpose == 'registration' and case.grant is not None and
                hmac.compare_digest(case.flow_hash, scope) and
                hmac.compare_digest(case.grant, grant))

    def registration_username(self, scope, grant):
        with self._lock:
            now = self._now()
            self._prune(now)
            for case in self._cases.values():
                if self._grant_matches(case, scope, grant):
                    if case.status == 'ready' and now < case.grant_expires:
                        return case.username
                    break
        raise GrantExpired('Registration grant expired or unavailable')

    async def apply_registration(self, scope, grant, username, create):
        with self._lock:
            now = self._now()
            self._prune(now)
            case = next((case for case in self._cases.values()
                         if self._grant_matches(case, scope, grant)), None)
            if (case is None or case.status != 'ready' or case.username != username
                    or case.decision is None or now >= case.grant_expires):
                raise GrantExpired('Registration grant expired or unavailable')
            if case.busy:
                raise FlowNotReady('Registration is already in progress')
            case.busy = True
            decision = case.decision

        def recheck_deadline():
            return self._now() < case.grant_expires

        status = 'ready'
        try:
            result = await create(decision, recheck_deadline)
            status = 'consumed'
            return result
        except ReviewRequired:
            status = 'contact_support'
            raise
        finally:
            with self._lock:
                case.busy = False
                if self._now() < case.expires:
                    case.status = status
                    if status != 'ready':
                        case.decision = None

    async def manual_review(self, locator, token, reason, *, caller, store):
        if reason not in ('verification_conflict', 'credential_unavailable', 'other'):
            raise IdentityError('Invalid review reason')
        with self._lock:
            now = self._now()
            case = self._authenticated_case(locator, token, caller)
            self._prune(now)
            if now >= case.expires:
                raise FlowExpired('Verification session expired')
            if not (case.status == 'contact_support' or
                    case.status == 'pending' and reason == 'credential_unavailable'):
                raise FlowNotReady('Manual review is unavailable for this session')
            flow_hash, eligibility = case.flow_hash, case.status
        return await store.open_review(flow_hash, reason, eligibility)

    def refresh_one(self):
        """Scheduler-only: fetch at most one due case, never extend its deadline.

        Use a bounded worker pool and schedule independently of HTTP polling.
        Return False when the scheduler has no due work.
        """
        with self._lock:
            now = self._now()
            self._prune(now)
            due = min((entry for entry in self._cases.items()
                       if entry[1].status == 'pending' and not entry[1].busy and
                       entry[1].upstream is not None and entry[1].next_refresh <= now),
                      key=lambda entry: entry[1].next_refresh, default=None)
            if due is None:
                return False
            locator, case = due
            case.busy = True
            upstream = case.upstream

        decision = None
        status = 'pending'
        try:
            today = datetime.fromtimestamp(self._wall_now(), _AMSTERDAM).date()
            decision = self._verifier.decision(
                upstream, self._keys, minimum_age=self._age, today=today, source=case.source)
            status = 'pending' if decision is None else 'ready'
        except NotEligible:
            status = 'ineligible'
        except WalletCancelled:
            status = 'cancelled'
        except WalletExpired:
            status = 'expired'
        except VerifierUnavailable:
            status = 'pending'
        except IdentityError:
            status = 'contact_support'
        finally:
            with self._lock:
                now = self._now()
                self._prune(now)
                case.busy = False
                if self._cases.get(locator) is case and now < case.expires:
                    case.status = status
                    case.decision = decision
                    case.next_refresh = now + _INTERVAL
                    if status != 'pending':
                        case.upstream = None
        return True
