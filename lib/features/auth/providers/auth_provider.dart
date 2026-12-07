import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../settings/settings.dart';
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

class LastMigrationErrorNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setError(String? message) {
    state = message;
  }
}

final lastMigrationErrorProvider =
    NotifierProvider<LastMigrationErrorNotifier, String?>(
  LastMigrationErrorNotifier.new,
);

final authStateProvider =
    AsyncNotifierProvider<AuthNotifier, AppSessionState>(AuthNotifier.new);

class AuthNotifier extends AsyncNotifier<AppSessionState> {
  AuthService get _service => ref.read(authServiceProvider);
  FeatureGateService get _gate => ref.read(featureGateServiceProvider);

  AppSessionState _syncShopId(AppSessionState next) {
    final shopId = switch (next) {
      SessionActiveWritable(:final user) => user?.shopId,
      SessionReadOnlyGraceExpired(:final user) => user.shopId,
      _ => null,
    };
    ref.read(activeShopIdProvider.notifier).setShopId(shopId);
    return next;
  }

  @override
  Future<AppSessionState> build() async {
    final user = await _service.restoreSession();
    final replaced = await _service.isDeviceSessionReplaced();
    if (replaced) {
      return _syncShopId(const SessionUnauthenticated(isDeviceReplaced: true));
    }

    if (user == null) {
      return _syncShopId(const SessionUnauthenticated());
    }

    return _syncShopId(
      await _resolveAuthenticatedState(
        user,
        verifyWithServerIfOnline: true,
      ),
    );
  }

  Future<AppSessionState> _resolveAuthenticatedState(
    AppUser user, {
    bool skipPendingMigration = false,
    bool verifyWithServerIfOnline = false,
  }) async {
    if (user.shopId == null || user.shopId!.isEmpty) {
      return _syncShopId(SessionNeedsShopSetup(user: user));
    }

    if (verifyWithServerIfOnline) {
      final serverFailureState = await _verifySessionWithServerIfOnline(user);
      if (serverFailureState != null) {
        return _syncShopId(serverFailureState);
      }
    }

    final eval = await _gate.evaluate(
      expectedDeviceId: user.deviceId,
      expectedShopId: user.shopId,
    );
    if (eval.isDeviceReplaced) {
      return _syncShopId(
        await _lockOrReturnUnauthenticated(user, isDeviceReplaced: true),
      );
    }

    if (eval.isReadOnly) {
      return _syncShopId(
        SessionReadOnlyGraceExpired(
          user: user,
          clockTampered: eval.isClockRollbackDetected,
        ),
      );
    }

    if (!skipPendingMigration) {
      await _runPendingLegacyMigrationIfNeeded(
        user.shopId!,
        rethrowOnError: false,
      );
    }

    await _seedShopSettingsFromUser(user);

    return _syncShopId(
      SessionActiveWritable(
        user: user,
        entitlement: eval.payload,
      ),
    );
  }

  Future<void> _seedShopSettingsFromUser(
    AppUser user, {
    String? businessNameOverride,
    String? ownerNameOverride,
    String? phoneOverride,
    String? addressOverride,
    String? servicesOverride,
    String? upiIdOverride,
    bool forceOverwrite = false,
  }) async {
    if (user.shopId == null || user.shopId!.isEmpty) return;
    final hasAccountProfile =
        forceOverwrite ||
        (businessNameOverride != null && businessNameOverride.trim().isNotEmpty) ||
        (user.businessName != null && user.businessName!.trim().isNotEmpty);
    if (!hasAccountProfile) return;

    try {
      ref.read(activeShopIdProvider.notifier).setShopId(user.shopId);
      await ref.read(shopSettingsServiceProvider).seedFromAccount(
            businessName: businessNameOverride ?? user.businessName,
            ownerName: ownerNameOverride ?? user.displayName,
            phone: phoneOverride ?? user.phone,
            address: addressOverride ?? user.shopAddress,
            services: servicesOverride ?? user.shopServices,
            upiId: upiIdOverride ?? user.shopUpiId,
            forceOverwrite: forceOverwrite,
          );
      ref.invalidate(shopSettingsProvider);
    } catch (_) {
      // Safe no-op if settings DB is unavailable (e.g. unit tests without DB).
    }
  }

