#!/usr/bin/env python3
"""Disposable integration check. Never connects to a real verifier or homeserver."""
import json
import os
import secrets
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent
CONTAINER_FILE = '/identity/check_identity_staging.py'
MATRIX = 'http://127.0.0.1:8008'
API = MATRIX + '/_synapse/client/send/identity/v1'


def fixture_config():
    import yaml

    os.umask(0o077)
    home = Path('/tmp/send-identity-fixture')
    home.mkdir()
    os.chdir(home)
    subprocess.run([
        sys.executable, '-m', 'synapse.app.homeserver', '-c', 'homeserver.yaml',
        '--generate-config', '--server-name=deltie.net', '--report-stats=no',
    ], check=True)
    path = home / 'homeserver.yaml'
    config = yaml.safe_load(path.read_text())
    config.pop('registration_shared_secret', None)
    keys = {'hmac': b'h' * 32, 'email': b'e' * 32, 'requestor': b'fixture-auth'}
    for name, value in keys.items():
        (home / name).write_bytes(value)
    config.update({
        'enable_registration': False,
        'allow_guest_access': False,
        'listeners': [{'port': 8008, 'tls': False, 'type': 'http',
                       'bind_addresses': ['127.0.0.1'], 'resources': [{'names': ['client']}]}],
        'database': {'name': 'psycopg2', 'args': {'user': 'postgres', 'database': 'postgres',
                                                'host': '127.0.0.1', 'cp_min': 1, 'cp_max': 4}},
        'modules': [{'module': 'synapse_send_identity.SendIdentity', 'config': {
            'enabled': True, 'production_brp_accepted': True,
            'production_passport_accepted': True, 'production_identity_card_accepted': True,
            'features': {
                'invite_registration': True, 'yivi_registration': True,
                'existing_account_verification': True, 'email_recovery': True,
                'manual_review': True,
            },
            'hmac_key_file': str(home / 'hmac'), 'email_key_file': str(home / 'email'),
            'requestor_token_file': str(home / 'requestor'),
            'requestor_url': 'http://127.0.0.1:8088', 'wallet_origin': 'https://deltie.net',
            'mail': {'host': '127.0.0.1', 'sender': 'fixture@example.org',
                     'recovery_page': 'https://deltie.net/send-recovery/'},
        }}],
    })
    path.write_text(yaml.safe_dump(config))
    subprocess.Popen([sys.executable, CONTAINER_FILE, 'mock'])
    import runpy
    import traceback
    import urllib.request
    from identity_api import IdentityApi
    from identity_mail import RecoveryMail

    def deliver_synthetic_mail(self, recipient, token):
        body = json.dumps({'recipient': recipient, 'url': self.url + '#' + token}).encode()
        with urllib.request.urlopen('http://127.0.0.1:8088/fixture-mail', body, timeout=3):
            pass

    RecoveryMail._send = deliver_synthetic_mail

    original = IdentityApi.dispatch

    async def report_synthetic_failure(self, *args, **kwargs):
        try:
            return await original(self, *args, **kwargs)
        except Exception as exc:
            frames = [(Path(f.filename).name, f.lineno) for f in traceback.extract_tb(exc.__traceback__)]
            print('Fixture handler:', type(exc).__name__, frames, file=sys.stderr, flush=True)
            raise

    IdentityApi.dispatch = report_synthetic_failure

    sys.argv = ['synapse.app.homeserver', '-c', str(path)]
    runpy.run_module('synapse.app.homeserver', run_name='__main__')


