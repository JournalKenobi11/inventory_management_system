import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'feature_key.dart';

class EntitlementHeader {
  final String alg;
  final String typ;
  final String kid;

  const EntitlementHeader({
    required this.alg,
    required this.typ,
    required this.kid,
  });

  factory EntitlementHeader.fromJson(Map<String, dynamic> json) {
    return EntitlementHeader(
      alg: json['alg'] as String? ?? '',
      typ: json['typ'] as String? ?? '',
      kid: json['kid'] as String? ?? '',
    );
  }
}

class EntitlementTokenPayload {
  final String sub;
  final String shopId;
  final String deviceId;
  final SubscriptionTier tier;
  final String status;
  final Set<FeatureKey> features;
  final int maxParts;
  final int maxActiveDevices;
  final DateTime verifiedAt;
  final DateTime offlineGraceUntil;
  final DateTime? subExpiresAt;

  const EntitlementTokenPayload({
    required this.sub,
    required this.shopId,
    required this.deviceId,
    required this.tier,
    required this.status,
    required this.features,
    required this.maxParts,
    required this.maxActiveDevices,
    required this.verifiedAt,
    required this.offlineGraceUntil,
    this.subExpiresAt,
  });

  factory EntitlementTokenPayload.fromJson(Map<String, dynamic> json) {
    final rawFeatures = (json['features'] as List<dynamic>? ?? const [])
        .map((e) => FeatureKey.fromWireKey(e.toString()))
        .whereType<FeatureKey>()
        .toSet();
    final limits = json['limits'] as Map<String, dynamic>? ?? const {};

    return EntitlementTokenPayload(
      sub: json['sub'] as String? ?? '',
      shopId: json['shop_id'] as String? ?? '',
      deviceId: json['device_id'] as String? ?? '',
      tier: SubscriptionTier.fromString(json['tier'] as String?),
      status: json['status'] as String? ?? 'active',
      features: rawFeatures,
      maxParts: (limits['max_parts'] as num?)?.toInt() ??
          FeatureMatrix.freePartLimit,
      maxActiveDevices:
          (limits['max_active_devices'] as num?)?.toInt() ?? 1,
      verifiedAt: DateTime.parse(json['verified_at'] as String).toUtc(),
      offlineGraceUntil:
          DateTime.parse(json['offline_grace_until'] as String).toUtc(),
      subExpiresAt: json['sub_expires_at'] != null
          ? DateTime.tryParse(json['sub_expires_at'] as String)?.toUtc()
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sub': sub,
      'shop_id': shopId,
      'device_id': deviceId,
      'tier': tier.wireName,
      'status': status,
      'features': features.map((f) => f.wireKey).toList(),
      'limits': {
        'max_parts': maxParts,
        'max_active_devices': maxActiveDevices,
      },
      'verified_at': verifiedAt.toUtc().toIso8601String(),
      'offline_grace_until': offlineGraceUntil.toUtc().toIso8601String(),
      if (subExpiresAt != null)
        'sub_expires_at': subExpiresAt!.toUtc().toIso8601String(),
    };
  }
}

class EntitlementTokenVerifier {
  final Ed25519 _ed25519;

  EntitlementTokenVerifier([Ed25519? ed25519])
      : _ed25519 = ed25519 ?? Ed25519();

  /// Verifies an Ed25519 JWS (`header.payload.signature`) against [publicKeysByKid].
  /// Returns null if malformed, `kid` unknown, or signature invalid.
  Future<EntitlementTokenPayload?> verify(
    String token, {
    required Map<String, String> publicKeysByKid,
    String? expectedDeviceId,
  }) async {
    final parts = token.split('.');
    if (parts.length != 3) return null;

    try {
      final headerJson = jsonDecode(
        utf8.decode(_base64UrlDecode(parts[0])),
      ) as Map<String, dynamic>;
      final header = EntitlementHeader.fromJson(headerJson);

      if (header.alg != 'EdDSA' || header.kid.isEmpty) {
        return null;
      }

      final publicKeyB64 = publicKeysByKid[header.kid];
      if (publicKeyB64 == null || publicKeyB64.isEmpty) {
        return null;
      }

      final publicKeyBytes = base64Decode(publicKeyB64);
      final publicKey = SimplePublicKey(
        publicKeyBytes,
        type: KeyPairType.ed25519,
      );

      final signingInput = utf8.encode('${parts[0]}.${parts[1]}');
      final signatureBytes = _base64UrlDecode(parts[2]);
      final valid = await _ed25519.verify(
        signingInput,
        signature: Signature(signatureBytes, publicKey: publicKey),
      );
      if (!valid) return null;

      final payloadJson = jsonDecode(
        utf8.decode(_base64UrlDecode(parts[1])),
      ) as Map<String, dynamic>;
      final payload = EntitlementTokenPayload.fromJson(payloadJson);

      if (expectedDeviceId != null &&
          expectedDeviceId.isNotEmpty &&
          payload.deviceId != expectedDeviceId) {
        return null;
      }

      return payload;
    } catch (_) {
      return null;
    }
  }

  /// Helper used in tests and tooling to sign an entitlement token.
  Future<String> signForTesting({
    required EntitlementHeader header,
    required EntitlementTokenPayload payload,
    required SimpleKeyPair keyPair,
  }) async {
    final headerB64 = _base64UrlEncode(utf8.encode(jsonEncode({
      'alg': header.alg,
      'typ': header.typ,
      'kid': header.kid,
    })));
    final payloadB64 = _base64UrlEncode(utf8.encode(jsonEncode(payload.toJson())));
    final signingInput = utf8.encode('$headerB64.$payloadB64');
    final sig = await _ed25519.sign(signingInput, keyPair: keyPair);
    final sigB64 = _base64UrlEncode(sig.bytes);
    return '$headerB64.$payloadB64.$sigB64';
  }

  List<int> _base64UrlDecode(String input) {
    final normalized = base64Url.normalize(input);
    return base64Url.decode(normalized);
  }

  String _base64UrlEncode(List<int> bytes) {
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}
