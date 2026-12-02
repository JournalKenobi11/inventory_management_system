import 'package:flutter/foundation.dart';

class ApiConfig {
  const ApiConfig._();

  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://api.vadhvanportlogistics.in/api/v1',
  );

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);

  static const String _placeholderKey =
      'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';

  /// Default Ed25519 public keys keyed by `kid` for offline entitlement verification.
  /// Replace / extend via secure server key-set updates or build-time config.
  static const Map<String, String> defaultPublicKeysBase64 = {
    'ent-key-2026-12': '+8I213WAm7cCePxEkRXgNKvCdDUN9YhSZBOKQwXnIvI=',
  };

  /// Fails fast in release builds if cleartext HTTP or placeholder keys are configured.
  static void assertProductionSafe({
    String? configuredBaseUrl,
    Map<String, String>? publicKeys,
  }) {
    if (!kReleaseMode) return;

    final url = configuredBaseUrl ?? baseUrl;
    if (!url.toLowerCase().startsWith('https://')) {
      throw StateError(
        'Release builds must use an HTTPS API_BASE_URL (got: $url).',
      );
    }

    final keys = publicKeys ?? defaultPublicKeysBase64;
    if (keys.isEmpty || keys.values.any((k) => k == _placeholderKey || k.isEmpty)) {
      throw StateError(
        'Release builds must configure a real Ed25519 public key in ApiConfig.',
      );
    }
  }
}
