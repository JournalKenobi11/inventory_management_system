import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/core/network/api_client.dart';
import 'package:inventory_management_system/core/network/api_config.dart';
import 'package:inventory_management_system/features/auth/auth.dart';

void main() {
  test('ApiConfig defaults are HTTPS and contain a 32-byte Ed25519 key', () {
    expect(ApiConfig.baseUrl.startsWith('https://'), isTrue);
    final pubKey = ApiConfig.defaultPublicKeysBase64['ent-key-2026-12'];
    expect(pubKey, isNotNull);
    expect(base64Decode(pubKey!).length, equals(32));
    ApiConfig.assertProductionSafe();
  });

  test('ApiClient sends Bearer JWT and X-Device-Id headers with query params', () async {
    String? capturedAuth;
    String? capturedDeviceId;
    Uri? capturedUri;

    final mockHttp = MockClient((request) async {
      capturedAuth = request.headers['Authorization'];
      capturedDeviceId = request.headers['X-Device-Id'];
      capturedUri = request.url;
      return http.Response('{"ok": true}', 200);
    });

    final client = ApiClient(
      httpClient: mockHttp,
      baseUrl: 'https://api.example.com/api/v1',
      getAccessToken: () async => 'tok-1',
      getDeviceId: () async => 'dev-1',
    );

    await client.get('/sync/pull', queryParameters: {'after_seq': '42'});

    expect(capturedAuth, equals('Bearer tok-1'));
    expect(capturedDeviceId, equals('dev-1'));
    expect(capturedUri.toString(), equals('https://api.example.com/api/v1/sync/pull?after_seq=42'));
  });

  test('ApiClient silently refreshes token on 401 and retries request once', () async {
    int calls = 0;
    String activeToken = 'expired-token';

    final mockHttp = MockClient((request) async {
      calls++;
      if (request.headers['Authorization'] == 'Bearer expired-token') {
        return http.Response(
          jsonEncode({'code': 'TOKEN_EXPIRED', 'detail': 'Expired'}),
          401,
        );
      }
      return http.Response(jsonEncode({'ok': true}), 200);
    });

    final client = ApiClient(
      httpClient: mockHttp,
      baseUrl: 'https://api.example.com/api/v1',
      getAccessToken: () async => activeToken,
      getDeviceId: () async => 'dev-1',
      onRefreshToken: () async {
        activeToken = 'fresh-token';
        return activeToken;
      },
    );

    final res = await client.get('/sync/pull');
    expect(res['ok'], isTrue);
    expect(calls, equals(2));
  });

  test('ApiAuthRepository.signup surfaces friendly error on 409 duplicate phone/email', () async {
    final mockHttp = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'code': 'ACCOUNT_ALREADY_EXISTS',
          'detail': 'Duplicate phone',
        }),
        409,
      ),
    );
    final client = ApiClient(
      httpClient: mockHttp,
      baseUrl: 'https://api.example.com/api/v1',
      getAccessToken: () async => null,
      getDeviceId: () async => 'dev-1',
    );
    final repo = ApiAuthRepository(client);

    await expectLater(
      repo.signup(
        email: 'owner@example.com',
        phone: '9876543210',
        password: 'password123',
        displayName: 'Owner',
        businessName: 'Sri Ganesh Motors',
        deviceId: 'dev-1',
        deviceName: 'Phone',
        platform: 'flutter',
      ),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          contains('Account already exists'),
        ),
      ),
    );
  });

  test('ApiClient coalesces concurrent 401 token refreshes into a single call', () async {
    int refreshCalls = 0;
    String currentToken = 'expired-jwt';

    final mockHttp = MockClient((request) async {
      final auth = request.headers['Authorization'];
      if (auth != 'Bearer fresh-jwt') {
        return http.Response('{"code":"TOKEN_EXPIRED"}', 401);
      }
      return http.Response('{"ok":true}', 200);
    });

    final client = ApiClient(
      httpClient: mockHttp,
      baseUrl: 'https://api.example.com/api/v1',
      getAccessToken: () async => currentToken,
      getDeviceId: () async => 'dev-1',
      onRefreshToken: () async {
        refreshCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        currentToken = 'fresh-jwt';
        return currentToken;
      },
    );

    final results = await Future.wait([
      client.get('/a'),
      client.get('/b'),
      client.get('/c'),
    ]);

    expect(refreshCalls, 1);
    expect(results.every((r) => r['ok'] == true), isTrue);
  });
}
