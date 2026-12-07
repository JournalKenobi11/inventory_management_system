import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../models/export_models.dart';
import '../repositories/interfaces/backup_repository.dart';
import '../repositories/sqlite/sqlite_backup_repository.dart';
import '../services/backup_service.dart';
import '../services/pdf_service.dart';
import '../services/share_service.dart';

final backupRepositoryProvider = Provider<BackupRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final shopId = ref.watch(activeShopIdProvider);
  return SqliteBackupRepository(db, shopId: shopId);
});

final pdfServiceProvider = Provider<PdfService>((ref) {
  return PdfService();
});

final backupServiceProvider = Provider<BackupService>((ref) {
  final repo = ref.watch(backupRepositoryProvider);
  return BackupService(repo);
});

final shareServiceProvider = Provider<ShareService>((ref) {
  return ShareService();
});

final savedBackupsProvider = FutureProvider<List<LocalBackupFile>>((ref) async {
  return ref.watch(backupServiceProvider).listSavedBackups();
});

final backupControllerProvider =
    AsyncNotifierProvider<BackupController, BackupSummary?>(
      BackupController.new,
    );

class BackupController extends AsyncNotifier<BackupSummary?> {
  @override
  Future<BackupSummary?> build() async {
    return null;
  }

  Future<BackupSummary> createBackup() async {
    state = const AsyncLoading();
    try {
      final summary = await ref.read(backupServiceProvider).createBackup();
      ref.invalidate(savedBackupsProvider);
      state = AsyncData(summary);
      return summary;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }

  Future<void> deleteSavedBackup(File file) async {
    await ref.read(backupServiceProvider).deleteSavedBackup(file);
    ref.invalidate(savedBackupsProvider);
  }

  Future<RestoreResult> restoreFromFile(File file) async {
    state = const AsyncLoading();
    try {
      final result = await ref
          .read(backupServiceProvider)
          .restoreFromFile(file);
      state = const AsyncData(null);
      return result;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }

  Future<RestoreResult> restoreFromJsonString(String jsonContent) async {
    state = const AsyncLoading();
    try {
      final result = await ref
          .read(backupServiceProvider)
          .restoreFromJson(jsonContent);
      state = const AsyncData(null);
      return result;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }

  Future<RestoreResult> restoreFromTables(
    Map<String, List<Map<String, dynamic>>> tablesData,
  ) async {
    state = const AsyncLoading();
    try {
      final result = await ref
          .read(backupServiceProvider)
          .restoreFromTables(tablesData);
      state = const AsyncData(null);
      return result;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }

  Future<int> seedExtremeFakeData() async {
    state = const AsyncLoading();
    try {
      final count =
          await ref.read(backupServiceProvider).seedExtremeFakeData();
      state = const AsyncData(null);
      return count;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }

  Future<int> deleteFakeData() async {
    state = const AsyncLoading();
    try {
      final count = await ref.read(backupServiceProvider).deleteFakeData();
      state = const AsyncData(null);
      return count;
    } catch (e, st) {
      state = AsyncError(e, st);
      rethrow;
    }
  }
}
