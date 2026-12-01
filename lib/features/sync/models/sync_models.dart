import 'dart:convert';

class SyncMutation {
  final String id;
  final String entityType;
  final String entityId;
  final String operation; // 'upsert' | 'BILL_CREATED' | 'BILL_UPDATED'
  final Map<String, dynamic> payload;
  final String createdAt;
  final int retryCount;
  final String? lastError;

  const SyncMutation({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payload,
    required this.createdAt,
    this.retryCount = 0,
    this.lastError,
  });

  Map<String, dynamic> toPushJson() {
    return {
      'mutation_id': id,
      'entity_type': entityType,
      'entity_id': entityId,
      'operation': operation,
      'payload': payload,
      'client_created_at': createdAt,
    };
  }

  String get payloadJson => jsonEncode(payload);
}

sealed class SyncUiState {
  final int pendingCount;
  const SyncUiState({required this.pendingCount});
}

final class SyncIdle extends SyncUiState {
  final String? lastSyncAt;
  final SyncResult? lastResult;

  const SyncIdle({
    required super.pendingCount,
    this.lastSyncAt,
    this.lastResult,
  });
}

final class Syncing extends SyncUiState {
  const Syncing({required super.pendingCount});
}

final class SyncOffline extends SyncUiState {
  const SyncOffline({required super.pendingCount});
}

final class SyncError extends SyncUiState {
  final String message;
  const SyncError({required super.pendingCount, required this.message});
}

final class SyncDeviceReplaced extends SyncUiState {
  const SyncDeviceReplaced({required super.pendingCount});
}

final class SyncEpochResetting extends SyncUiState {
  const SyncEpochResetting({required super.pendingCount});
}

class SyncResult {
  final int pushedCount;
  final int pulledCount;
  final int latestSeq;
  final int syncEpoch;

  const SyncResult({
    required this.pushedCount,
    required this.pulledCount,
    required this.latestSeq,
    required this.syncEpoch,
  });
}
