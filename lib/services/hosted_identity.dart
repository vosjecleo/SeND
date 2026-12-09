import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const hostedMatrixUrl = 'https://matrix.deltie.net';
const _prefix = '/api/send/identity/v1';

final class HostedIdentityError implements Exception {
  const HostedIdentityError(
    this.status,
    this.code, [
    this.challenge,
    this.retryAfterSeconds,
  ]);
  final int status;
  final String code;
  final Map<String, Object?>? challenge;
  final int? retryAfterSeconds;

  String get userMessage => switch (code) {
    'M_USER_IN_USE' => 'That username is already taken.',
    'M_INVALID_USERNAME' => 'Choose a valid Matrix username.',
    'M_WEAK_PASSWORD' => 'Choose a stronger password.',
    'M_INVITE_UNAVAILABLE' => 'That invitation is unavailable.',
    'M_REVIEW_REQUIRED' => 'Try account recovery or contact support.',
    'M_FLOW_EXPIRED' || 'M_GRANT_EXPIRED' => 'Start verification again.',
    'M_LIMIT_EXCEEDED' => 'Too many requests. Wait and try again.',
    'M_REAUTH_REQUIRED' => 'Check your password or sign in again.',
    'M_REAUTH_UNAVAILABLE' => 'Contact support to verify this account.',
    _ => 'This service is unavailable right now. Try again later.',
  };
}

class HostedIdentityClient {
  HostedIdentityClient(this._http, {this.matrixToken});

  final http.Client _http;
  final String? Function()? matrixToken;

  // Only the built-in hosted origin or a build-time operator setting is used.
  // Nothing in homeserver discovery can alter this endpoint.
  static Uri get base {
    const configured = String.fromEnvironment(
      'SEND_IDENTITY_API',
      defaultValue: 'https://deltie.net$_prefix',
    );
    final uri = Uri.parse(configured);
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.path != _prefix ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const HostedIdentityError(503, 'M_FEATURE_DISABLED');
    }
    if (kIsWeb && Uri.base.origin == 'https://chat.deltie.net') {
      return Uri.parse('${Uri.base.origin}$_prefix');
    }
    return uri;
  }

  static String retryKey() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<Map<String, Object?>> call(
    String path, {
    Map<String, Object?>? body,
    bool authenticated = false,
    String? flow,
    String? freshAuth,
    String? idempotencyKey,
  }) async {
    if (!RegExp(r'^/[a-zA-Z0-9_/-]+$').hasMatch(path)) {
      throw const HostedIdentityError(400, 'M_INVALID_PARAM');
    }
    final origin = base;
    final request = http.Request(
      body == null ? 'GET' : 'POST',
      origin.replace(path: _prefix + path),
    )..followRedirects = false;
    if (authenticated) {
      final token = matrixToken?.call();
      if (token == null || token.isEmpty) {
        throw const HostedIdentityError(401, 'M_MISSING_TOKEN');
      }
      request.headers['Authorization'] = 'Bearer $token';
    }
    if (flow != null) request.headers['X-SeND-Flow-Token'] = flow;
    if (freshAuth != null) request.headers['X-SeND-Reauth-Token'] = freshAuth;
    if (idempotencyKey != null) {
      request.headers['Idempotency-Key'] = idempotencyKey;
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      Future<Map<String, Object?>> send() async {
        final response = await _http.send(request);
        final bytes = <int>[];
        await for (final part in response.stream) {
          if (bytes.length + part.length > 32768) {
            throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
          }
          bytes.addAll(part);
        }
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map<String, Object?>) {
          throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          final code = decoded['errcode'];
          int? retryAfter;
          if (response.statusCode == 429) {
            for (final header in response.headers.entries) {
              if (header.key.toLowerCase() == 'retry-after') {
                retryAfter = int.tryParse(header.value);
                break;
              }
            }
            final milliseconds = decoded['retry_after_ms'];
            if (retryAfter == null && milliseconds is int && milliseconds > 0) {
              retryAfter = (milliseconds + 999) ~/ 1000;
            }
          }
          throw HostedIdentityError(
            response.statusCode,
            code is String ? code : 'M_TEMPORARY_UNAVAILABLE',
            response.statusCode == 401 && code == 'M_REAUTH_REQUIRED'
                ? decoded
                : null,
            retryAfter,
          );
        }
        return decoded;
      }

      return await send().timeout(const Duration(seconds: 15));
    } on HostedIdentityError {
      rethrow;
    } catch (_) {
      // Transport failures may contain request URLs or confidential headers.
      throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
    }
  }
}

bool hostedIdentityEnabled(Map<String, Object?> policy, String feature) {
  final features = policy['features'];
  return policy['api_version'] == 1 &&
      policy['server_name'] == 'deltie.net' &&
      policy['homeserver'] == hostedMatrixUrl &&
      features is Map &&
      features[feature] == true;
}

Map<String, String> hostedWalletPointer(Map<String, Object?> start) {
  final wallet = start['wallet'];
  final pointer = wallet is Map && wallet['protocol'] == 'irma'
      ? wallet['session_pointer']
      : null;
  final url = pointer is Map ? pointer['u'] : null;
  final uri = url is String ? Uri.tryParse(url) : null;
  if (pointer is! Map ||
      pointer['irmaqr'] != 'disclosing' ||
      uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.origin != 'https://deltie.net' ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !RegExp(
        r'^/send-yivi/irma/session/[A-Za-z0-9_-]{16,128}$',
      ).hasMatch(uri.path)) {
    throw const HostedIdentityError(503, 'M_TEMPORARY_UNAVAILABLE');
  }
  return {'u': url as String, 'irmaqr': 'disclosing'};
}
