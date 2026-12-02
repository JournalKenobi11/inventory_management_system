import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../models/app_session_state.dart';
import '../models/auth_models.dart';
import '../repositories/api/api_auth_repository.dart';
import '../repositories/interfaces/auth_repository.dart';
import '../services/auth_service.dart';
import '../services/legacy_migration_service.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return ApiAuthRepository(ref.watch(apiClientProvider));
});

final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService(
    repository: ref.watch(authRepositoryProvider),
    storage: ref.watch(secureStorageProvider),
    featureGate: ref.watch(featureGateServiceProvider),
  );
});

final legacyMigrationServiceProvider = Provider<LegacyMigrationService>((ref) {
  return LegacyMigrationService();
});

final authStateProvider =
    AsyncNotifierProvider<AuthNotifier, AppSessionState>(AuthNotifier.new);

class AuthNotifier extends AsyncNotifier<AppSessionState> {
  AuthService get _service => ref.read(authServiceProvider);
  FeatureGateService get _gate => ref.read(featureGateServiceProvider);

  @override
  Future<AppSessionState> build() async {
    final user = await _service.restoreSession();
    final replaced = await _service.isDeviceSessionReplaced();
    if (replaced) {
      final outboxCount = await _countOutboxIfPresent();
      if (outboxCount > 0) {
        return SessionStrandedOutboxLocked(
          user: user,
          unsyncedCount: outboxCount,
        );
      }
      ref.read(activeShopIdProvider.notifier).setShopId(null);
      return const SessionUnauthenticated(isDeviceReplaced: true);
    }

    if (user == null) {
      ref.read(activeShopIdProvider.notifier).setShopId(null);
      return const SessionUnauthenticated();
    }

    return _resolveAuthenticatedState(user);
  }

  Future<AppSessionState> _resolveAuthenticatedState(AppUser user) async {
    ref.read(activeShopIdProvider.notifier).setShopId(user.shopId);

    if (user.shopId == null || user.shopId!.isEmpty) {
      return SessionNeedsShopSetup(user: user);
    }

    final eval = await _gate.evaluate(
      expectedDeviceId: user.deviceId,
      expectedShopId: user.shopId,
    );
    if (eval.isDeviceReplaced) {
      final outboxCount = await _countOutboxIfPresent();
      if (outboxCount > 0) {
        return SessionStrandedOutboxLocked(
          user: user,
          unsyncedCount: outboxCount,
        );
      }
      return const SessionUnauthenticated(isDeviceReplaced: true);
    }

    if (eval.isReadOnly) {
      return SessionReadOnlyGraceExpired(
        user: user,
        clockTampered: eval.isClockRollbackDetected,
      );
    }

    return SessionActiveWritable(
      user: user,
      entitlement: eval.payload,
    );
  }

  Future<int> _countOutboxIfPresent() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final rows = await db.select(db.syncOutbox).get();
      return rows.length;
    } catch (_) {
      return 0;
    }
  }

  Future<AuthLoginResult> login({
    required String emailOrPhone,
    required String password,
    bool forceTakeover = false,
  }) async {
    final result = await _service.login(
      emailOrPhone: emailOrPhone,
      password: password,
      forceTakeover: forceTakeover,
    );
    if (!result.isConflict && result.user != null) {
      state = AsyncData(await _resolveAuthenticatedState(result.user!));
    }
    return result;
  }

  Future<void> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
  }) async {
    final result = await _service.signup(
      email: email,
      phone: phone,
      password: password,
      displayName: displayName,
    );
    if (result.user != null) {
      state = AsyncData(await _resolveAuthenticatedState(result.user!));
    }
  }

  Future<void> setupShop({
    required String businessName,
    required String ownerName,
    required String phone,
    required String address,
    required String services,
    required String upiId,
  }) async {
    final user = await _service.setupShop(
      businessName: businessName,
      ownerName: ownerName,
      phone: phone,
      address: address,
      services: services,
      upiId: upiId,
    );

    if (user.shopId != null && user.shopId!.isNotEmpty) {
      final migration = ref.read(legacyMigrationServiceProvider);
      final apiClient = ref.read(apiClientProvider);
      await migration.migrateLegacyToShop(
        shopId: user.shopId!,
        importPersonalFinance: (payload) async {
          await apiClient.post('/personal-finance/import', body: payload);
        },
      );
    }

    state = AsyncData(await _resolveAuthenticatedState(user));
  }

  Future<void> markDeviceReplaced() async {
    await _service.handleDeviceSessionReplaced();
    final outboxCount = await _countOutboxIfPresent();
    final currentUser = switch (state.asData?.value) {
      SessionActiveWritable(:final user) => user,
      SessionReadOnlyGraceExpired(:final user) => user,
      SessionNeedsShopSetup(:final user) => user,
      SessionStrandedOutboxLocked(:final user) => user,
      _ => null,
    };

    if (outboxCount > 0) {
      state = AsyncData(
        SessionStrandedOutboxLocked(
          user: currentUser,
          unsyncedCount: outboxCount,
        ),
      );
    } else {
      ref.read(activeShopIdProvider.notifier).setShopId(null);
      state = const AsyncData(SessionUnauthenticated(isDeviceReplaced: true));
    }
  }

  Future<void> refreshEntitlement() async {
    await _service.refreshSession();
    final currentUser = switch (state.asData?.value) {
      SessionActiveWritable(:final user) => user,
      SessionReadOnlyGraceExpired(:final user) => user,
      SessionNeedsShopSetup(:final user) => user,
      _ => null,
    };
    if (currentUser != null) {
      state = AsyncData(await _resolveAuthenticatedState(currentUser));
    }
  }

  Future<void> logout() async {
    await _service.logout();
    ref.read(activeShopIdProvider.notifier).setShopId(null);
    state = const AsyncData(SessionUnauthenticated());
  }
}
