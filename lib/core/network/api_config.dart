class ApiConfig {
  const ApiConfig._();

  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000/api/v1',
  );

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 20);

  /// Default Ed25519 public keys keyed by `kid` for offline entitlement verification.
  /// Replace / extend via secure server key-set updates or build-time config.
  static const Map<String, String> defaultPublicKeysBase64 = {
    'ent-key-2026-12': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
  };
}
