import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
  final TokenRefreshCallback? onRefreshToken;
  final DeviceReplacedCallback? onDeviceSessionReplaced;

  Future<String?>? _inFlightRefresh;

  ApiClient({
    http.Client? httpClient,
    this.baseUrl = ApiConfig.baseUrl,
    required this.getAccessToken,
    required this.getDeviceId,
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
    Duration? timeout,
  }) {
    return _send(
      'POST',
      path,
      body: body,
      authenticated: authenticated,
      timeout: timeout,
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
    Duration? timeout,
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

    final effectiveTimeout = timeout ?? ApiConfig.receiveTimeout;
    late http.Response response;
    try {
      final request = http.Request(method, uri);
      request.headers.addAll(headers);
      if (body != null) {
        request.body = encodedBody;
      }

      response = await (() async {
        final streamed = await _httpClient.send(request);
        return http.Response.fromStream(streamed);
      })()
          .timeout(effectiveTimeout);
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
        final newToken = await _coalescedRefresh();
        if (newToken != null && newToken.isNotEmpty) {
          return _send(
            method,
            path,
            queryParameters: queryParameters,
            body: body,
            authenticated: authenticated,
            isRetryAfterRefresh: true,
            timeout: timeout,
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

  Future<String?> _coalescedRefresh() {
    final existing = _inFlightRefresh;
    if (existing != null) return existing;

    final future = onRefreshToken!().whenComplete(() {
      _inFlightRefresh = null;
    });
    _inFlightRefresh = future;
    return future;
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
