import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../errors/app_exceptions.dart';
import 'api_config.dart';

typedef TokenRefreshCallback = Future<String?> Function();
typedef DeviceReplacedCallback = Future<void> Function();

class ApiClient {
  final http.Client _httpClient;
  final String baseUrl;
  final Future<String?> Function() getAccessToken;
  final Future<String?> Function() getDeviceId;
  final Future<String?> Function() getDeviceSecret;
  final TokenRefreshCallback? onRefreshToken;
  final DeviceReplacedCallback? onDeviceSessionReplaced;

  ApiClient({
    http.Client? httpClient,
    this.baseUrl = ApiConfig.baseUrl,
    required this.getAccessToken,
    required this.getDeviceId,
    required this.getDeviceSecret,
    this.onRefreshToken,
    this.onDeviceSessionReplaced,
  }) : _httpClient = httpClient ?? http.Client();

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParameters,
    bool authenticated = true,
  }) {
    return _send(
      'GET',
      path,
      queryParameters: queryParameters,
      authenticated: authenticated,
    );
  }

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) {
    return _send(
      'POST',
      path,
      body: body,
      authenticated: authenticated,
    );
  }

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) {
    return _send(
      'PUT',
      path,
      body: body,
      authenticated: authenticated,
    );
  }

  Future<Map<String, dynamic>> delete(
    String path, {
    bool authenticated = true,
  }) {
    return _send(
      'DELETE',
      path,
      authenticated: authenticated,
    );
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Map<String, dynamic>? body,
    bool authenticated = true,
    bool isRetryAfterRefresh = false,
  }) async {
    ApiConfig.assertProductionSafe(configuredBaseUrl: baseUrl);

    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$baseUrl$normalizedPath').replace(
      queryParameters:
          (queryParameters != null && queryParameters.isNotEmpty)
              ? queryParameters
              : null,
    );

    final encodedBody = body != null ? jsonEncode(body) : '';
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    if (authenticated) {
      final token = await getAccessToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    final deviceId = await getDeviceId();
    if (deviceId != null && deviceId.isNotEmpty) {
      headers['X-Device-Id'] = deviceId;
    }

    final deviceSecret = await getDeviceSecret();
    if (deviceSecret != null && deviceSecret.isNotEmpty) {
      final timestamp =
          (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000).toString();
      final signedPath = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
      final signaturePayload = '$method$signedPath$timestamp$encodedBody';
      final hmac = Hmac(sha256, utf8.encode(deviceSecret));
      final digest = hmac.convert(utf8.encode(signaturePayload));
      headers['X-Request-Timestamp'] = timestamp;
      headers['X-Request-Signature'] = digest.toString();
    }

    late http.Response response;
    try {
      final request = http.Request(method, uri);
      request.headers.addAll(headers);
      if (body != null) {
        request.body = encodedBody;
      }

      final streamed = await _httpClient
          .send(request)
          .timeout(ApiConfig.receiveTimeout);
      response = await http.Response.fromStream(streamed);
    } on SocketException {
      throw NetworkRequiredException('Unable to reach server. Check internet connection.');
    } on TimeoutException {
      throw NetworkRequiredException('Server request timed out.');
    } on http.ClientException catch (e) {
      throw NetworkRequiredException('Network error: ${e.message}');
    }

    final decoded = _tryDecodeJson(response.body);
    final errorCode = decoded?['code'] as String?;
    final errorMessage =
        decoded?['detail'] as String? ??
        decoded?['message'] as String? ??
        'Request failed with status ${response.statusCode}';

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return decoded ?? <String, dynamic>{};
    }

    if (response.statusCode == 401) {
      if (errorCode == 'DEVICE_SESSION_REPLACED') {
        if (onDeviceSessionReplaced != null) {
          await onDeviceSessionReplaced!();
        }
        throw DeviceSessionReplacedException(errorMessage);
      }

      if (authenticated &&
          !isRetryAfterRefresh &&
          onRefreshToken != null &&
          errorCode != 'INVALID_CREDENTIALS') {
        final newToken = await onRefreshToken!();
        if (newToken != null && newToken.isNotEmpty) {
          return _send(
            method,
            path,
            queryParameters: queryParameters,
            body: body,
            authenticated: authenticated,
            isRetryAfterRefresh: true,
          );
        }
      }

      throw AuthException(
        errorMessage,
        code: errorCode,
        statusCode: response.statusCode,
      );
    }

    if (response.statusCode == 403 && errorCode == 'SUBSCRIPTION_REQUIRED') {
      throw FeatureGatedException(errorMessage);
    }

    throw ApiException(
      errorMessage,
      code: errorCode,
      statusCode: response.statusCode,
      details: decoded,
    );
  }

  Map<String, dynamic>? _tryDecodeJson(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {'data': decoded};
    } catch (_) {
      return null;
    }
  }
}
