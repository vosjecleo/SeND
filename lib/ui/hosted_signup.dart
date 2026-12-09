import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInput;
import 'package:http/http.dart' as http;

import '../services/hosted_identity.dart';
import 'hosted_identity_dialog.dart';

Future<String?> showHostedSignup(BuildContext context) =>
    Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const _HostedSignup()),
    );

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
        TextInput.finishAutofillContext();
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
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 28,
                  ),
                  child: AutofillGroup(
                    onDisposeAction: AutofillContextAction.cancel,
                    child: Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('Back to sign in'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Create a Deltie account',
                            style: theme.textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 20),
                          if (policy == null && _message == null)
                            const Center(child: CircularProgressIndicator()),
                          if (policy != null && !yivi && !invite)
                            const Text(
                              'Hosted signup is currently unavailable. You can still sign in to Matrix.',
                            ),
                          if (yivi || invite) ...[
                            if (yivi && invite)
                              SegmentedButton<bool>(
                                expandedInsets: EdgeInsets.zero,
                                segments: const [
                                  ButtonSegment(
                                    value: false,
                                    label: Text('Yivi'),
                                  ),
                                  ButtonSegment(
                                    value: true,
                                    label: Text('Invitation'),
                                  ),
                                ],
                                selected: {_useInvite},
                                onSelectionChanged: locked
                                    ? null
                                    : (value) => setState(
                                        () => _useInvite = value.first,
                                      ),
                              ),
                            const SizedBox(height: 12),
                            Text(
                              _useInvite
                                  ? 'Use the single-use invitation code you received.'
                                  : 'Verify with Yivi to register. Minimum age: ${policy['minimum_age']}.',
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 24),
                            TextFormField(
                              controller: _username,
                              enabled: !locked,
                              autocorrect: false,
                              autofillHints: const [AutofillHints.newUsername],
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'Username',
                              ),
                              validator: (value) =>
                                  value == null || value.trim().isEmpty
                                  ? 'Choose a username.'
                                  : null,
                            ),
                            const SizedBox(height: 16),
                            if (_useInvite) ...[
                              TextFormField(
                                controller: _invitation,
                                enabled: !locked,
                                obscureText: true,
                                autocorrect: false,
                                enableSuggestions: false,
                                textInputAction: TextInputAction.next,
                                decoration: const InputDecoration(
                                  labelText: 'Invitation code',
                                ),
                                validator: (value) =>
                                    value == null || value.trim().isEmpty
                                    ? 'Enter your invitation code.'
                                    : null,
                              ),
                              const SizedBox(height: 16),
                            ],
                            TextFormField(
                              controller: _password,
                              enabled: !locked,
                              obscureText: true,
                              autocorrect: false,
                              enableSuggestions: false,
                              autofillHints: const [AutofillHints.newPassword],
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: 'New password',
                              ),
                              validator: (value) =>
                                  value == null || value.isEmpty
                                  ? 'Choose a password.'
                                  : null,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _confirm,
                              enabled: !locked,
                              obscureText: true,
                              autocorrect: false,
                              enableSuggestions: false,
                              autofillHints: const [AutofillHints.newPassword],
                              decoration: const InputDecoration(
                                labelText: 'Confirm password',
                              ),
                              validator: (value) => value != _password.text
                                  ? 'Passwords don’t match.'
                                  : null,
                            ),
                          ],
                          if (_message case final message?) ...[
                            const SizedBox(height: 12),
                            Semantics(liveRegion: true, child: Text(message)),
                          ],
                          if (yivi || invite) ...[
                            const SizedBox(height: 24),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              onPressed: _inProgress ? null : _submit,
                              child: Text(
                                _retryKey != null ? 'Retry' : 'Create account',
                              ),
                            ),
                          ],
                          if (policy != null) ...[
                            const SizedBox(height: 12),
                            IdentitySupport(policy: policy),
                            if (hostedIdentityEnabled(policy, 'email_recovery'))
                              TextButton(
                                onPressed: () => showHostedPasswordRecovery(
                                  context,
                                  _api,
                                  policy,
                                ),
                                child: const Text(
                                  'Recover an existing account',
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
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
