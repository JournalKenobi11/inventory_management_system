import '../../models/sync_models.dart';

abstract class SyncRepository {
  Future<void> enqueueMutation({
    required String entityType,
    required String entityId,
    required String operation,
    required Map<String, dynamic> payload,
  });

  Future<List<SyncMutation>> getPendingMutations({int limit = 100});

  Future<int> getPendingCount();

  Future<void> deleteMutations(List<String> mutationIds);

  Future<void> markMutationError(String mutationId, String error);

  Future<int> getLastPulledSeq();

  Future<void> setLastPulledSeq(int seq);

  Future<int> getSyncEpoch();

  Future<void> setSyncEpoch(int epoch);

  Future<String?> getLastSyncAt();

  Future<void> setLastSyncAt(String isoTimestamp);

  /// Applies server-pulled rows inside a single local DB transaction
  /// WITHOUT writing back into `sync_outbox`.
  Future<int> applyRemoteChanges(Map<String, List<Map<String, dynamic>>> changes);

  /// Clears synced local business tables when server `sync_epoch` increases.
  Future<void> clearLocalDataForEpochReset();

  /// Exports pending `sync_outbox` mutations as JSON for stranded-device recovery.
  Future<String> exportUnsyncedOutboxJson();
}
