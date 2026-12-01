import 'dart:async';

import '../../../core/errors/app_exceptions.dart';
import '../../../core/feature_gate/feature_gate_service.dart';
import '../../../core/feature_gate/feature_key.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/connectivity_service.dart';
import '../../../core/utils/date_utils.dart';
import '../models/sync_models.dart';
import '../repositories/interfaces/sync_repository.dart';

class SyncService {
  final SyncRepository syncRepository;
  final ApiClient apiClient;
  final ConnectivityService connectivityService;
  final FeatureGateService featureGate;
  final Future<void> Function()? onDeviceReplaced;

  Timer? _debounceTimer;
  Timer? _periodicTimer;
  StreamSubscription<bool>? _connectivitySub;
  bool _isSyncing = false;

  SyncService({
    required this.syncRepository,
    required this.apiClient,
    required this.connectivityService,
    required this.featureGate,
    this.onDeviceReplaced,
  });

  void startAutoSync({
    Duration periodicInterval = const Duration(minutes: 15),
  }) {
    _connectivitySub?.cancel();
    _connectivitySub =
        connectivityService.onConnectivityChanged.listen((online) {
      if (online) {
        unawaited(_trySilentSync());
      }
    });

    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(periodicInterval, (_) {
      unawaited(_trySilentSync());
    });
  }

  void scheduleDebouncedSync({Duration delay = const Duration(seconds: 3)}) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, () {
      unawaited(_trySilentSync());
    });
  }

  Future<void> _trySilentSync() async {
    try {
      if (await connectivityService.isOnline()) {
        await syncNow();
      }
    } catch (_) {
      // Background/debounced sync failures stay queued in sync_outbox
    }
  }

  Future<SyncResult> syncNow() async {
    if (_isSyncing) {
      final seq = await syncRepository.getLastPulledSeq();
      final epoch = await syncRepository.getSyncEpoch();
      return SyncResult(
        pushedCount: 0,
        pulledCount: 0,
        latestSeq: seq,
        syncEpoch: epoch,
      );
    }

    if (!await connectivityService.isOnline()) {
      throw NetworkRequiredException('No internet connection for sync.');
    }

    await featureGate.requireFeature(FeatureKey.serverSync);

    _isSyncing = true;
    try {
      int pushed = 0;
      try {
        pushed = await pushPendingOutbox();
      } on ApiException catch (e) {
        if (e.statusCode == 409 && e.code == 'EPOCH_MISMATCH') {
          await syncRepository.clearLocalDataForEpochReset();
          final serverEpoch =
              (e.details?['sync_epoch'] as num?)?.toInt();
          if (serverEpoch != null) {
            await syncRepository.setSyncEpoch(serverEpoch);
          }
        } else {
          rethrow;
        }
      }

      final pulled = await pullDelta();
      await syncRepository.setLastSyncAt(AppDateUtils.nowIso());

      final seq = await syncRepository.getLastPulledSeq();
      final epoch = await syncRepository.getSyncEpoch();
      return SyncResult(
        pushedCount: pushed,
        pulledCount: pulled,
        latestSeq: seq,
        syncEpoch: epoch,
      );
    } on DeviceSessionReplacedException {
      if (onDeviceReplaced != null) {
        await onDeviceReplaced!();
      }
      rethrow;
    } finally {
      _isSyncing = false;
    }
  }

  Future<int> pushPendingOutbox({int batchSize = 100}) async {
    int totalPushed = 0;
    final syncEpoch = await syncRepository.getSyncEpoch();

    while (true) {
      final pending = await syncRepository.getPendingMutations(limit: batchSize);
      if (pending.isEmpty) break;

      final res = await apiClient.post(
        '/sync/push',
        body: {
          'sync_epoch': syncEpoch,
          'mutations': pending.map((m) => m.toPushJson()).toList(),
        },
      );

      final acked = (res['acked_mutation_ids'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList();
      if (acked.isNotEmpty) {
        await syncRepository.deleteMutations(acked);
        totalPushed += acked.length;
      }

      final entitlement = res['entitlement_token'] as String?;
      if (entitlement != null && entitlement.isNotEmpty) {
        await featureGate.saveEntitlementToken(entitlement);
      }

      if (acked.length < pending.length) {
        break;
      }
    }

    return totalPushed;
  }

  Future<int> pullDelta({int limit = 500}) async {
    int totalPulled = 0;
    bool hasMore = true;

    while (hasMore) {
      final afterSeq = await syncRepository.getLastPulledSeq();
      final res = await apiClient.get(
        '/sync/pull',
        queryParameters: {
          'after_seq': afterSeq.toString(),
          'limit': limit.toString(),
        },
      );

      final serverEpoch = (res['sync_epoch'] as num?)?.toInt();
      final localEpoch = await syncRepository.getSyncEpoch();
      if (serverEpoch != null && serverEpoch != localEpoch) {
        await syncRepository.clearLocalDataForEpochReset();
        await syncRepository.setSyncEpoch(serverEpoch);
      }

      final rawChanges = res['changes'] as Map<String, dynamic>? ?? const {};
      final typedChanges = <String, List<Map<String, dynamic>>>{};
      for (final entry in rawChanges.entries) {
        if (entry.value is List) {
          typedChanges[entry.key] = (entry.value as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
        }
      }

      if (typedChanges.isNotEmpty) {
        totalPulled += await syncRepository.applyRemoteChanges(typedChanges);
      }

      final nextSeq = (res['next_seq'] as num?)?.toInt() ?? afterSeq;
      await syncRepository.setLastPulledSeq(nextSeq);

      final entitlement = res['entitlement_token'] as String?;
      if (entitlement != null && entitlement.isNotEmpty) {
        await featureGate.saveEntitlementToken(entitlement);
      }

      hasMore = res['has_more'] as bool? ?? false;
      if (nextSeq == afterSeq && hasMore) {
        break;
      }
    }

    return totalPulled;
  }

  void dispose() {
    _debounceTimer?.cancel();
    _periodicTimer?.cancel();
    _connectivitySub?.cancel();
  }
}
