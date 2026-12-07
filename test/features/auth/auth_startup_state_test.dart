import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/core/feature_gate/entitlement_token.dart';
import 'package:inventory_management_system/core/feature_gate/feature_gate_service.dart';
import 'package:inventory_management_system/core/feature_gate/feature_key.dart';
import 'package:inventory_management_system/core/network/connectivity_service.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/auth/auth.dart';

class _FakeAuthRepository implements AuthRepository {
  final Future<AuthRefreshResult> Function()? onRefresh;

  _FakeAuthRepository({this.onRefresh});

  @override
  Future<AuthRefreshResult> refresh({
    required String refreshToken,
    required String deviceId,
    Duration? timeout,
  }) {
    if (onRefresh != null) {
      return onRefresh!();
    }
    throw UnimplementedError();
  }

  @override
  Future<AuthLoginResult> login({
    required String emailOrPhone,
    required String password,
    required String deviceId,
    required String deviceName,
    required String platform,
    bool forceTakeover = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> logout({required String refreshToken}) async {}

  @override
  Future<String> forgotPassword({required String emailOrPhone}) async =>
      'Reset code sent.';

  @override
  Future<String> resetPassword({
    required String emailOrPhone,
    required String code,
    required String newPassword,
  }) async =>
      'Password has been reset.';

  @override
  Future<AuthLoginResult> setupShop({
    required String businessName,
    required String ownerName,
    required String phone,
    required String address,
    required String services,
    required String upiId,
    required String deviceId,
  }) =>
      throw UnimplementedError();

  @override
  Future<AuthLoginResult> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
    String? businessName,
    required String deviceId,
    required String deviceName,
    required String platform,
  }) =>
      throw UnimplementedError();
}

Future<(SimpleKeyPair, Map<String, String>)> _generateKeySet() async {
  final ed = Ed25519();
  final keyPair = await ed.newKeyPair();
  final pub = await keyPair.extractPublicKey();
  return (keyPair, {'ent-test': base64Encode(pub.bytes)});
}

Future<String> _signToken({
  required SimpleKeyPair keyPair,
  required DateTime verifiedAt,
  required DateTime graceUntil,
  String shopId = 'shop-1',
  String deviceId = 'dev-1',
}) {
  return EntitlementTokenVerifier().signForTesting(
    header: const EntitlementHeader(alg: 'EdDSA', typ: 'JWT', kid: 'ent-test'),
    payload: EntitlementTokenPayload(
      sub: 'user-1',
      shopId: shopId,
      deviceId: deviceId,
      tier: SubscriptionTier.pro,
      status: 'active',
      features: FeatureKey.values.toSet(),
      maxParts: 100000,
      maxActiveDevices: 1,
      verifiedAt: verifiedAt,
      offlineGraceUntil: graceUntil,
    ),
    keyPair: keyPair,
  );
}