def mock():
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from send_identity import BIRTH_CITY, DOCUMENT_IDENTITIES, EMAIL, IDENTITY

    sessions = {}
    delivered = []

    class Mock(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def send_json(self, body):
            value = json.dumps(body).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(value)))
            self.end_headers()
            self.wfile.write(value)

        def do_POST(self):
            if self.path == '/fixture-mail':
                delivered.append(json.loads(self.rfile.read(int(self.headers['Content-Length']))))
                self.send_json({})
                return
            assert self.path == '/session'
            assert self.headers['Authorization'] == 'fixture-auth'
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            assert body['disclose'][1:] == [[[EMAIL]]]
            civil = body['disclose'][0]
            source = next((name for name, fields in DOCUMENT_IDENTITIES.items()
                           if civil == [[*fields[:-1], {'type': fields[-1], 'value': 'yes'}]]),
                          'brp')
            if source == 'brp':
                assert civil == [[*IDENTITY, BIRTH_CITY], list(IDENTITY)]
            token = secrets.token_urlsafe(24)
            sessions[token] = len(sessions), source
            self.send_json({'token': token, 'sessionPtr': {
                'u': 'https://deltie.net/send-yivi/irma/session/wallet-session-123',
                'irmaqr': 'disclosing',
            }})

        def do_GET(self):
            if self.path == '/fixture-mail':
                self.send_json({'messages': list(delivered)})
                return
            token = self.path.split('/')[2]
            assert self.headers['Authorization'] == 'fixture-auth'
            number, source = sessions[token]
            mailbox = ('fixture@example.org' if number == 0 else
                       'different@example.org' if number == 1 else 'another@example.org')
            given = 'Another Person' if number == 2 else 'Synthetic Given'
            if source == 'brp':
                claims = zip((*IDENTITY, BIRTH_CITY), (given, '', 'Fixture', '1993-02-05', 'Fixture City'))
            else:
                claims = zip(DOCUMENT_IDENTITIES[source], (given, 'Fixture', '1993-02-05', 'yes'))
            self.send_json({
                'token': token, 'status': 'DONE', 'type': 'disclosing', 'proofStatus': 'VALID',
                'disclosed': [
                    [{'id': name, 'status': 'PRESENT', 'rawvalue': value} for name, value in claims],
                    [{'id': EMAIL, 'status': 'PRESENT', 'rawvalue': mailbox}],
                ],
            })

    ThreadingHTTPServer(('127.0.0.1', 8088), Mock).serve_forever()


