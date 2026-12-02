import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventory_management_system/core/network/api_client.dart';
import 'package:inventory_management_system/core/network/api_config.dart';

void main() {
  test('ApiConfig defaults are HTTPS and contain a 32-byte Ed25519 key', () {
    expect(ApiConfig.baseUrl.startsWith('https://'), isTrue);
    final pubKey = ApiConfig.defaultPublicKeysBase64['ent-key-2026-12'];
    expect(pubKey, isNotNull);
    expect(base64Decode(pubKey!).length, equals(32));
    ApiConfig.assertProductionSafe();
  });

  test('ApiClient signs path including query parameters with HMAC-SHA256', () async {
    String? capturedSig;
    String? capturedTs;

    final mockHttp = MockClient((request) async {
      capturedSig = request.headers['X-Request-Signature'];
      capturedTs = request.headers['X-Request-Timestamp'];
      return http.Response('{"ok": true}', 200);
    });

    const secret = 'my-device-secret';
    final client = ApiClient(
      httpClient: mockHttp,
      baseUrl: 'https://api.example.com/api/v1',
      getAccessToken: () async => 'tok-1',
      getDeviceId: () async => 'dev-1',
      getDeviceSecret: () async => secret,
    );

    await client.get('/sync/pull', queryParameters: {'after_seq': '42'});

    expect(capturedSig, isNotNull);
    expect(capturedTs, isNotNull);

    final expectedPayload = 'GET/api/v1/sync/pull?after_seq=42${capturedTs!}';
    final expectedSig =
        Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(expectedPayload)).toString();
    expect(capturedSig, equals(expectedSig));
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
      getDeviceSecret: () async => 'sec-1',
      onRefreshToken: () async {
        activeToken = 'fresh-token';
        return activeToken;
      },
    );

    final res = await client.get('/personal-finance/summary');
    expect(res['ok'], isTrue);
    expect(calls, equals(2));
  });
}
