"""Opt-in Deltie Identity API module for monolithic Synapse 1.159.0.

Expose only ROOT through a no-access-log reverse proxy. Do not mount this
module into Synapse before applying the identity schema and staging it.
"""
import hmac
import json
import os
import re
import stat
from pathlib import Path
from time import monotonic, time
from urllib.parse import urlsplit

from identity_api import ApiError, ERRORS, FEATURES, IdentityApi, WeakPassword
from identity_flows import AuthenticatedSession, FlowLimited, VerificationFlows
from identity_mail import RecoveryMail
from identity_operations import IdentityOperations, UsernameUnavailable
from send_identity import IdentityError, IdentitySecrets, IdentityStore, IrmaRequestor

ROOT = '/_synapse/client/send/identity/v1'


def _private_file(filename, maximum):
    with Path(filename).open('rb') as file:
        info = os.fstat(file.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077:
            raise ValueError('Identity secret files must be private regular files')
        value = file.read(maximum + 1)
    if not value or len(value) > maximum:
        raise ValueError('Identity secret file has an invalid size')
    return value


def _signup_closed(config):
    return not any((
        config.registration.enable_registration,
        config.registration.allow_guest_access,
        config.registration.registration_shared_secret,
        config.appservice.app_service_config_files,
        config.oidc.oidc_providers,
        config.saml2.saml2_enabled,
        config.cas.cas_enabled,
        config.jwt.jwt_enabled,
        config.mas.enabled,
    ))


def _json_body(request):
    content_type = request.getHeader('content-type') or ''
    if content_type.split(';', 1)[0].strip().lower() != 'application/json':
        raise ApiError(400, 'M_BAD_JSON', 'Send a JSON request.')
    data = request.content.read(8193)
    try:
        if len(data) > 8192:
            raise ValueError
        value = json.loads(data.decode('utf-8'))
        if not isinstance(value, dict):
            raise ValueError
        return value
    except (ValueError, RecursionError):
        raise ApiError(400, 'M_BAD_JSON', 'Send a valid JSON request.') from None


class _BinaryTransaction:
    """Synapse's psycopg adapter requires bytearray for intentional BYTEA."""

    def __init__(self, native):
        self.native = native

    def execute(self, sql, args=()):
        return self.native.execute(
            sql, tuple(bytearray(value) if isinstance(value, bytes) else value for value in args))

    def __getattr__(self, name):
        return getattr(self.native, name)


class SendIdentity:
    @staticmethod
    def parse_config(value):
        return dict(value)

    def __init__(self, config, api):
        if config.get('enabled') is not True:
            return
        import synapse
        from psycopg2 import InterfaceError, OperationalError
        from synapse.api.errors import InteractiveAuthIncompleteError, StoreError, SynapseError
        from synapse.http.server import DirectServeJsonResource, respond_with_json
        from synapse.logging.context import (
            defer_to_thread, make_deferred_yieldable, run_in_background,
        )
        from synapse.storage.engines import PostgresEngine
        from synapse.types import UserID
        from twisted.internet.defer import DeferredList

        hs = api._hs
        reactor = hs.get_reactor()

        def thread(fn, *args, **kwargs):
            return defer_to_thread(reactor, fn, *args, **kwargs)

        if (synapse.__version__ != '1.159.0' or api.server_name != 'deltie.net' or
                hs.config.worker.worker_app or hs.config.mas.enabled or
                not isinstance(hs.get_datastores().main.database_engine, PostgresEngine)):
            raise ValueError('Identity module requires monolithic Deltie Synapse 1.159.0 with PostgreSQL')

        flags = config.get('features', {})
        if set(flags) - set(FEATURES) or any(type(value) is not bool for value in flags.values()):
            raise ValueError('Invalid identity flags')
        if any(flags.get(name) for name in ('invite_registration', 'yivi_registration')) and not _signup_closed(hs.config):
            raise ValueError('Close all unapproved signup routes before enabling hosted identity signup')
        sources = tuple(source for source in ('brp', 'passport', 'identity_card')
                        if config.get(f'production_{source}_accepted') is True)
        keys = IdentitySecrets(_private_file(config['hmac_key_file'], 32),
                               _private_file(config['email_key_file'], 32))
        minimum_age = config.get('minimum_age', 18)
        verifier = IrmaRequestor(
            config['requestor_url'], config['wallet_origin'],
            _private_file(config['requestor_token_file'], 1024).decode().strip(),
            nationality=config.get('dutch_nationality') is True,
            wallet_path=config.get('wallet_path', '/send-yivi/irma/session/'))
        flows = VerificationFlows(verifier, keys, minimum_age=minimum_age, capacity=32,
                                  sources=sources)
        database = hs.get_datastores().main
        auth_handler, registration = hs.get_auth_handler(), hs.get_registration_handler()

        def recovery_eligible(txn, mxid):
            txn.execute(
                'SELECT name FROM users WHERE name=? AND deactivated=0 '
                'AND is_guest=0 AND NOT COALESCE(locked,FALSE) '
                'AND NOT COALESCE(suspended,FALSE) AND password_hash IS NOT NULL '
                'AND appservice_id IS NULL', (mxid,))
            return auth_handler.can_change_password() and txn.fetchone() is not None

        def provision(txn, mxid, password_hash):
            try:
                # This v1.159 Synapse store transaction creates the actual user
                # and profile, updates stats and invalidates caches. The retry
                # receipt commits together with it; no lookup by MXID guesses
                # which operation was responsible for creating the account.
                database._register_user(
                    txn.native, mxid, password_hash, False, False, None,
                    UserID.from_string(mxid).localpart, False, None, False, False)
            except StoreError as exc:
                if exc.errcode == 'M_USER_IN_USE':
                    raise UsernameUnavailable('Username unavailable') from None
                raise

        def reset_password(txn, mxid, password_hash):
            txn.execute(
                'UPDATE users SET password_hash=? WHERE name=? AND deactivated=0 '
                'AND is_guest=0 AND NOT COALESCE(locked,FALSE) '
                'AND NOT COALESCE(suspended,FALSE) AND password_hash IS NOT NULL '
                'AND appservice_id IS NULL RETURNING name', (password_hash, mxid))
            if not auth_handler.can_change_password() or txn.fetchone() is None:
                return False
            txn.execute('DELETE FROM access_tokens WHERE user_id=? RETURNING token',
                        (mxid,))
            tokens = [(row[0],) for row in txn.fetchall()]
            if tokens:
                database._invalidate_cache_and_stream_bulk(txn.native, database.get_user_by_access_token, tokens)
            txn.execute('DELETE FROM refresh_tokens WHERE user_id=?', (mxid,))
            database._invalidate_cache_and_stream(txn.native, database.get_user_by_id, (mxid,))
            return True

        def run_identity_interaction(name, operation):
            return api.run_db_interaction(name, lambda txn: operation(_BinaryTransaction(txn)))

        store = IdentityStore(run_identity_interaction, keys, lambda: int(time()),
                              recovery_eligible=recovery_eligible)
        operations = IdentityOperations(store, provision, reset_password)

        async def deactivated(mxid, inactive, by_admin):
            if inactive and await database.is_user_erased(mxid):
                try:
                    await store.forget_closed_account(mxid)
                except Exception:
                    # Check again from database state in the cleanup process
                    # without emitting user identifiers or SQL exception detail.
                    return

        async def cleanup():
            try:
                await operations.clean_expired()

                def erased(txn):
                    txn.execute('SELECT v.mxid FROM send_identity_verified v '
                                'JOIN erased_users e ON e.user_id=v.mxid '
                                'JOIN users u ON u.name=v.mxid WHERE u.deactivated=1 LIMIT 100')
                    return [row[0] for row in txn.fetchall()]

                for mxid in await api.run_db_interaction('send_identity_erased_accounts', erased):
                    await store.forget_closed_account(mxid)
            except Exception:
                # The next sweep retries without logging confidential SQL.
                return

        api.register_third_party_rules_callbacks(on_user_deactivation_status_changed=deactivated)
        mail = None
        if flags.get('email_recovery'):
            settings = config['mail']
            mail = RecoveryMail(
                store, thread, smtp_host=settings['host'],
                smtp_port=settings.get('port'), sender=settings['sender'],
                smtp_security=settings.get('security', 'implicit_tls'),
                recovery_url=settings['recovery_page'], username=settings.get('username'),
                password=(_private_file(settings['password_file'], 4096).decode().strip()
                          if 'password_file' in settings else None))
        support = config.get('support', {})
        for field, url in support.items():
            allowed = {'matrix': {'matrix', 'https'}, 'email': {'mailto'},
                       'sms': {'sms'}, 'web': {'https'}}
            if field not in allowed or len(url) > 300 or urlsplit(url).scheme not in allowed[field]:
                raise ValueError('Invalid support link')
            if field == 'web' and urlsplit(url).netloc != 'deltie.net':
                raise ValueError('Support page must be on the identity origin')
        app = IdentityApi(flows, operations, minimum_age=minimum_age, features=flags,
                          sources=sources, support=support, recovery_queue=mail)
        origins = set(config.get('web_origins', [])) | {'https://deltie.net'}
        for origin in origins:
            parts = urlsplit(origin)
            if (parts.scheme != 'https' or not parts.hostname or parts.path or
                    parts.query or parts.fragment or parts.username):
                raise ValueError('Invalid allowed identity web origin')
        challenges = {}
        checking = False

        async def refresh():
            nonlocal checking
            if checking:
                return
            checking = True
            try:
                await make_deferred_yieldable(DeferredList(
                    [run_in_background(thread, flows.refresh_one) for _ in range(4)],
                    consumeErrors=True))
            finally:
                checking = False

        async def post_registration(mxid):
            try:
                user = UserID.from_string(mxid)
                profile = await database.get_profileinfo(user)
                await registration.user_directory_handler.handle_local_profile_change(mxid, profile)
                if not hs.config.consent.user_consent_at_registration:
                    await registration._auto_join_rooms(mxid)
            except Exception:
                # Optional onboarding must not change provisioning provenance.
                return

        api.looping_background_call(refresh, 1000)
        api.looping_background_call(cleanup, 60000)
        if mail is not None:
            api.looping_background_call(mail.deliver_one, 1000)

        class Adapter:
            uncertain_errors = (InterfaceError, OperationalError)

            def __init__(self, request):
                self.request = request
                self.requester = None

            async def authenticate(self):
                authorization = self.request.getHeader('authorization') or ''
                if not re.fullmatch(r'Bearer [^\s,]{1,2048}', authorization):
                    raise ApiError(401, 'M_MISSING_TOKEN', 'Sign in to your Deltie account.')
                try:
                    requester = await api.get_user_by_req(self.request, allow_guest=False)
                    user = await database.get_user_by_id(requester.user.to_string())
                except SynapseError:
                    raise ApiError(401, 'M_UNKNOWN_TOKEN', 'Sign in to your Deltie account.') from None
                if (user is None or user.is_deactivated or user.locked or user.suspended or
                        requester.is_guest or requester.app_service_id is not None or
                        not requester.access_token_id or not hs.is_mine(requester.user) or
                        requester.authenticated_entity != requester.user.to_string()):
                    raise ApiError(403, 'M_FORBIDDEN', 'This account cannot use verification.')
                self.requester = requester
                return AuthenticatedSession(user.user_id.to_string(), str(requester.access_token_id))

            async def reauthenticate(self, caller, body, broker):
                purpose = body['purpose']
                auth = body.get('auth')
                available = await auth_handler._get_available_ui_auth_types(self.requester.user)
                if 'm.login.password' not in available:
                    raise ApiError(403, 'M_REAUTH_UNAVAILABLE', 'Use the configured support channel.')
                now = monotonic()
                for digest, (_, deadline) in list(challenges.items()):
                    if deadline <= now:
                        del challenges[digest]
                bound = keys.index(b'uia-binding', caller.mxid, caller.token_session, purpose)
                previous = None
                if auth is not None:
                    if (not isinstance(auth, dict) or set(auth) != {'session', 'type', 'identifier', 'password'}
                            or auth['type'] != 'm.login.password'
                            or auth['identifier'] != {'type': 'm.id.user', 'user': caller.mxid}
                            or not isinstance(auth['session'], str) or len(auth['session']) > 128
                            or not isinstance(auth['password'], str) or len(auth['password']) > 512):
                        raise ApiError(401, 'M_REAUTH_REQUIRED', 'Verify your sign-in again.')
                    previous = keys.index(b'uia-session', auth['session'])
                    stored = challenges.get(previous)
                    if stored is None or not hmac.compare_digest(stored[0], bound):
                        raise ApiError(401, 'M_REAUTH_REQUIRED', 'Verify your sign-in again.')
                    del challenges[previous]
                try:
                    _, session = await auth_handler.validate_user_via_ui_auth(
                        self.requester, self.request, dict(body), 'verify your SeND account',
                        can_skip_ui_auth=False)
                except InteractiveAuthIncompleteError as challenge:
                    if len(challenges) >= 128:
                        raise FlowLimited('Too many reauthentication attempts') from None
                    digest = keys.index(b'uia-session', challenge.session_id)
                    deadline = stored[1] if previous is not None else now + 300
                    challenges[digest] = (bound, deadline)
                    return 401, {
                        'errcode': 'M_REAUTH_REQUIRED', 'error': 'Verify your sign-in again.',
                        'session': challenge.session_id, 'flows': [{'stages': ['m.login.password']}],
                        'completed': [],
                    }
                except SynapseError:
                    raise ApiError(401, 'M_REAUTH_REQUIRED', 'Verify your sign-in again.') from None
                if previous is None or session != auth['session'] or monotonic() >= stored[1]:
                    raise ApiError(401, 'M_REAUTH_REQUIRED', 'Verify your sign-in again.')
                return 201, broker.issue_after_native_reauth(caller, purpose)

            async def worker(self, fn, *args, **kwargs):
                return await thread(fn, *args, **kwargs)

            async def check_username(self, username, *, creating=False):
                try:
                    if creating:
                        await registration.check_registration_ratelimit(self.request.getClientAddress().host)
                        await registration.auth_blocking.check_auth_blocking()
                    await registration.check_username(username)
                except SynapseError as exc:
                    if exc.errcode == 'M_USER_IN_USE':
                        raise UsernameUnavailable('Username unavailable') from None
                    if exc.code == 429:
                        raise FlowLimited('Too many requests') from None
                    if exc.code == 400:
                        raise ApiError(400, 'M_INVALID_USERNAME', 'Choose a valid Matrix username.') from None
                    raise ApiError(403, 'M_FORBIDDEN', 'Hosted signup is unavailable.') from None

            async def hash_password(self, password):
                try:
                    hs.get_password_policy_handler().validate_password(password)
                    return await auth_handler.hash(password)
                except SynapseError:
                    raise WeakPassword() from None

            def post_registration(self, mxid):
                deferred = run_in_background(post_registration, mxid)
                deferred.addErrback(lambda _: None)

        class Resource(DirectServeJsonResource):
            isLeaf = True

            async def _reply(self, request, method):
                request.setHeader(b'Cache-Control', b'no-store')
                request.setHeader(b'Referrer-Policy', b'no-referrer')
                request.setHeader(b'Vary', b'Origin')
                origin = request.getHeader('origin')
                if origin and origin not in origins:
                    respond_with_json(request, 403, {'errcode': 'M_FORBIDDEN',
                                                    'error': 'This origin is not allowed.'})
                    return
                if origin:
                    request.setHeader(b'Access-Control-Allow-Origin', origin.encode())
                    request.setHeader(b'Access-Control-Allow-Methods', b'GET, POST, OPTIONS')
                    request.setHeader(b'Access-Control-Allow-Headers',
                                      b'Authorization, Content-Type, X-SeND-Reauth-Token, X-SeND-Flow-Token, Idempotency-Key')
                    request.setHeader(b'Access-Control-Expose-Headers', b'Retry-After')
                if method == 'OPTIONS':
                    respond_with_json(request, 200, {})
                    return
                try:
                    if request.args or not request.path.startswith(ROOT.encode() + b'/'):
                        raise ApiError(400, 'M_INVALID_PARAM', 'Check the request path.')
                    headers = {name.lower(): request.getHeader(name) for name in (
                        'Authorization', 'X-SeND-Reauth-Token', 'X-SeND-Flow-Token', 'Idempotency-Key')}
                    status, payload = await app.dispatch(
                        method, request.path[len(ROOT):].decode('ascii'), headers,
                        _json_body(request) if method == 'POST' else {},
                        request.getClientAddress().host, Adapter(request))
                except ApiError as exc:
                    status, payload = exc.status, {'errcode': exc.code, 'error': exc.message}
                except IdentityError as exc:
                    status, code, message = ERRORS.get(type(exc), (400, 'M_INVALID_PARAM', 'Check the request.'))
                    payload = {'errcode': code, 'error': message}
                    if isinstance(exc, FlowLimited):
                        payload['retry_after_ms'] = exc.retry_after * 1000
                except (ValueError, TypeError):
                    status, payload = 400, {'errcode': 'M_INVALID_PARAM', 'error': 'Check the request.'}
                except Exception:
                    # Do not let a traceback or provider body reveal request data.
                    status, payload = 503, {'errcode': 'M_TEMPORARY_UNAVAILABLE', 'error': 'Try again later.'}
                if status == 429:
                    milliseconds = payload.setdefault('retry_after_ms', 2000)
                    request.setHeader(b'Retry-After', str(max(1, (milliseconds + 999) // 1000)).encode())
                respond_with_json(request, status, payload)

            async def _async_render_GET(self, request):
                await self._reply(request, 'GET')

            async def _async_render_POST(self, request):
                await self._reply(request, 'POST')

            async def _async_render_OPTIONS(self, request):
                await self._reply(request, 'OPTIONS')

        api.register_web_resource(ROOT, Resource())