def exercise():
    import urllib.error
    import urllib.request

    import psycopg2

    from send_identity import IdentitySecrets

    keys = IdentitySecrets(b'h' * 32, b'e' * 32)
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def request(url, body=None, headers=None, status=200):
        req = urllib.request.Request(
            url, data=None if body is None else json.dumps(body).encode(),
            headers={'Content-Type': 'application/json', **(headers or {})})
        try:
            response = opener.open(req, timeout=5)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            data = json.load(response)
            if response.code != status:
                # Only expose codes; never dump a response that might contain secrets.
                raise AssertionError((url, response.code, data.get('errcode'), status))
            return data

    def wait_ready(started, more=None):
        route = API + '/verification/sessions/' + started['session_id']
        headers = {'X-SeND-Flow-Token': started['flow_token'], **(more or {})}
        for _ in range(10):
            time.sleep(2.05)
            state = request(route, headers=headers)['status']
            if state == 'ready':
                return route, headers
            assert state == 'pending', state
        raise AssertionError('Verifier did not complete')

    old_password = 'Stage-only test password 1'
    new_password = 'Stage-only test password 2'
    public = request(API + '/policy')
    assert public['api_version'] == 1 and public['yivi_sources'] == ['brp', 'passport', 'identity_card']
    request(MATRIX + '/_matrix/client/v3/register',
            {'username': 'bypass', 'password': old_password}, status=403)
    invite = secrets.token_urlsafe(32)
    with psycopg2.connect(host='127.0.0.1', user='postgres', dbname='postgres') as db:
        with db.cursor() as cur:
            cur.execute('INSERT INTO send_identity_invites (code_hash) VALUES (%s)',
                        (keys.capability(b'invite', invite),))
    body = {'invitation_code': invite, 'username': 'fixture', 'password': old_password}
    retry = {'Idempotency-Key': 'a' * 32}
    assert request(API + '/registrations/invitations', body, retry, 201)['registration_method'] == 'invite'
    assert request(API + '/registrations/invitations', body, retry)['status'] == 'created'
    request(API + '/registrations/invitations', body | {'username': 'second'},
            {'Idempotency-Key': 'b' * 32}, 400)
    print('Signup gate, invitation and retry receipt passed', flush=True)

    user = '@fixture:deltie.net'
    login = {
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': user}, 'password': old_password,
    }
    logged = request(MATRIX + '/_matrix/client/v3/login', login)
    auth = {'Authorization': 'Bearer ' + logged['access_token']}
    assert request(API + '/account/verification', headers=auth)['verification'] == 'invitation'
    purpose = {'purpose': 'verify_existing'}
    challenge = request(API + '/account/reauth', purpose, auth, 401)
    rejected = request(API + '/account/reauth',
                       purpose | {'auth': login | {'session': challenge['session'],
                                                   'password': 'synthetic wrong password'}},
                       auth, 401)
    assert rejected['errcode'] == 'M_REAUTH_REQUIRED'
    assert rejected['session'] == challenge['session']
    fresh = request(API + '/account/reauth', purpose | {'auth': login | {'session': challenge['session']}},
                    auth, 201)
    started = request(API + '/verification/sessions', purpose,
                      auth | {'X-SeND-Reauth-Token': fresh['reauth_token']}, 201)
    route, bound = wait_ready(started, auth)
    assert request(route + '/confirm', {}, bound)['verification'] == 'yivi_verified'
    assert request(route + '/confirm', {}, bound)['recovery_email_configured'] is True
    other_login = request(MATRIX + '/_matrix/client/v3/login', login)
    request(route, headers=bound | {'Authorization': 'Bearer ' + other_login['access_token']},
            status=404)
    print('Native UIA, verifier refresh and session-bound confirmation passed', flush=True)

    duplicate = request(API + '/verification/sessions',
                        {'purpose': 'registration', 'source': 'identity_card'}, status=201)
    route, flow = wait_ready(duplicate)
    grant = request(route + '/authorize-registration', {'username': 'duplicate'}, flow, 201)
    request(API + '/registrations',
            {'registration_grant': grant['registration_grant'], 'password': old_password},
            flow | {'Idempotency-Key': 'c' * 32}, 409)
    assert request(route + '/manual-review', {'reason': 'verification_conflict'}, flow,
                   202)['case_reference']
    print('BRP and ID card matched across sources; different mailbox did not bypass review', flush=True)

    proof = request(API + '/verification/sessions',
                    {'purpose': 'registration', 'source': 'passport'}, status=201)
    route, flow = wait_ready(proof)
    grant = request(route + '/authorize-registration', {'username': 'verified'}, flow, 201)
    registration = {'registration_grant': grant['registration_grant'], 'password': old_password}
    retry = flow | {'Idempotency-Key': 'd' * 32}
    assert request(API + '/registrations', registration, retry, 201)['registration_method'] == 'yivi'
    assert request(API + '/registrations', registration, retry)['user_id'] == '@verified:deltie.net'
    assert request(MATRIX + '/_matrix/client/v3/login', login | {
        'identifier': {'type': 'm.id.user', 'user': '@verified:deltie.net'},
    })['user_id'] == '@verified:deltie.net'
    print('Yivi registration, retry receipt and Matrix login passed', flush=True)

    for email in ('unbound@example.org', 'fixture@example.org'):
        assert request(API + '/recovery/email/start', {'email': email},
                       status=202) == {'status': 'accepted'}
    for _ in range(10):
        time.sleep(0.5)
        messages = request('http://127.0.0.1:8088/fixture-mail')['messages']
        if messages:
            break
    if len(messages) != 1 or messages[0]['recipient'] != 'fixture@example.org':
        raise AssertionError('Expected one message to the verified mailbox')
    url, separator, token = messages[0]['url'].partition('#')
    assert url == 'https://deltie.net/send-recovery/' and separator and len(token) >= 43
    reset = {'recovery_token': token, 'new_password': new_password}
    headers = {'Idempotency-Key': 'e' * 32}
    assert request(API + '/recovery/email/complete', reset, headers)['status'] == 'password_reset'
    assert request(API + '/recovery/email/complete', reset, headers)['status'] == 'password_reset'
    request(MATRIX + '/_matrix/client/v3/account/whoami', headers=auth, status=401)
    request(MATRIX + '/_matrix/client/v3/login', login, status=403)
    assert request(MATRIX + '/_matrix/client/v3/login', login | {'password': new_password})['user_id'] == user
    print('Atomic recovery, token invalidation and credential replacement passed', flush=True)
    if 'Looping call died' in Path('/tmp/send-identity-fixture/homeserver.log').read_text():
        raise AssertionError('A scheduler stopped while serving the fixture')


