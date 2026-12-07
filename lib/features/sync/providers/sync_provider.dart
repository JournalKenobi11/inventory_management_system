import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/errors/app_exceptions.dart';
import '../../auth/auth.dart';
import '../models/sync_models.dart';
import '../repositories/interfaces/sync_repository.dart';
import '../repositories/sqlite/sqlite_sync_repository.dart';
import '../services/sync_service.dart';

final syncRepositoryProvider = Provider<SyncRepository>((ref) {
  return SqliteSyncRepository(ref.watch(appDatabaseProvider));
});

final syncServiceProvider = Provider<SyncService>((ref) {
  final service = SyncService(
    syncRepository: ref.watch(syncRepositoryProvider),
    apiClient: ref.watch(apiClientProvider),
    connectivityService: ref.watch(connectivityServiceProvider),
    featureGate: ref.watch(featureGateServiceProvider),
    onDeviceReplaced: () async {
      await ref.read(authStateProvider.notifier).markDeviceReplaced();
    },
  );
  ref.onDispose(service.dispose);
  return service;
});

final pendingSyncCountProvider = FutureProvider<int>((ref) async {
  return ref.watch(syncRepositoryProvider).getPendingCount();
});

final syncControllerProvider =
    AsyncNotifierProvider<SyncController, SyncUiState>(SyncController.new);

class SyncController extends AsyncNotifier<SyncUiState> {
  @override
  Future<SyncUiState> build() async {
    final repo = ref.watch(syncRepositoryProvider);
    final pending = await repo.getPendingCount();
    final lastSyncAt = await repo.getLastSyncAt();
    return SyncIdle(pendingCount: pending, lastSyncAt: lastSyncAt);
  }

  Future<SyncResult> syncNow() async {
    final repo = ref.read(syncRepositoryProvider);
    final initialPending = await repo.getPendingCount();
    state = AsyncData(Syncing(pendingCount: initialPending));
    try {
      final result = await ref.read(syncServiceProvider).syncNow();
      final remaining = await repo.getPendingCount();
      final lastSyncAt = await repo.getLastSyncAt();
      ref.invalidate(pendingSyncCountProvider);
      state = AsyncData(
        SyncIdle(
          pendingCount: remaining,
          lastSyncAt: lastSyncAt,
          lastResult: result,
        ),
      );
      return result;
    } on NetworkRequiredException {
      final remaining = await repo.getPendingCount();
      state = AsyncData(SyncOffline(pendingCount: remaining));
      rethrow;
    } on DeviceSessionReplacedException {
      final remaining = await repo.getPendingCount();
      state = AsyncData(SyncDeviceReplaced(pendingCount: remaining));
      rethrow;
    } catch (e) {
      final remaining = await repo.getPendingCount();
      state = AsyncData(SyncError(pendingCount: remaining, message: e.toString()));
      rethrow;
    }
  }

  Future<SyncResult> restoreFromCloud() async {
    final repo = ref.read(syncRepositoryProvider);
    final initialPending = await repo.getPendingCount();
    state = AsyncData(Syncing(pendingCount: initialPending));
    try {
      final result = await ref.read(syncServiceProvider).restoreFromCloud();
      final remaining = await repo.getPendingCount();
      final lastSyncAt = await repo.getLastSyncAt();
      ref.invalidate(pendingSyncCountProvider);
      state = AsyncData(
        SyncIdle(
          pendingCount: remaining,
          lastSyncAt: lastSyncAt,
          lastResult: result,
        ),
      );
      return result;
    } on NetworkRequiredException {
      final remaining = await repo.getPendingCount();
      state = AsyncData(SyncOffline(pendingCount: remaining));
      rethrow;
    } on DeviceSessionReplacedException {
      final remaining = await repo.getPendingCount();
      state = AsyncData(SyncDeviceReplaced(pendingCount: remaining));
      rethrow;
    } catch (e) {
      final remaining = await repo.getPendingCount();
      state = AsyncData(SyncError(pendingCount: remaining, message: e.toString()));
      rethrow;
    }
  }
}
