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
    try {
      await widget.api.call(
        '/account/reauth',
        body: {'purpose': purpose},
        authenticated: true,
      );
    } on HostedIdentityError catch (error) {
      final challenge = error.challenge;
      final session = challenge?['session'];
      final flows = challenge?['flows'];
      if (session is! String ||
          flows is! List ||
          !flows.any(
            (flow) =>
                flow is Map &&
                flow['stages'] is List &&
                (flow['stages'] as List).contains('m.login.password'),
          )) {
        rethrow;
      }
      if (!mounted) return null;
      final password = await showDialog<String>(
        context: context,
        builder: (_) => const _IdentityPasswordDialog(),
      );
      if (password == null || !mounted) return null;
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
      if (result['reauth_token'] case final String token) return token;
    }
    throw const HostedIdentityError(401, 'M_REAUTH_REQUIRED');
  }

  Future<void> _verify({required bool replaceEmail}) async {
    if (_busy || _policy == null) return;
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
        if (_error case final error?) Text(error),
        if (policy == null && _error == null)
          const Padding(
            padding: EdgeInsets.all(12),
            child: CircularProgressIndicator(),
          ),
        if (policy != null) ...[
          if (hostedIdentityEnabled(policy, 'existing_account_verification'))
            FilledButton(
              onPressed: _busy || _account == null
                  ? null
                  : () => _verify(replaceEmail: verified),
              child: Text(
                verified ? 'Change recovery email' : 'Verify with Yivi',
              ),
            )
          else
            const Text('Identity verification isn’t available right now.'),
          IdentitySupport(policy: policy),
        ],
      ],
    );
  }
}

class _IdentityPasswordDialog extends StatefulWidget {
  const _IdentityPasswordDialog();
  @override
  State<_IdentityPasswordDialog> createState() =>
      _IdentityPasswordDialogState();
}

class _IdentityPasswordDialogState extends State<_IdentityPasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Verify your sign-in'),
    content: AutofillGroup(
      onDisposeAction: AutofillContextAction.cancel,
      child: TextField(
        controller: _password,
        autofocus: true,
        obscureText: true,
        autofillHints: const [AutofillHints.password],
        autocorrect: false,
        enableSuggestions: false,
        decoration: const InputDecoration(labelText: 'Matrix password'),
        onSubmitted: (password) {
          if (password.isNotEmpty) Navigator.pop(context, password);
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_password.text.isNotEmpty) Navigator.pop(context, _password.text);
        },
        child: const Text('Continue'),
      ),
    ],
  );
}