def run():
    suffix = secrets.token_hex(4)
    postgres = 'send-identity-pg-' + suffix
    synapse = 'send-identity-synapse-' + suffix

    def docker(*args, **kwargs):
        return subprocess.run(['docker', *args], check=True, **kwargs)

    try:
        docker('run', '-d', '--rm', '--name', postgres, '--network', 'none',
               '--memory', '256m', '--memory-swap', '256m', '--cpus', '1',
               '-e', 'POSTGRES_HOST_AUTH_METHOD=trust',
               '-e', 'POSTGRES_INITDB_ARGS=--locale=C --encoding=UTF8', 'postgres:16-alpine',
               stdout=subprocess.DEVNULL)
        for _ in range(30):
            ready = subprocess.run(['docker', 'exec', postgres, 'pg_isready', '-h', '127.0.0.1', '-q'])
            if ready.returncode == 0:
                break
            time.sleep(1)
        with (ROOT / 'identity_schema.sql').open('rb') as schema:
            docker('exec', '-i', postgres, 'psql', '-X', '-U', 'postgres',
                   '-v', 'ON_ERROR_STOP=1', stdin=schema, stdout=subprocess.DEVNULL)
        docker('run', '-d', '--name', synapse, '--network', 'container:' + postgres,
               '--memory', '768m', '--memory-swap', '768m', '--cpus', '1',
               '--mount', f'type=bind,src={ROOT},dst=/identity,readonly', '-e', 'PYTHONPATH=/identity',
               '--entrypoint', 'python', 'matrixdotorg/synapse:v1.159.0', CONTAINER_FILE, 'serve',
               stdout=subprocess.DEVNULL)
        for _ in range(60):
            ready = subprocess.run([
                'docker', 'exec', synapse, 'python', '-c',
                f'import urllib.request; urllib.request.urlopen("{MATRIX}/_matrix/client/versions", timeout=1)',
            ], capture_output=True)
            if ready.returncode == 0:
                break
            state = subprocess.run(
                ['docker', 'inspect', '-f', '{{.State.Running}}', synapse],
                capture_output=True, text=True, check=True)
            if state.stdout.strip() != 'true':
                raise RuntimeError('Isolated Synapse exited')
            time.sleep(1)
        else:
            raise RuntimeError('Isolated Synapse did not start')
        docker('exec', synapse, 'python', CONTAINER_FILE, 'exercise')
    except Exception:
        # This fixture contains synthetic data only. Show startup diagnostics.
        subprocess.run(['docker', 'logs', '--tail', '35', synapse], check=False)
        subprocess.run(['docker', 'exec', synapse, 'tail', '-100',
                        '/tmp/send-identity-fixture/homeserver.log'], check=False)
        raise
    finally:
        for target in (synapse, postgres):
            subprocess.run(['docker', 'stop', '-t', '3', target],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
        subprocess.run(['docker', 'rm', synapse], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, check=False)


if __name__ == '__main__':
    {'serve': fixture_config, 'mock': mock, 'exercise': exercise}.get(
        sys.argv[1] if len(sys.argv) > 1 else '', run)()