void main() {
  test('startup returns SessionUnauthenticated when refresh_token is missing', () async {
    final storage = InMemorySecureStorageService();
    await storage.write('auth_device_id', 'dev-1');
    await storage.write(
      'auth_user_json',
      jsonEncode({
        'id': 'user-1',
        'email': 'a@b.com',
        'phone': '9876543210',
        'display_name': 'Owner',
        'shop_id': 'shop-1',
      }),
    );

    final (_, keys) = await _generateKeySet();
    final gate = FeatureGateService(storage: storage, publicKeysByKid: keys);
    final container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(storage),
        featureGateServiceProvider.overrideWithValue(gate),
        connectivityServiceProvider.overrideWithValue(
          StaticConnectivityService(online: true),
        ),
        authRepositoryProvider.overrideWithValue(_FakeAuthRepository()),
      ],
    );
    addTearDown(container.dispose);

    final state = await container.read(authStateProvider.future);
    expect(state, isA<SessionUnauthenticated>());
  });

  test('online startup refreshes expired entitlement and grants SessionActiveWritable', () async {
    final storage = InMemorySecureStorageService();
    await storage.write('auth_device_id', 'dev-1');
    await storage.write('auth_refresh_token', 'rt-1');
    await storage.write(
      'auth_user_json',
      jsonEncode({
        'id': 'user-1',
        'email': 'a@b.com',
        'phone': '9876543210',
        'display_name': 'Owner',
        'shop_id': 'shop-1',
      }),
    );

    final (keyPair, keys) = await _generateKeySet();
    final now = DateTime.now().toUtc();
    final expiredToken = await _signToken(
      keyPair: keyPair,
      verifiedAt: now.subtract(const Duration(hours: 30)),
      graceUntil: now.subtract(const Duration(hours: 6)),
    );
    final freshToken = await _signToken(
      keyPair: keyPair,
      verifiedAt: now,
      graceUntil: now.add(const Duration(hours: 24)),
    );
    await storage.write(FeatureGateService.entitlementTokenStorageKey, expiredToken);

    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: keys,
      nowProvider: () => now,
    );
    final container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(storage),
        featureGateServiceProvider.overrideWithValue(gate),
        connectivityServiceProvider.overrideWithValue(
          StaticConnectivityService(online: true),
        ),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(
            onRefresh: () async => AuthRefreshResult(
              accessToken: 'at-2',
              refreshToken: 'rt-2',
              entitlementToken: freshToken,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final state = await container.read(authStateProvider.future);
    expect(state, isA<SessionActiveWritable>());
    expect(await storage.read('auth_refresh_token'), 'rt-2');
  });

  test('online startup clears stale credentials and returns SessionUnauthenticated on 401', () async {
    final storage = InMemorySecureStorageService();
    await storage.write('auth_device_id', 'dev-1');
    await storage.write('auth_access_token', 'at-1');
    await storage.write('auth_refresh_token', 'rt-invalid');
    await storage.write(
      'auth_user_json',
      jsonEncode({
        'id': 'user-1',
        'email': 'a@b.com',
        'phone': '9876543210',
        'display_name': 'Owner',
        'shop_id': 'shop-1',
      }),
    );

    final (_, keys) = await _generateKeySet();
    final gate = FeatureGateService(storage: storage, publicKeysByKid: keys);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        secureStorageProvider.overrideWithValue(storage),
        featureGateServiceProvider.overrideWithValue(gate),
        connectivityServiceProvider.overrideWithValue(
          StaticConnectivityService(online: true),
        ),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(
            onRefresh: () async =>
                throw ApiException('Invalid token', statusCode: 401),
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final state = await container.read(authStateProvider.future);
    expect(state, isA<SessionUnauthenticated>());
    expect(await storage.read('auth_user_json'), isNull);
    expect(await storage.read('auth_refresh_token'), isNull);
  });

  test('online startup handles DEVICE_SESSION_REPLACED cleanly', () async {
    final storage = InMemorySecureStorageService();
    await storage.write('auth_device_id', 'dev-1');
    await storage.write('auth_refresh_token', 'rt-1');
    await storage.write(
      'auth_user_json',
      jsonEncode({
        'id': 'user-1',
        'email': 'a@b.com',
        'phone': '9876543210',
        'display_name': 'Owner',
        'shop_id': 'shop-1',
      }),
    );

    final (_, keys) = await _generateKeySet();
    final gate = FeatureGateService(storage: storage, publicKeysByKid: keys);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        secureStorageProvider.overrideWithValue(storage),
        featureGateServiceProvider.overrideWithValue(gate),
        connectivityServiceProvider.overrideWithValue(
          StaticConnectivityService(online: true),
        ),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(
            onRefresh: () async => throw DeviceSessionReplacedException(),
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final state = await container.read(authStateProvider.future);
    expect(state, isA<SessionUnauthenticated>());
    expect((state as SessionUnauthenticated).isDeviceReplaced, isTrue);
  });

  test('online startup redirects replaced device cleanly to Login without trapping in recovery lock', () async {
    final storage = InMemorySecureStorageService();
    await storage.write('auth_device_id', 'dev-1');
    await storage.write('auth_refresh_token', 'rt-1');
    await storage.write(
      'auth_user_json',
      jsonEncode({
        'id': 'user-1',
        'email': 'a@b.com',
        'phone': '9876543210',
        'display_name': 'Owner',
        'shop_id': 'shop-1',
      }),
    );

    final (_, keys) = await _generateKeySet();
    final gate = FeatureGateService(storage: storage, publicKeysByKid: keys);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.syncOutbox).insert(
          SyncOutboxCompanion.insert(
            id: 'mut-1',
            entityType: 'customer',
            entityId: 'c-1',
            operation: 'upsert',
            payloadJson: '{}',
            createdAt: '2026-12-01T00:00:00Z',
          ),
        );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        secureStorageProvider.overrideWithValue(storage),
        featureGateServiceProvider.overrideWithValue(gate),
        connectivityServiceProvider.overrideWithValue(
          StaticConnectivityService(online: true),
        ),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(
            onRefresh: () async => throw DeviceSessionReplacedException(),
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final state = await container.read(authStateProvider.future);
    expect(state, isA<SessionUnauthenticated>());
    expect((state as SessionUnauthenticated).isDeviceReplaced, isTrue);
    expect((await db.select(db.syncOutbox).get()).length, 1);
  });

  test('offline startup falls back to local 24h grace and enters ReadOnly after expiry', () async {
    final storage = InMemorySecureStorageService();
    await storage.write('auth_device_id', 'dev-1');
    await storage.write('auth_refresh_token', 'rt-1');
    await storage.write(
      'auth_user_json',
      jsonEncode({
        'id': 'user-1',
        'email': 'a@b.com',
        'phone': '9876543210',
        'display_name': 'Owner',
        'shop_id': 'shop-1',
      }),
    );

    final (keyPair, keys) = await _generateKeySet();
    final now = DateTime.now().toUtc();
    final expiredToken = await _signToken(
      keyPair: keyPair,
      verifiedAt: now.subtract(const Duration(hours: 30)),
      graceUntil: now.subtract(const Duration(hours: 2)),
    );
    await storage.write(FeatureGateService.entitlementTokenStorageKey, expiredToken);

    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: keys,
      nowProvider: () => now,
    );
    final container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(storage),
        featureGateServiceProvider.overrideWithValue(gate),
        connectivityServiceProvider.overrideWithValue(
          StaticConnectivityService(online: false),
        ),
        authRepositoryProvider.overrideWithValue(_FakeAuthRepository()),
      ],
    );
    addTearDown(container.dispose);

    final state = await container.read(authStateProvider.future);
    expect(state, isA<SessionReadOnlyGraceExpired>());
  });

  testWidgets('LoginScreen shows friendly replaced-device notice when redirected', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: LoginScreen(isDeviceReplaced: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('signed in on another phone'),
      findsOneWidget,
    );
  });

  test('device_id survives FlutterSecureStorage wipe via persistent .device_id backup', () async {
    final tempDir = await Directory.systemTemp.createTemp('device_id_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final storage = InMemorySecureStorageService();
    final (_, keys) = await _generateKeySet();
    final gate = FeatureGateService(storage: storage, publicKeysByKid: keys);
    final service = AuthService(
      repository: _FakeAuthRepository(),
      storage: storage,
      featureGate: gate,
      deviceIdDirectoryPath: tempDir.path,
    );

    final firstId = await service.getOrCreateDeviceId();
    expect(firstId, isNotEmpty);

    // Simulate Android Keystore resetOnError wiping FlutterSecureStorage
    await storage.deleteAll();
    final restoredId = await service.getOrCreateDeviceId();
    expect(restoredId, equals(firstId));
  });

  test('atomic auth_session_v1 restores session and falls back cleanly on refresh timeout', () async {
    final storage = InMemorySecureStorageService();
    await storage.write('auth_device_id', 'dev-atomic');
    await storage.write(
      'auth_session_v1',
      jsonEncode({
        'user': {
          'id': 'u-atomic',
          'email': 'a@b.com',
          'phone': '9876543210',
          'display_name': 'Owner',
          'shop_id': 'shop-atomic',
        },
        'access_token': 'at-atomic',
        'refresh_token': 'rt-atomic',
      }),
    );

    final (keyPair, keys) = await _generateKeySet();
    final now = DateTime.now().toUtc();
    final validToken = await _signToken(
      keyPair: keyPair,
      verifiedAt: now,
      graceUntil: now.add(const Duration(hours: 24)),
      shopId: 'shop-atomic',
      deviceId: 'dev-atomic',
    );
    await storage.write(FeatureGateService.entitlementTokenStorageKey, validToken);

    final gate = FeatureGateService(
      storage: storage,
      publicKeysByKid: keys,
      nowProvider: () => now,
    );
    final container = ProviderContainer(
      overrides: [
        secureStorageProvider.overrideWithValue(storage),
        featureGateServiceProvider.overrideWithValue(gate),
        connectivityServiceProvider.overrideWithValue(
          StaticConnectivityService(online: true),
        ),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(
            onRefresh: () async =>
                throw NetworkRequiredException('Timed out'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final state = await container.read(authStateProvider.future);
    expect(state, isA<SessionActiveWritable>());
    expect(
      await container.read(authServiceProvider).getRefreshToken(),
      'rt-atomic',
    );
  });
}
