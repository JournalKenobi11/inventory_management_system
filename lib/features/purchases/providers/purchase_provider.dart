import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../parts/parts.dart';
import '../../sync/sync.dart';
import '../models/bulk_purchase_models.dart';
import '../models/purchase.dart';
import '../repositories/api/api_purchase_invoice_scan_repository.dart';
import '../repositories/interfaces/purchase_invoice_scan_repository.dart';
import '../repositories/interfaces/purchase_repository.dart';
import '../repositories/sqlite/sqlite_purchase_repository.dart';
import '../services/purchase_service.dart';

final purchaseRepositoryProvider = Provider<PurchaseRepository>((ref) {
  final database = ref.watch(appDatabaseProvider);

  return SqlitePurchaseRepository(database);
});

final purchaseInvoiceScanRepositoryProvider =
    Provider<PurchaseInvoiceScanRepository>((ref) {
  return ApiPurchaseInvoiceScanRepository(
    apiClient: ref.watch(apiClientProvider),
    connectivityService: ref.watch(connectivityServiceProvider),
  );
});

final purchaseServiceProvider = Provider<PurchaseService>((ref) {
  final purchaseRepository = ref.watch(purchaseRepositoryProvider);
  final partService = ref.watch(partServiceProvider);
  final syncRepo = ref.watch(syncRepositoryProvider);
  final syncService = ref.watch(syncServiceProvider);

  return PurchaseService(
    purchaseRepository,
    partService,
    ref.watch(transactionRunnerProvider),
    ({
      required String entityType,
      required String entityId,
      required String operation,
      required Map<String, dynamic> payload,
    }) async {
      await syncRepo.enqueueMutation(
        entityType: entityType,
        entityId: entityId,
        operation: operation,
        payload: payload,
      );
      syncService.scheduleDebouncedSync();
    },
    ref.watch(featureGateServiceProvider),
    ref.watch(purchaseInvoiceScanRepositoryProvider),
  );
});

final purchasesProvider =
    AsyncNotifierProvider<PurchasesNotifier, List<Purchase>>(
  PurchasesNotifier.new,
);

class PurchasesNotifier extends AsyncNotifier<List<Purchase>> {
  @override
  Future<List<Purchase>> build() async {
    final service = ref.watch(purchaseServiceProvider);
    return service.getAllPurchases();
  }

  Future<void> recordPurchase({
    required String partId,
    required int quantity,
    required double price,
  }) async {
    state = const AsyncLoading();

    state = await AsyncValue.guard(() async {
      final service = ref.read(purchaseServiceProvider);

      await service.recordPurchase(
        partId: partId,
        quantity: quantity,
        price: price,
      );

      ref.invalidate(partsProvider);

      return service.getAllPurchases();
    });
  }

  Future<BulkPurchaseResult> recordBulkPurchases(
    List<BulkPurchaseLineInput> lines, {
    String? supplierName,
  }) async {
    final service = ref.read(purchaseServiceProvider);
    final result = await service.recordBulkPurchases(
      lines,
      supplierName: supplierName,
    );
    ref.invalidate(partsProvider);
    state = AsyncData(await service.getAllPurchases());
    return result;
  }

  Future<List<Purchase>> getPurchasesByPartId(
    String partId,
  ) {
    final service = ref.read(purchaseServiceProvider);

    return service.getPurchasesByPartId(partId);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();

    state = await AsyncValue.guard(() async {
      final service = ref.read(purchaseServiceProvider);

      return service.getAllPurchases();
    });
  }
}