  Future<AppSessionState?> _verifySessionWithServerIfOnline(AppUser user) async {
    final connectivity = ref.read(connectivityServiceProvider);
    if (!await connectivity.isOnline()) {
      return null;
    }

    try {
      await _service.refreshSession(timeout: const Duration(seconds: 5));
      return null;
    } on DeviceSessionReplacedException {
      return _lockOrReturnUnauthenticated(user, isDeviceReplaced: true);
    } on AuthException {
      return _lockOrReturnUnauthenticated(user, isDeviceReplaced: false);
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 404) {
        return _lockOrReturnUnauthenticated(user, isDeviceReplaced: false);
      }
      return null;
    } on NetworkRequiredException {
      return null;
    }
  }

  Future<AppSessionState> _lockOrReturnUnauthenticated(
    AppUser? user, {
    required bool isDeviceReplaced,
  }) async {
    if (isDeviceReplaced) {
      await _service.handleDeviceSessionReplaced();
    } else {
      await _service.clearLocalCredentials();
    }
    return _syncShopId(
      SessionUnauthenticated(isDeviceReplaced: isDeviceReplaced),
    );
  }

  Future<void> _runPendingLegacyMigrationIfNeeded(
    String shopId, {
    required bool rethrowOnError,
  }) async {
    try {
      final migration = ref.read(legacyMigrationServiceProvider);
      await migration.migrateLegacyToShop(shopId: shopId);
      ref.read(lastMigrationErrorProvider.notifier).setError(null);
    } catch (e) {
      ref.read(lastMigrationErrorProvider.notifier).setError(e.toString());
      if (rethrowOnError) rethrow;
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

  Future<String> forgotPassword({required String emailOrPhone}) {
    return _service.forgotPassword(emailOrPhone: emailOrPhone);
  }

  Future<String> resetPassword({
    required String emailOrPhone,
    required String code,
    required String newPassword,
  }) {
    return _service.resetPassword(
      emailOrPhone: emailOrPhone,
      code: code,
      newPassword: newPassword,
    );
  }

  Future<void> signup({
    required String email,
    required String phone,
    required String password,
    required String displayName,
    String? businessName,
  }) async {
    final result = await _service.signup(
      email: email,
      phone: phone,
      password: password,
      displayName: displayName,
      businessName: businessName,
    );
    if (result.user != null) {
      final resolved = await _resolveAuthenticatedState(result.user!);
      await _seedShopSettingsFromUser(
        result.user!,
        businessNameOverride: businessName,
        ownerNameOverride: displayName,
        phoneOverride: phone,
      );
      state = AsyncData(resolved);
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
      await _runPendingLegacyMigrationIfNeeded(
        user.shopId!,
        rethrowOnError: false,
      );
    }

    final resolved =
        await _resolveAuthenticatedState(user, skipPendingMigration: true);
    await _seedShopSettingsFromUser(
      user,
      businessNameOverride: businessName,
      ownerNameOverride: ownerName,
      phoneOverride: phone,
      addressOverride: address,
      servicesOverride: services,
      upiIdOverride: upiId,
      forceOverwrite: true,
    );
    state = AsyncData(resolved);
  }

  Future<void> markDeviceReplaced() async {
    final currentUser = switch (state.asData?.value) {
      SessionActiveWritable(:final user) => user,
      SessionReadOnlyGraceExpired(:final user) => user,
      SessionNeedsShopSetup(:final user) => user,
      _ => null,
    };
    state = AsyncData(
      await _lockOrReturnUnauthenticated(currentUser, isDeviceReplaced: true),
    );
  }

  Future<void> refreshEntitlement() async {
    final currentUser = switch (state.asData?.value) {
      SessionActiveWritable(:final user) => user,
      SessionReadOnlyGraceExpired(:final user) => user,
      SessionNeedsShopSetup(:final user) => user,
      _ => null,
    };
    if (currentUser == null) return;

    try {
      await _service.refreshSession();
      state = AsyncData(await _resolveAuthenticatedState(currentUser));
    } on DeviceSessionReplacedException {
      state = AsyncData(
        await _lockOrReturnUnauthenticated(currentUser, isDeviceReplaced: true),
      );
    } on AuthException {
      state = AsyncData(
        await _lockOrReturnUnauthenticated(currentUser, isDeviceReplaced: false),
      );
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 404) {
        state = AsyncData(
          await _lockOrReturnUnauthenticated(
            currentUser,
            isDeviceReplaced: false,
          ),
        );
      } else {
        rethrow;
      }
    }
  }

  Future<void> logout() async {
    await _service.logout();
    state = AsyncData(_syncShopId(const SessionUnauthenticated()));
  }
}
