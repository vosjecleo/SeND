import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/hosted_identity.dart';
import 'hosted_identity_dialog.dart';

Future<String?> showHostedSignup(BuildContext context) =>
    showDialog<String>(context: context, builder: (_) => const _HostedSignup());

Future<void> showHostedPasswordRecovery(
  BuildContext context,
  HostedIdentityClient api,
  Map<String, Object?> policy,
) => showDialog<void>(
  context: context,
  builder: (_) => _HostedPasswordRecovery(api: api, policy: policy),
);

class _HostedSignup extends StatefulWidget {
  const _HostedSignup();

  @override
  State<_HostedSignup> createState() => _HostedSignupState();
}

class _HostedSignupState extends State<_HostedSignup> {
  final _http = http.Client();
  late final _api = HostedIdentityClient(_http);
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _invitation = TextEditingController();
  final _form = GlobalKey<FormState>();
  Map<String, Object?>? _policy;
  HostedFlow? _flow;
  String? _grant;
  String? _retryKey;
  String? _message;
  bool _inProgress = false;
  bool _useInvite = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final policy = await _api.call('/policy');
      if (!mounted) return;
      setState(() {
        _policy = policy;
        _useInvite = !hostedIdentityEnabled(policy, 'yivi_registration');
      });
    } on HostedIdentityError catch (error) {
      if (mounted) setState(() => _message = error.userMessage);
    }
  }

  Future<void> _submit() async {
    if (_inProgress || !_form.currentState!.validate()) return;
    setState(() {
      _inProgress = true;
      _message = null;
    });
    try {
      if (!_useInvite && _grant == null) {
        _flow ??= await showHostedVerification(context, _api, _policy!);
        final flow = _flow;
        if (flow == null || !mounted) return;
        final grant = await _api.call(
          '/verification/sessions/${flow.locator}/authorize-registration',
          flow: flow.token,
          body: {'username': _username.text.trim()},
        );
        if (grant['registration_grant'] case final String value) {
          _grant = value;
        } else {
          throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
        }
      }
      if (!mounted) return;
      _retryKey ??= HostedIdentityClient.retryKey();
      final result = await _api.call(
        _useInvite ? '/registrations/invitations' : '/registrations',
        flow: _useInvite ? null : _flow?.token,
        idempotencyKey: _retryKey,
        body: _useInvite
            ? {
                'invitation_code': _invitation.text.trim(),
                'username': _username.text.trim(),
                'password': _password.text,
              }
            : {'registration_grant': _grant, 'password': _password.text},
      );
      if (!mounted) return;
      if (result['status'] == 'created' && result['user_id'] is String) {
        Navigator.pop(context, result['user_id']);
      } else {
        setState(
          () => _message =
              'Account creation is pending. Wait a moment, then retry this attempt.',
        );
      }
    } on HostedIdentityError catch (error) {
      if (!mounted) return;
      final flow = _flow;
      if (error.code == 'M_REVIEW_REQUIRED' && flow != null) {
        await showHostedReview(context, _api, _policy!, flow);
      }
      if (!mounted) return;
      setState(() {
        _message = error.userMessage;
        if (error.status == 410 || error.code == 'M_REVIEW_REQUIRED') {
          _flow = null;
          _grant = null;
          _retryKey = null;
        } else if (error.status == 400 || error.code == 'M_USER_IN_USE') {
          _grant = null;
          _retryKey = null;
          if (error.code == 'M_USER_IN_USE') _flow = null;
        }
      });
    } finally {
      if (mounted) setState(() => _inProgress = false);
    }
  }

  @override
  void dispose() {
    _http.close();
    _username.dispose();
    _password.dispose();
    _confirm.dispose();
    _invitation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final policy = _policy;
    final yivi =
        policy != null && hostedIdentityEnabled(policy, 'yivi_registration');
    final invite =
        policy != null && hostedIdentityEnabled(policy, 'invite_registration');
    final locked = _inProgress || _retryKey != null;
    return AlertDialog(
      title: const Text('Create a Deltie account'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (policy == null && _message == null)
                const Center(child: CircularProgressIndicator()),
              if (policy != null && !yivi && !invite)
                const Text(
                  'Hosted signup is currently unavailable. You can still sign in to Matrix.',
                ),
              if (yivi || invite) ...[
                if (yivi && invite)
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Yivi')),
                      ButtonSegment(value: true, label: Text('Invitation')),
                    ],
                    selected: {_useInvite},
                    onSelectionChanged: locked
                        ? null
                        : (value) => setState(() => _useInvite = value.first),
                  ),
                if (!_useInvite && yivi)
                  Text(
                    'Verify with Yivi to register. Minimum age: ${policy['minimum_age']}.',
                  ),
                TextFormField(
                  controller: _username,
                  enabled: !locked,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Username'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Choose a username.'
                      : null,
                ),
                if (_useInvite)
                  TextFormField(
                    controller: _invitation,
                    enabled: !locked,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Invitation code',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter your invitation code.'
                        : null,
                  ),
                TextFormField(
                  controller: _password,
                  enabled: !locked,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'New password'),
                  validator: (value) => value == null || value.isEmpty
                      ? 'Choose a password.'
                      : null,
                ),
                TextFormField(
                  controller: _confirm,
                  enabled: !locked,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Confirm password',
                  ),
                  validator: (value) =>
                      value != _password.text ? 'Passwords don’t match.' : null,
                ),
              ],
              if (_message case final message?) Text(message),
              if (policy != null) ...[
                IdentitySupport(policy: policy),
                if (hostedIdentityEnabled(policy, 'email_recovery'))
                  TextButton(
                    onPressed: () =>
                        showHostedPasswordRecovery(context, _api, policy),
                    child: const Text('Recover an existing account'),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (yivi || invite)
          FilledButton(
            onPressed: _inProgress ? null : _submit,
            child: Text(_retryKey != null ? 'Retry' : 'Create account'),
          ),
      ],
    );
  }
}

class _HostedPasswordRecovery extends StatefulWidget {
  const _HostedPasswordRecovery({required this.api, required this.policy});
  final HostedIdentityClient api;
  final Map<String, Object?> policy;

  @override
  State<_HostedPasswordRecovery> createState() =>
      _HostedPasswordRecoveryState();
}

class _HostedPasswordRecoveryState extends State<_HostedPasswordRecovery> {
  final _mailbox = TextEditingController();
  String? _message;
  bool _busy = false;

  Future<void> _send() async {
    if (_mailbox.text.trim().isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.api.call(
        '/recovery/email/start',
        body: {'email': _mailbox.text.trim()},
      );
      if (!mounted) return;
      _mailbox.clear();
      setState(
        () => _message =
            'If that email is configured for recovery, you’ll receive a reset link.',
      );
    } on HostedIdentityError catch (error) {
      if (mounted) setState(() => _message = error.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _mailbox.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Recover a Deltie account'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Use the email you verified for recovery. A reset does not restore encryption keys or encrypted chat history.',
        ),
        TextField(
          controller: _mailbox,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: 'Recovery email'),
          onSubmitted: (_) => _send(),
        ),
        if (_message case final message?) Text(message),
        IdentitySupport(policy: widget.policy),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      FilledButton(
        onPressed: _busy ? null : _send,
        child: const Text('Send reset link'),
      ),
    ],
  );
}
