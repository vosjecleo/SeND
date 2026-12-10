import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../backend/chat_backend.dart';
import '../services/hosted_identity.dart';
import 'hosted_identity_dialog.dart';

Future<Map<String, Object?>?> loadIdentityReminder(ChatBackend backend) async {
  final api = backend.hostedIdentity;
  if (api == null) return null;
  try {
    final policy = await api.call('/policy');
    if (!hostedIdentityEnabled(policy, 'existing_account_verification')) {
      return null;
    }
    return await api.call('/account/verification', authenticated: true);
  } catch (_) {
    return null;
  }
}

Future<void> maybeShowIdentityReminder(
  BuildContext context,
  ChatBackend backend,
  VoidCallback openSettings,
) async {
  final owner = backend.userId;
  if (owner == null || backend.hostedIdentity == null) return;
  const storage = FlutterSecureStorage();
  final key = 'send.identity.reminder.v1.$owner';
  try {
    if (backend.dismissedIdentityReminder ||
        (await storage.read(key: key)) == 'true') {
      return;
    }
  } catch (_) {
    // The local keyring may be unavailable, but the account flag still works.
  }
  final result = await loadIdentityReminder(backend);
  if (!context.mounted ||
      backend.userId != owner ||
      result == null ||
      result['verification'] == 'yivi_verified') {
    return;
  }
  final open = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Verify your identity'),
      content: const Text(
        'You can verify with Yivi to add a verified recovery email. '
        'You can keep using your existing account without verifying.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Open settings'),
        ),
      ],
    ),
  );
  try {
    await storage.write(key: key, value: 'true');
  } catch (_) {}
  if (backend.userId != owner) return;
  try {
    await backend.dismissIdentityReminder();
  } catch (_) {}
  if (open == true && context.mounted) openSettings();
}

class HostedIdentitySettings extends StatefulWidget {
  const HostedIdentitySettings({
    required this.api,
    required this.userId,
    required this.onChanged,
    super.key,
  });
  final HostedIdentityClient api;
  final String userId;
  final VoidCallback onChanged;

  @override
  State<HostedIdentitySettings> createState() => _HostedIdentitySettingsState();
}

class _HostedIdentitySettingsState extends State<HostedIdentitySettings> {
  Map<String, Object?>? _policy;
  Map<String, Object?>? _account;
  String? _error;
  bool _busy = false;

  static String _checkedReauthToken(Map<String, Object?> result) {
    final token = result['reauth_token'];
    if (token is String && token.isNotEmpty) return token;
    throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
  }

