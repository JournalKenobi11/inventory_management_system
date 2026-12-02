import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/core/feature_gate/clock_guard.dart';
import 'package:inventory_management_system/core/feature_gate/entitlement_token.dart';
import 'package:inventory_management_system/core/feature_gate/feature_gate_service.dart';
import 'package:inventory_management_system/core/feature_gate/feature_key.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';

void main() {
  late InMemorySecureStorageService storage;
  late EntitlementTokenVerifier verifier;
  late Ed25519 ed25519;

  setUp(() {
    storage = InMemorySecureStorageService();
    verifier = EntitlementTokenVerifier();
    ed25519 = Ed25519();
  });

  test('verifies Ed25519 token, supports kid key rotation, and unlocks features within 24h', () async {
    final keyPairV1 = await ed25519.newKeyPair();
    final keyPairV2 = await ed25519.newKeyPair();
    final pubV1 = base64Encode((await keyPairV1.extractPublicKey()).bytes);
    final pubV2 = base64Encode((await keyPairV2.extractPublicKey()).bytes);

    final now = DateTime.utc(2026, 12, 1, 10, 0);
    final payload = EntitlementTokenPayload(
      sub: 'user-1',
      shopId: 'shop-1',
      deviceId: 'dev-1',
      tier: SubscriptionTier.pro,
      status: 'active',
      features: {FeatureKey.corePos, FeatureKey.serverSync, FeatureKey.reportsAdvanced},
      maxParts: -1,
      maxActiveDevices: 1,
      verifiedAt: now,
      offlineGraceUntil: now.add(const Duration(hours: 24)),
    );

    final tokenV1 = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-v1'),
      payload: payload,
      keyPair: keyPairV1,
    );

    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'kid-v1': pubV1, 'kid-v2': pubV2},
      nowProvider: () => now.add(const Duration(hours: 12)),
    );

    await gate.saveEntitlementToken(tokenV1);
    expect(await gate.isUnlocked(FeatureKey.serverSync, expectedDeviceId: 'dev-1'), isTrue);
    expect(await gate.isUnlocked(FeatureKey.personalFinance, expectedDeviceId: 'dev-1'), isFalse);

    // Rotate to kid-v2
    final tokenV2 = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-v2'),
      payload: payload,
      keyPair: keyPairV2,
    );
    await gate.saveEntitlementToken(tokenV2);
    expect(await gate.isUnlocked(FeatureKey.reportsAdvanced, expectedDeviceId: 'dev-1'), isTrue);
  });

  test('enters read-only mode when 24h offline grace expires', () async {
    final keyPair = await ed25519.newKeyPair();
    final pub = base64Encode((await keyPair.extractPublicKey()).bytes);

    final issued = DateTime.utc(2026, 12, 1, 10, 0);
    var currentTime = issued.add(const Duration(hours: 25));

    final token = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-v1'),
      payload: EntitlementTokenPayload(
        sub: 'user-1',
        shopId: 'shop-1',
        deviceId: 'dev-1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.serverSync},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: issued,
        offlineGraceUntil: issued.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );

    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'kid-v1': pub},
      nowProvider: () => currentTime,
    );

    await gate.saveEntitlementToken(token);
    final eval = await gate.evaluate(expectedDeviceId: 'dev-1');
    expect(eval.isGraceExpired, isTrue);
    expect(eval.isReadOnly, isTrue);
    await expectLater(
      () => gate.requireWritable(expectedDeviceId: 'dev-1'),
      throwsA(isA<OfflineGraceExpiredException>()),
    );
  });

  test('fails closed on clock rollback beyond 5-minute tolerance', () async {
    final keyPair = await ed25519.newKeyPair();
    final pub = base64Encode((await keyPair.extractPublicKey()).bytes);

    final issued = DateTime.utc(2026, 12, 1, 10, 0);
    var currentTime = issued.add(const Duration(hours: 5));

    final token = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-v1'),
      payload: EntitlementTokenPayload(
        sub: 'user-1',
        shopId: 'shop-1',
        deviceId: 'dev-1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.serverSync},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: issued,
        offlineGraceUntil: issued.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );

    final clockGuard = ClockGuard(storage, nowProvider: () => currentTime);
    final gate = FeatureGateService(
      storage: storage,
      clockGuard: clockGuard,
      publicKeysByKid: {'kid-v1': pub},
      nowProvider: () => currentTime,
    );

    await gate.saveEntitlementToken(token);

    // Roll clock back 10 minutes (> 5 min tolerance)
    currentTime = currentTime.subtract(const Duration(minutes: 10));
    final eval = await gate.evaluate(expectedDeviceId: 'dev-1');
    expect(eval.isClockRollbackDetected, isTrue);
    expect(eval.isReadOnly, isTrue);
  });

  test('denies Pro features when status != active, subExpiresAt passed, or shopId mismatches', () async {
    final keyPair = await ed25519.newKeyPair();
    final pub = base64Encode((await keyPair.extractPublicKey()).bytes);
    final now = DateTime.utc(2026, 12, 1, 10, 0);

    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: {'kid-v1': pub},
      nowProvider: () => now,
    );

    // 1. Expired subscription even within 24h offline grace
    final expiredSubToken = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-v1'),
      payload: EntitlementTokenPayload(
        sub: 'u1',
        shopId: 'shop-1',
        deviceId: 'dev-1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.reportsAdvanced, FeatureKey.serverSync},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: now,
        offlineGraceUntil: now.add(const Duration(hours: 24)),
        subExpiresAt: now.subtract(const Duration(minutes: 1)),
      ),
      keyPair: keyPair,
    );
    await gate.saveEntitlementToken(expiredSubToken);
    expect(
      await gate.isUnlocked(FeatureKey.reportsAdvanced, expectedDeviceId: 'dev-1'),
      isFalse,
    );
    await expectLater(
      () => gate.requirePlanFeatureForRead(
        FeatureKey.reportsAdvanced,
        expectedDeviceId: 'dev-1',
      ),
      throwsA(isA<FeatureGatedException>()),
    );

    // 2. Mismatched shopId fails closed
    final validToken = await verifier.signForTesting(
      header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'kid-v1'),
      payload: EntitlementTokenPayload(
        sub: 'u1',
        shopId: 'shop-1',
        deviceId: 'dev-1',
        tier: SubscriptionTier.pro,
        status: 'active',
        features: {FeatureKey.reportsAdvanced},
        maxParts: -1,
        maxActiveDevices: 1,
        verifiedAt: now,
        offlineGraceUntil: now.add(const Duration(hours: 24)),
      ),
      keyPair: keyPair,
    );
    await gate.saveEntitlementToken(validToken);
    final mismatchEval = await gate.evaluate(
      expectedDeviceId: 'dev-1',
      expectedShopId: 'shop-OTHER',
    );
    expect(mismatchEval.isShopMismatch, isTrue);
    expect(mismatchEval.isReadOnly, isTrue);
  });
}
