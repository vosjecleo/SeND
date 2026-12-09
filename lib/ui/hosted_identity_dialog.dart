import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/hosted_identity.dart';

typedef HostedFlow = ({String locator, String token});

String _message(Object error) => error is HostedIdentityError
    ? error.userMessage
    : 'This service is unavailable right now. Try again later.';

Future<void> _openLink(Uri url) async {
  try {
    await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Keep the QR or support link available; don't log the wallet pointer.
  }
}

Future<bool> _openWallet(Map<String, String> pointer) async {
  try {
    final data = Uri.encodeComponent(jsonEncode(pointer));
    if (defaultTargetPlatform == TargetPlatform.android) {
      if (!kIsWeb) {
        return await const MethodChannel(
              'net.deltie.send/hosted_identity',
            ).invokeMethod<bool>('openYivi', pointer['u']) ??
            false;
      }
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      return await launchUrl(
        Uri.parse(
          'intent://qr/json/$data#Intent;package=org.irmacard.cardemu;'
          'scheme=irma;l.timestamp=$timestamp;end',
        ),
        webOnlyWindowName: '_self',
      );
    }
    return await launchUrl(
      Uri.parse('https://open.yivi.app/-/session#$data'),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    return false;
  }
}

class IdentitySupport extends StatelessWidget {
  const IdentitySupport({required this.policy, super.key});

  final Map<String, Object?> policy;

  @override
  Widget build(BuildContext context) {
    final support = policy['support'];
    final contacts = support is Map ? support : const {};
    final configuredEmail = contacts['email'];
    final emailUri = configuredEmail is String
        ? Uri.tryParse(configuredEmail)
        : null;
    final email =
        emailUri != null &&
            emailUri.scheme == 'mailto' &&
            emailUri.path.isNotEmpty
        ? emailUri
        : Uri(scheme: 'mailto', path: 'support@deltie.net');
    return Wrap(
      children: [
        TextButton(onPressed: () => _openLink(email), child: Text(email.path)),
        for (final (kind, label) in const [
          ('matrix', 'Matrix support'),
          ('sms', 'SMS support'),
          ('web', 'Support page'),
        ])
          if (contacts[kind] case final String value)
            if (Uri.tryParse(value) case final uri?
                when switch (kind) {
                  'matrix' =>
                    uri.scheme == 'matrix' ||
                        uri.scheme == 'https' && uri.host == 'matrix.to',
                  'sms' => uri.scheme == 'sms',
                  _ => uri.scheme == 'https' && uri.host == 'deltie.net',
                })
              TextButton(onPressed: () => _openLink(uri), child: Text(label)),
      ],
    );
  }
}

Future<HostedFlow?> showHostedVerification(
  BuildContext context,
  HostedIdentityClient api,
  Map<String, Object?> policy, {
  String purpose = 'registration',
  String? reauth,
}) => showDialog<HostedFlow>(
  context: context,
  builder: (_) => _HostedVerificationDialog(
    api: api,
    policy: policy,
    purpose: purpose,
    reauth: reauth,
  ),
);

Future<void> showHostedReview(
  BuildContext context,
  HostedIdentityClient api,
  Map<String, Object?> policy,
  HostedFlow flow, {
  bool authenticated = false,
}) async {
  String? reference;
  if (hostedIdentityEnabled(policy, 'manual_review')) {
    try {
      final result = await api.call(
        '/verification/sessions/${flow.locator}/manual-review',
        authenticated: authenticated,
        flow: flow.token,
        body: {'reason': 'verification_conflict'},
      );
      if (result['case_reference'] case final String value) reference = value;
    } on HostedIdentityError {
      // The support links are useful even when the case has expired.
    }
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Contact support'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            reference == null
                ? 'We couldn’t complete automatic verification. Email support for help. Don’t send identity documents.'
                : 'We couldn’t complete automatic verification. Email support with the case reference below. Don’t send identity documents.',
          ),
          if (reference != null) SelectableText('Case reference: $reference'),
          IdentitySupport(policy: policy),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class _HostedVerificationDialog extends StatefulWidget {
  const _HostedVerificationDialog({
    required this.api,
    required this.policy,
    required this.purpose,
    this.reauth,
  });
  final HostedIdentityClient api;
  final Map<String, Object?> policy;
  final String purpose;
  final String? reauth;

  @override
  State<_HostedVerificationDialog> createState() =>
      _HostedVerificationDialogState();
}

class _HostedVerificationDialogState extends State<_HostedVerificationDialog> {
  HostedFlow? _flow;
  Map<String, String>? _pointer;
  Timer? _timer;
  DateTime? _expires;
  String? _error;
  String? _reference;
  String? _selectedSource;
  String _status = 'new';
  bool _busy = false;
  bool get _hasAccount => widget.purpose != 'registration';
  static const _sourceLabels = {
    'brp': 'Dutch personal data (DigiD)',
    'passport': 'Passport',
    'identity_card': 'National ID card',
  };
  Iterable<String> get _sources {
    final advertised = widget.policy['yivi_sources'];
    return advertised is List
        ? _sourceLabels.keys.where(advertised.contains)
        : const [];
  }

  String? get _source => _selectedSource ?? _sources.firstOrNull;

  Future<void> _start() async {
    final source = _source;
    if (_busy || source == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.call(
        '/verification/sessions',
        body: {'purpose': widget.purpose, 'source': source},
        authenticated: _hasAccount,
        freshAuth: widget.reauth,
      );
      final locator = result['session_id'];
      final secret = result['flow_token'];
      if (locator is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(locator) ||
          secret is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(secret) ||
          result['purpose'] != widget.purpose) {
        throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
      }
      final pointer = hostedWalletPointer(result);
      if (!mounted) return;
      setState(() {
        _flow = (locator: locator, token: secret);
        _pointer = pointer;
        _expires = DateTime.tryParse(result['expires_at']?.toString() ?? '');
        _status = 'pending';
      });
      _schedule(result['poll_after_seconds']);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _schedule(Object? seconds) {
    _timer?.cancel();
    final interval = seconds is int ? seconds.clamp(2, 60).toInt() : 2;
    _timer = Timer(Duration(seconds: interval), _poll);
  }

  Future<void> _poll() async {
    final flow = _flow;
    if (!mounted || flow == null || _status != 'pending') return;
    if (_expires case final expires? when DateTime.now().isAfter(expires)) {
      setState(() => _status = 'expired');
      return;
    }
    try {
      final result = await widget.api.call(
        '/verification/sessions/${flow.locator}',
        authenticated: _hasAccount,
        flow: flow.token,
      );
      if (!mounted) return;
      final status = result['status'];
      if (status is! String ||
          !const {
            'pending',
            'ready',
            'contact_support',
            'ineligible',
            'cancelled',
            'expired',
            'consumed',
          }.contains(status)) {
        throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
      }
      setState(() => _status = status);
      if (status == 'pending') _schedule(result['poll_after_seconds']);
    } on HostedIdentityError catch (error) {
      if (!mounted) return;
      if (error.status == 410 || error.status == 404) {
        setState(() => _status = 'expired');
      } else if (error.status == 429 || error.status == 503) {
        _schedule(error.retryAfterSeconds ?? 5);
      } else {
        setState(() {
          _error = error.userMessage;
          _status = 'unavailable';
        });
      }
    }
  }

  Future<void> _review() async {
    final flow = _flow;
    if (_busy || flow == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.call(
        '/verification/sessions/${flow.locator}/manual-review',
        authenticated: _hasAccount,
        flow: flow.token,
        body: {
          'reason': _status == 'pending'
              ? 'credential_unavailable'
              : 'verification_conflict',
        },
      );
      if (!mounted) return;
      if (result['case_reference'] case final String reference) {
        setState(() => _reference = reference);
      }
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final platform = defaultTargetPlatform;
    final mobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final pointer = _pointer;
    final sources = _sources.toList();
    final source = _source;
    return AlertDialog(
      title: const Text('Verify with Yivi'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(switch (_status) {
              'new' =>
                'Yivi shares your names, date of birth, and verified email with Deltie. We keep a pseudonymous match and an encrypted recovery email, not your original disclosure.',
              'pending' when mobile =>
                'Open Yivi to complete the request. When Yivi finishes, you can close Yivi or the browser tab and return to this screen. Keep SeND open.',
              'pending' =>
                'Scan this code with Yivi on your phone. When Yivi finishes, return to this screen. Don’t share this code.',
              'ready' => 'Verification is ready. Continue to apply it.',
              'contact_support' =>
                'We couldn’t complete automatic verification. Email support or try account recovery if you already have an account. Don’t send identity documents.',
              'ineligible' =>
                'This verification doesn’t meet the eligibility requirements.',
              'cancelled' => 'Verification was cancelled.',
              'expired' => 'This verification has expired. Start again.',
              _ => 'Verification is unavailable.',
            }),
            if (_status == 'new' && sources.length > 1) ...[
              const SizedBox(height: 12),
              const Text('Which Yivi card do you want to use?'),
              Wrap(
                spacing: 8,
                children: [
                  for (final option in sources)
                    ChoiceChip(
                      label: Text(_sourceLabels[option]!),
                      selected: source == option,
                      onSelected: _busy
                          ? null
                          : (_) => setState(() => _selectedSource = option),
                    ),
                ],
              ),
            ],
            if (_status == 'new' && source == 'brp') ...[
              const SizedBox(height: 8),
              const Text(
                'Use the Dutch Personal Data (BRP) card issued through DigiD. If the card has your birth city, Yivi can include it automatically. You don’t need to enter it. The card may also share whether you have Dutch nationality.',
              ),
            ],
            if (_status == 'pending' && pointer != null) ...[
              const SizedBox(height: 12),
              Center(
                child: Semantics(
                  label: 'Yivi verification QR code',
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _WalletQr(jsonEncode(pointer)),
                      size: const Size.square(200),
                    ),
                  ),
                ),
              ),
              if (mobile)
                TextButton(
                  onPressed: () async {
                    if (!await _openWallet(pointer) && mounted) {
                      setState(() {
                        _error =
                            'Couldn’t open Yivi. Check that the app is installed, or scan the code from another device.';
                      });
                    }
                  },
                  child: const Text('Open Yivi'),
                ),
              TextButton(
                onPressed: () => _openLink(
                  Uri.parse('https://yivi.app/en/storing_and_sharing/'),
                ),
                child: const Text('Get missing credentials'),
              ),
            ],
            if (hostedIdentityEnabled(widget.policy, 'manual_review') &&
                _reference == null &&
                (_status == 'pending' || _status == 'contact_support'))
              TextButton(
                onPressed: _busy ? null : _review,
                child: const Text('Request manual review'),
              ),
            if (_reference case final reference?)
              SelectableText('Support reference: $reference'),
            if (_error case final error?) Text(error),
            IdentitySupport(policy: widget.policy),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (_status == 'new')
          FilledButton(
            onPressed: _busy || source == null ? null : _start,
            child: const Text('Continue to Yivi'),
          ),
        if (_status == 'ready')
          FilledButton(
            onPressed: () => Navigator.pop(context, _flow),
            child: const Text('Continue'),
          ),
      ],
    );
  }
}

class _WalletQr extends CustomPainter {
  _WalletQr(this.value);
  final String value;

  @override
  void paint(Canvas canvas, Size size) {
    final qr = QrImage(
      QrCode.fromData(data: value, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    final square = (size.shortestSide / (qr.moduleCount + 8)).floorToDouble();
    final offset = (size.shortestSide - square * qr.moduleCount) / 2;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final paint = Paint()..color = Colors.black;
    for (var y = 0; y < qr.moduleCount; y++) {
      for (var x = 0; x < qr.moduleCount; x++) {
        if (qr.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(
              offset + x * square,
              offset + y * square,
              square,
              square,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_WalletQr oldDelegate) => oldDelegate.value != value;
}
