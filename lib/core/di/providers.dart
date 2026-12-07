import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/app_database.dart';
import '../database/drift_transaction_runner.dart';
import '../database/transaction_runner.dart';
import '../feature_gate/feature_gate_service.dart';
import '../network/api_client.dart';
import '../network/connectivity_service.dart';
import '../network/remote_delete_gateway.dart';
import '../network/secure_storage_service.dart';

class ActiveShopIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setShopId(String? shopId) {
    state = shopId;
  }
}

final activeShopIdProvider =
    NotifierProvider<ActiveShopIdNotifier, String?>(ActiveShopIdNotifier.new);

final secureStorageProvider = Provider<SecureStorageService>((ref) {
  return FlutterSecureStorageService();
});

final connectivityServiceProvider = Provider<ConnectivityService>((ref) {
  return ConnectivityPlusService();
});

final featureGateServiceProvider = Provider<FeatureGateService>((ref) {
  return FeatureGateService(
    storage: ref.watch(secureStorageProvider),
  );
});

final apiClientProvider = Provider<ApiClient>((ref) {
  final storage = ref.watch(secureStorageProvider);
  final gate = ref.watch(featureGateServiceProvider);

  Future<void> markReplaced() async {
    await storage.delete('auth_session_v1');
    await storage.delete('auth_access_token');
    await storage.delete('auth_refresh_token');
    await storage.write('auth_device_replaced', 'true');
    gate.markDeviceReplaced(true);
  }

  final refreshHelperClient = ApiClient(
    getAccessToken: () async => null,
    getDeviceId: () => storage.read('auth_device_id'),
    onDeviceSessionReplaced: markReplaced,
  );

  return ApiClient(
    getAccessToken: () => storage.read('auth_access_token'),
    getDeviceId: () => storage.read('auth_device_id'),
    onDeviceSessionReplaced: markReplaced,
    onRefreshToken: () async {
      final refreshToken = await storage.read('auth_refresh_token');
      final deviceId = await storage.read('auth_device_id');
      if (refreshToken == null ||
          refreshToken.isEmpty ||
          deviceId == null ||
          deviceId.isEmpty) {
        return null;
      }
      final res = await refreshHelperClient.post(
        '/auth/refresh',
        authenticated: false,
        body: {
          'refresh_token': refreshToken,
          'device_id': deviceId,
        },
      );
      final newAccess = res['access_token'] as String?;
      final newRefresh = res['refresh_token'] as String?;
      final newEntitlement = res['entitlement_token'] as String?;
      if (newAccess != null && newAccess.isNotEmpty) {
        await storage.write('auth_access_token', newAccess);
      }
      if (newRefresh != null && newRefresh.isNotEmpty) {
        await storage.write('auth_refresh_token', newRefresh);
      }
      if (newEntitlement != null && newEntitlement.isNotEmpty) {
        await gate.saveEntitlementToken(newEntitlement);
      }
      final rawUser = await storage.read('auth_user_json');
      if (rawUser != null && rawUser.isNotEmpty) {
        try {
          await storage.write(
            'auth_session_v1',
            jsonEncode({
              'user': jsonDecode(rawUser),
              if (newAccess != null && newAccess.isNotEmpty)
                'access_token': newAccess,
              if (newRefresh != null && newRefresh.isNotEmpty)
                'refresh_token': newRefresh,
            }),
          );
        } catch (_) {}
      }
      await storage.delete('auth_device_replaced');
      gate.markDeviceReplaced(false);
      return newAccess;
    },
  );
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final shopId = ref.watch(activeShopIdProvider);
  final db = (shopId != null && shopId.isNotEmpty)
      ? AppDatabase.forShop(shopId)
      : AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final transactionRunnerProvider = Provider<TransactionRunner>((ref) {
  return DriftTransactionRunner(ref.watch(appDatabaseProvider));
});

final remoteDeleteGatewayProvider = Provider<RemoteDeleteGateway>((ref) {
  return ApiRemoteDeleteGateway(
    apiClient: ref.watch(apiClientProvider),
    connectivityService: ref.watch(connectivityServiceProvider),
  );
});
