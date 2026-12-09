import 'dart:convert';

import 'package:deltiecord/services/hosted_identity.dart';
import 'package:deltiecord/ui/hosted_identity_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('verification sends the selected card type to the API', (
    tester,
  ) async {
    final requests = <Map<String, dynamic>>[];
    final api = HostedIdentityClient(
      MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{"errcode":"M_TEMPORARY_UNAVAILABLE"}', 503);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showHostedVerification(context, api, {
              'yivi_sources': ['brp', 'passport', 'identity_card'],
            }),
            child: const Text('Verify'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.text('Dutch personal data (DigiD)'), findsOneWidget);
    await tester.tap(find.text('National ID card'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue to Yivi'));
    await tester.pumpAndSettle();
    expect(requests, [
      {'purpose': 'registration', 'source': 'identity_card'},
    ]);
  });

  test('hosted policy explicitly opts routes in', () {
    final policy = {
      'api_version': 1,
      'homeserver': hostedMatrixUrl,
      'server_name': 'deltie.net',
      'features': {'yivi_registration': true},
    };
    expect(hostedIdentityEnabled(policy, 'yivi_registration'), isTrue);
    expect(hostedIdentityEnabled(policy, 'invite_registration'), isFalse);
    expect(
      hostedIdentityEnabled({
        ...policy,
        'homeserver': 'https://other.example.org',
      }, 'yivi_registration'),
      isFalse,
    );
  });

  test(
    'no query credentials, redirects or Matrix token on public calls',
    () async {
      final requests = <http.Request>[];
      final api = HostedIdentityClient(
        MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        }),
        matrixToken: () => 'synthetic-matrix-token',
      );
      await api.call('/account/verification', authenticated: true);
      await api.call(
        '/registrations/invitations',
        body: {
          'invitation_code': 'synthetic-invite',
          'password': 'synthetic-password',
          'username': 'someone',
        },
        idempotencyKey: HostedIdentityClient.retryKey(),
      );
      for (final request in requests) {
        expect(request.url.origin, 'https://deltie.net');
        expect(request.url.hasQuery, isFalse);
        expect(request.followRedirects, isFalse);
      }
      expect(
        requests.first.headers['authorization'],
        'Bearer synthetic-matrix-token',
      );
      expect(requests.last.headers['authorization'], isNull);
      expect(
        requests.last.headers['idempotency-key'],
        matches(r'^[0-9a-f]{32}$'),
      );
      expect(jsonDecode(requests.last.body)['password'], 'synthetic-password');
      await expectLater(
        api.call('https://other.example.org', authenticated: true),
        throwsA(isA<HostedIdentityError>()),
      );
      expect(requests, hasLength(2));
    },
  );

  test('wallet pointers require the exact hosted HTTPS path and origin', () {
    Map<String, Object?> qr(String url) => {
      'wallet': {
        'protocol': 'irma',
        'session_pointer': {'u': url, 'irmaqr': 'disclosing'},
      },
    };
    const url = 'https://deltie.net/send-yivi/irma/session/wallet-session-123';
    expect(hostedWalletPointer(qr(url))['u'], url);
    for (final incorrect in [
      '$url?x=1',
      '$url#fragment',
      'https:no-authority',
      url.replaceFirst('deltie.net', 'other.example.org'),
      url.replaceFirst('/send-yivi', ''),
      url.replaceFirst('https:', 'http:'),
    ]) {
      expect(
        () => hostedWalletPointer(qr(incorrect)),
        throwsA(isA<HostedIdentityError>()),
      );
    }
  });

  test('polling can honour the broker retry delay', () async {
    final api = HostedIdentityClient(
      MockClient(
        (_) async => http.Response(
          '{"errcode":"M_LIMIT_EXCEEDED","error":"Wait.","retry_after_ms":49000}',
          429,
          headers: {'Retry-After': '49'},
        ),
      ),
    );
    await expectLater(
      api.call('/policy'),
      throwsA(
        isA<HostedIdentityError>()
            .having((error) => error.status, 'status', 429)
            .having((error) => error.retryAfterSeconds, 'seconds', 49),
      ),
    );
  });
}
