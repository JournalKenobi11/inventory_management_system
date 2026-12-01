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

  return ApiClient(
    getAccessToken: () => storage.read('auth_access_token'),
    getDeviceId: () => storage.read('auth_device_id'),
    getDeviceSecret: () => storage.read('auth_device_secret'),
    onDeviceSessionReplaced: () async {
      await storage.delete('auth_access_token');
      await storage.delete('auth_refresh_token');
      await storage.write('auth_device_replaced', 'true');
      gate.markDeviceReplaced(true);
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