  static String? _passwordChallenge(HostedIdentityError error) {
    final session = error.challenge?['session'];
    final flows = error.challenge?['flows'];
    return session is String &&
            flows is List &&
            flows.any(
              (flow) =>
                  flow is Map &&
                  flow['stages'] is List &&
                  (flow['stages'] as List).contains('m.login.password'),
            )
        ? session
        : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final policy = await widget.api.call('/policy');
      final account =
          hostedIdentityEnabled(policy, 'existing_account_verification')
          ? await widget.api.call('/account/verification', authenticated: true)
          : null;
      if (!mounted) return;
      setState(() {
        _policy = policy;
        _account = account;
        _error = null;
      });
    } on HostedIdentityError catch (error) {
      if (mounted) setState(() => _error = error.userMessage);
    }
  }

  Future<String?> _reauth(String purpose) async {
    Future<Map<String, Object?>> begin() => widget.api.call(
      '/account/reauth',
      body: {'purpose': purpose},
      authenticated: true,
    );
    try {
      return _checkedReauthToken(await begin());
    } on HostedIdentityError catch (error) {
      final session = _passwordChallenge(error);
      if (session == null) rethrow;
      if (!mounted) return null;
      return showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _IdentityPasswordDialog(
          initialSession: session,
          userId: widget.userId,
          authenticate: (session, password) async {
            final result = await widget.api.call(
              '/account/reauth',
              authenticated: true,
              body: {
                'purpose': purpose,
                'auth': {
                  'session': session,
                  'type': 'm.login.password',
                  'identifier': {'type': 'm.id.user', 'user': widget.userId},
                  'password': password,
                },
              },
            );
            return _checkedReauthToken(result);
          },
          restart: () async {
            try {
              return (token: _checkedReauthToken(await begin()), session: null);
            } on HostedIdentityError catch (error) {
              final nextSession = _passwordChallenge(error);
              if (nextSession == null) rethrow;
              return (token: null, session: nextSession);
            }
          },
        ),
      );
    }
  }

  Future<void> _verify({required bool replaceEmail}) async {
    if (_busy || _policy == null) return;
    if (replaceEmail && !hostedIdentityEnabled(_policy!, 'email_recovery')) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    HostedFlow? verification;
    try {
      final purpose = replaceEmail
          ? 'replace_recovery_email'
          : 'verify_existing';
      final auth = await _reauth(purpose);
      if (!mounted || auth == null) return;
      final flow = await showHostedVerification(
        context,
        widget.api,
        _policy!,
        purpose: purpose,
        reauth: auth,
      );
      if (flow == null || !mounted) return;
      verification = flow;
      final account = await widget.api.call(
        '/verification/sessions/${flow.locator}/confirm',
        authenticated: true,
        flow: flow.token,
        body: {},
      );
      if (!mounted) return;
      setState(() => _account = account);
      widget.onChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            replaceEmail ? 'Recovery email updated.' : 'Identity verified.',
          ),
        ),
      );
    } on HostedIdentityError catch (error) {
      if (mounted &&
          error.code == 'M_REVIEW_REQUIRED' &&
          verification != null) {
        await showHostedReview(
          context,
          widget.api,
          _policy!,
          verification,
          authenticated: true,
        );
      }
      if (mounted) setState(() => _error = error.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final policy = _policy;
    final state = _account?['verification'];
    final verified = state == 'yivi_verified';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_account != null)
          Text(switch (state) {
            'yivi_verified' => 'Verified with Yivi',
            'invitation' => 'Registered by invitation. Identity not verified.',
            _ => 'Not verified',
          }),
        const SizedBox(height: 8),
        const Text(
          'Verification helps prevent duplicate accounts, checks age eligibility, and adds a verified recovery email.',
        ),
        const SizedBox(height: 8),
        const Text(
          'Yivi shares your names, date of birth, and verified email. The Dutch Personal Data card can also share your birth city and whether you have Dutch nationality. We keep keyed matches, verification status and date, and an encrypted recovery email. We don’t keep the original disclosure.',
        ),
        const SizedBox(height: 8),
        const Text(
          'Resetting your account password does not restore your encryption keys or encrypted chat history.',
        ),
        if (_error case final error?)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        if (policy == null && _error == null)
          const Padding(
            padding: EdgeInsets.all(12),
            child: CircularProgressIndicator(),
          ),
        if (policy != null) ...[
          if (hostedIdentityEnabled(
            policy,
            'existing_account_verification',
          )) ...[
            if (!verified || hostedIdentityEnabled(policy, 'email_recovery'))
              FilledButton(
                onPressed: _busy || _account == null
                    ? null
                    : () => _verify(replaceEmail: verified),
                child: Text(
                  verified ? 'Change recovery email' : 'Verify with Yivi',
                ),
              ),
          ] else
            const Text('Identity verification isn’t available right now.'),
          IdentitySupport(policy: policy),
        ],
      ],
    );
  }
}

class _IdentityPasswordDialog extends StatefulWidget {
  const _IdentityPasswordDialog({
    required this.initialSession,
    required this.userId,
    required this.authenticate,
    required this.restart,
  });
  final String initialSession;
  final String userId;
  final Future<String> Function(String session, String password) authenticate;
  final Future<({String? token, String? session})> Function() restart;
  @override
  State<_IdentityPasswordDialog> createState() =>
      _IdentityPasswordDialogState();
}

class _IdentityPasswordDialogState extends State<_IdentityPasswordDialog> {
  final _password = TextEditingController();
  late String? _session = widget.initialSession;
  String? _error;
  bool _checking = false;

  Future<void> _submit() async {
    if (_checking || _password.text.isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      if (_session == null) {
        final fresh = await widget.restart();
        if (!mounted) return;
        if (fresh.token case final token?) {
          Navigator.pop(context, token);
          return;
        }
        _session = fresh.session;
      }
      final session = _session!;
      // An attempted challenge may have been used even if the request times out.
      _session = null;
      final token = await widget.authenticate(session, _password.text);
      if (mounted) Navigator.pop(context, token);
    } on HostedIdentityError catch (error) {
      _session = _HostedIdentitySettingsState._passwordChallenge(error);
      if (!mounted) return;
      _password.clear();
      setState(() => _error = error.userMessage);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Verify your sign-in'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Continue as ${widget.userId}'),
        const SizedBox(height: 12),
        AutofillGroup(
          onDisposeAction: AutofillContextAction.cancel,
          child: TextField(
            controller: _password,
            autofocus: true,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            autocorrect: false,
            enableSuggestions: false,
            readOnly: _checking,
            decoration: const InputDecoration(labelText: 'Matrix password'),
            onSubmitted: (_) => _submit(),
          ),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        if (_checking)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _checking ? null : _submit,
        child: Text(_checking ? 'Checking…' : 'Continue'),
      ),
    ],
  );
}
