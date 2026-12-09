import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../backend/chat_backend.dart';
import '../models/chat_models.dart';
import 'web_login_form.dart';
import 'browser_login_dialog.dart';
import 'socks_proxy_settings.dart';
import 'hosted_signup.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({required this.backend, super.key});

  final ChatBackend backend;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _homeserver = TextEditingController(text: 'https://matrix.deltie.net');
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _showPassword = false;
  String? _createdUsername;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final uri = normalizedHomeserverUri(_homeserver.text);
    if (uri == null) return;
    await widget.backend.login(
      homeserver: uri,
      username: normalizedMatrixLoginName(_username.text),
      password: _password.text,
    );
    if (widget.backend.status == SessionStatus.signedIn) {
      TextInput.finishAutofillContext();
    }
  }

  @override
  void dispose() {
    _homeserver.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loading = widget.backend.status == SessionStatus.signingIn;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: AutofillGroup(
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!kIsWeb) const SocksProxySettingsTile(),
                        Icon(
                          Icons.forum_rounded,
                          size: 54,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'SeND',
                          style: Theme.of(context).textTheme.headlineLarge,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Sign in to Matrix',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 28),
                        TextButton.icon(
                          onPressed: loading
                              ? null
                              : () => showDialog<void>(
                                  context: context,
                                  builder: (_) => BrowserLoginDialog(
                                    backend: widget.backend,
                                    homeserver: _homeserver.text,
                                  ),
                                ),
                          icon: const Icon(Icons.open_in_browser),
                          label: const Text('SSO / browser sign-in'),
                        ),
                        if (kIsWeb)
                          WebLoginForm(
                            registering: false,
                            loading: loading,
                            createdUsername: _createdUsername,
                            onSubmit: (server, username, password) {
                              _homeserver.text = server;
                              _username.text = username;
                              _password.text = password;
                              _submit();
                            },
                          )
                        else ...[
                          TextFormField(
                            controller: _homeserver,
                            // A server address is configuration, not a login
                            // credential for the browser's autofill group.
                            autofillHints: null,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            textInputAction: TextInputAction.next,
                            enabled: !loading,
                            decoration: const InputDecoration(
                              labelText: 'Homeserver',
                              hintText: 'https://matrix.example.org',
                              border: InputBorder.none,
                            ),
                            validator: (value) {
                              final uri = normalizedHomeserverUri(value ?? '');
                              return uri == null
                                  ? 'Enter a valid homeserver address.'
                                  : null;
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _username,
                            autofillHints: const [AutofillHints.username],
                            autocorrect: false,
                            textInputAction: TextInputAction.next,
                            enabled: !loading,
                            decoration: const InputDecoration(
                              labelText: 'Username or Matrix ID',
                              border: InputBorder.none,
                            ),
                            validator: (value) {
                              final username = value?.trim() ?? '';
                              if (username.isEmpty) {
                                return 'Enter your username.';
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _password,
                            autofillHints: const [AutofillHints.password],
                            enabled: !loading,
                            obscureText: !_showPassword,
                            autocorrect: false,
                            enableSuggestions: false,
                            onFieldSubmitted: (_) {
                              if (!loading) _submit();
                            },
                            decoration: InputDecoration(
                              labelText: 'Password',
                              border: InputBorder.none,
                              suffixIcon: IconButton(
                                tooltip: _showPassword
                                    ? 'Hide password'
                                    : 'Show password',
                                onPressed: () => setState(
                                  () => _showPassword = !_showPassword,
                                ),
                                icon: Icon(
                                  _showPassword
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                              ),
                            ),
                            validator: (value) => value == null || value.isEmpty
                                ? 'Enter your password.'
                                : null,
                          ),
                          if (widget.backend.error case final error?) ...[
                            const SizedBox(height: 12),
                            Text(
                              error,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          FilledButton(
                            onPressed: loading ? null : _submit,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              child: Text(loading ? 'Signing in…' : 'Sign in'),
                            ),
                          ),
                        ],
                        if (kIsWeb && widget.backend.error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            widget.backend.error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                        TextButton(
                          onPressed: loading
                              ? null
                              : () async {
                                  widget.backend.clearError();
                                  final username = await showHostedSignup(
                                    context,
                                  );
                                  if (!context.mounted || username == null) {
                                    return;
                                  }
                                  _homeserver.text =
                                      'https://matrix.deltie.net';
                                  _username.text = normalizedMatrixLoginName(
                                    username,
                                  );
                                  _password.clear();
                                  setState(
                                    () => _createdUsername = _username.text,
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Account created. Sign in with your new password.',
                                      ),
                                    ),
                                  );
                                },
                          child: const Text('Create an account on Deltie'),
                        ),
                      ],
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

/// Accepts the hostname-oriented input people commonly use for homeservers.
Uri? normalizedHomeserverUri(String input) {
  final value = input.trim();
  if (value.isEmpty) return null;
  final withScheme = value.contains('://') ? value : 'https://$value';
  final uri = Uri.tryParse(withScheme);
  if (uri == null || uri.scheme != 'https' || !uri.hasAuthority) return null;
  return uri;
}

/// Synapse accepts a localpart consistently even when deployments reject a
/// fully-qualified Matrix ID in the password-login identifier.
String normalizedMatrixLoginName(String input) {
  final value = input.trim();
  if (!value.startsWith('@')) return value;
  final separator = value.indexOf(':', 1);
  return separator > 1 ? value.substring(1, separator) : value;
}

bool isValidDeltiecordLocalpart(String input) =>
    RegExp(r'^[a-z0-9._=\-/]+$').hasMatch(input.trim());
