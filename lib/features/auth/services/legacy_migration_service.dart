import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show InsertMode;
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../database/app_database.dart';
import '../../export/repositories/sqlite/sqlite_backup_repository.dart';
import '../../settings/models/shop_settings.dart';

enum LegacyMigrationPhase {
  notStarted,
  copied,
  queued,
  completed,
}

class LegacyShopPreview {
  final bool hasLegacyDatabase;
  final int totalRecords;
  final ShopSettings? shopSettings;

  const LegacyShopPreview({
    required this.hasLegacyDatabase,
    required this.totalRecords,
    this.shopSettings,
  });

  static const none = LegacyShopPreview(
    hasLegacyDatabase: false,
    totalRecords: 0,
  );
}

class LegacyMigrationResult {
  final int queuedMutations;
  final int exportedPersonalFinanceRows;
  final bool migrated;

  const LegacyMigrationResult({
    required this.queuedMutations,
    required this.exportedPersonalFinanceRows,
    required this.migrated,
  });
}

class LocalRecoverySource {
  final String path;
  final String label;
  final int recordCount;
  final DateTime modifiedAt;

  const LocalRecoverySource({
    required this.path,
    required this.label,
    required this.recordCount,
    required this.modifiedAt,
  });
}

class LegacyMigrationService {
  static const String legacyDbFileName = 'inventory_management.sqlite';
  static const String migrationLedgerFileName = '.migration_state.json';

  static const Map<String, String> syncEntityTypesByBackupTable = {
    'customers': 'customer',
    'parts': 'part',
    'purchases': 'purchase',
    'serviceJobs': 'service_job',
    'serviceParts': 'service_part',
    'invoices': 'invoice',
    'stockMovements': 'stock_movement',
    'expenses': 'expense',
    'employees': 'employee',
    'salaryPayments': 'salary_payment',
    'attendances': 'attendance',
    'counters': 'counter',
    'personalFinanceAccounts': 'personal_finance_account',
    'personalFinanceTransactions': 'personal_finance_transaction',
  };

  Future<String> _resolveDir(String? customDirPath) async {
    if (customDirPath != null && customDirPath.isNotEmpty) {
      return customDirPath;
    }
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  Future<int> _countBusinessRecords(AppDatabase db) async {
    final customersCount = (await db.select(db.customers).get()).length;
    final partsCount = (await db.select(db.parts).get()).length;
    final invoicesCount = (await db.select(db.invoices).get()).length;
    final expensesCount = (await db.select(db.expenses).get()).length;
    final employeesCount = (await db.select(db.employees).get()).length;
    final pfTxCount =
        (await db.select(db.personalFinanceTransactions).get()).length;

    return customersCount +
        partsCount +
        invoicesCount +
        expensesCount +
        employeesCount +
        pfTxCount;
  }

  Future<LegacyShopPreview> detectLegacyDatabase({
    String? directoryPath,
  }) async {
    final dir = await _resolveDir(directoryPath);
    final legacyFile = File(p.join(dir, legacyDbFileName));
    if (!await legacyFile.exists()) {
      return LegacyShopPreview.none;
    }

    final db = AppDatabase.forTesting(NativeDatabase(legacyFile));
    try {
      final total = await _countBusinessRecords(db);

      if (total == 0) {
        return LegacyShopPreview.none;
      }

      final settingsRow = await db.select(db.shopSettingsTable).getSingleOrNull();
      final shopSettings = settingsRow == null
          ? null
          : ShopSettings(
              businessName: settingsRow.businessName,
              ownerName: settingsRow.ownerName ?? '',
              phone: settingsRow.phone,
              address: settingsRow.address,
              services: settingsRow.services,
              upiId: settingsRow.upiId ?? '',
            );

      return LegacyShopPreview(
        hasLegacyDatabase: true,
        totalRecords: total,
        shopSettings: shopSettings,
      );
    } finally {
      await db.close();
    }
  }

  Future<LegacyMigrationPhase> getMigrationPhase({
    required String shopId,
    String? directoryPath,
  }) async {
    final dir = await _resolveDir(directoryPath);
    final file = File(p.join(dir, migrationLedgerFileName));
    if (!await file.exists()) return LegacyMigrationPhase.notStarted;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        final shopEntry = decoded[shopId];
        if (shopEntry is Map<String, dynamic>) {
          final phaseName = shopEntry['phase'] as String?;
          return LegacyMigrationPhase.values.firstWhere(
            (e) => e.name == phaseName,
            orElse: () => LegacyMigrationPhase.notStarted,
          );
        }
      }
    } catch (_) {}
    return LegacyMigrationPhase.notStarted;
  }

  Future<void> _setMigrationPhase({
    required String dir,
    required String shopId,
    required LegacyMigrationPhase phase,
    String? sourcePath,
  }) async {
    final file = File(p.join(dir, migrationLedgerFileName));
    Map<String, dynamic> ledger = {};
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          ledger = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    ledger[shopId] = {
      'phase': phase.name,
      if (sourcePath != null) 'sourcePath': sourcePath,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };
    await file.writeAsString(jsonEncode(ledger), flush: true);
  }

  /// Copies `inventory_management.sqlite` to `shop_<shopId>.sqlite` (or recovers
  /// into an empty `shop_<shopId>.sqlite` from `.migrated.bak` / prior shop DB),
  /// preserves Personal Finance rows locally, queues all synced tables into
  /// `sync_outbox` in dependency order, and marks the legacy file `.migrated.bak`.
  Future<LegacyMigrationResult> migrateLegacyToShop({
    required String shopId,
    String? directoryPath,
  }) async {
    final dir = await _resolveDir(directoryPath);
    final currentPhase = await getMigrationPhase(
      shopId: shopId,
      directoryPath: dir,
    );
    final legacyFile = File(p.join(dir, legacyDbFileName));
    final targetFile = File(p.join(dir, 'shop_$shopId.sqlite'));

    if (currentPhase == LegacyMigrationPhase.completed &&
        await targetFile.exists() &&
        !await legacyFile.exists()) {
      return const LegacyMigrationResult(
        queuedMutations: 0,
        exportedPersonalFinanceRows: 0,
        migrated: false,
      );
    }

    if (await legacyFile.exists()) {
      bool shouldCopyLegacy = !await targetFile.exists();
      if (!shouldCopyLegacy) {
        final existingDb = AppDatabase.forTesting(NativeDatabase(targetFile));
        try {
          shouldCopyLegacy = await _countBusinessRecords(existingDb) == 0;
        } finally {
          await existingDb.close();
        }
      }
      if (shouldCopyLegacy) {
        await legacyFile.copy(targetFile.path);
      }
      await _setMigrationPhase(
        dir: dir,
        shopId: shopId,
        phase: LegacyMigrationPhase.copied,
        sourcePath: legacyFile.path,
      );

      final shopDb = AppDatabase.forTesting(NativeDatabase(targetFile));
      int queued = 0;
      int pfRows = 0;

      try {
        final backupRepo = SqliteBackupRepository(shopDb);
        final tables = await backupRepo.exportAllTables();
        final pfAccounts = tables['personalFinanceAccounts'] ?? const [];
        final pfTxs = tables['personalFinanceTransactions'] ?? const [];
        pfRows = pfAccounts.length + pfTxs.length;
        queued = await _queueTablesIntoOutbox(
          shopDb: shopDb,
          shopId: shopId,
          tables: tables,
        );
      } finally {
        await shopDb.close();
      }

      await _setMigrationPhase(
        dir: dir,
        shopId: shopId,
        phase: LegacyMigrationPhase.queued,
        sourcePath: legacyFile.path,
      );

      final backupPath = p.join(dir, '$legacyDbFileName.migrated.bak');
      if (await File(backupPath).exists()) {
        await File(backupPath).delete();
      }
      await legacyFile.rename(backupPath);

      await _setMigrationPhase(
        dir: dir,
        shopId: shopId,
        phase: LegacyMigrationPhase.completed,
        sourcePath: backupPath,
      );

      return LegacyMigrationResult(
        queuedMutations: queued,
        exportedPersonalFinanceRows: pfRows,
        migrated: true,
      );
    }

    return _recoverIfTargetShopEmpty(
      dir: dir,
      shopId: shopId,
      targetFile: targetFile,
    );
  }

  Future<LegacyMigrationResult> _recoverIfTargetShopEmpty({
    required String dir,
    required String shopId,
    required File targetFile,
  }) async {
    int currentCount = 0;
    final checkDb = AppDatabase.forTesting(NativeDatabase(targetFile));
    try {
      currentCount = await _countBusinessRecords(checkDb);
    } finally {
      await checkDb.close();
    }
    if (currentCount > 0) {
      return const LegacyMigrationResult(
        queuedMutations: 0,
        exportedPersonalFinanceRows: 0,
        migrated: false,
      );
    }

    final sourceTables = await _loadFirstPopulatedRecoveryTables(
      dir: dir,
      excludePath: targetFile.path,
    );
    if (sourceTables == null) {
      return const LegacyMigrationResult(
        queuedMutations: 0,
        exportedPersonalFinanceRows: 0,
        migrated: false,
      );
    }

    final targetDb = AppDatabase.forTesting(NativeDatabase(targetFile));
    try {
      final targetBackupRepo = SqliteBackupRepository(targetDb);
      await targetBackupRepo.restoreAllTables(sourceTables);
      final queued = await _queueTablesIntoOutbox(
        shopDb: targetDb,
        shopId: shopId,
        tables: sourceTables,
      );
      final pfRows = (sourceTables['personalFinanceAccounts']?.length ?? 0) +
          (sourceTables['personalFinanceTransactions']?.length ?? 0);

      return LegacyMigrationResult(
        queuedMutations: queued,
        exportedPersonalFinanceRows: pfRows,
        migrated: true,
      );
    } finally {
      await targetDb.close();
    }
  }

  Future<List<LocalRecoverySource>> findRecoverableDatabases({
    String? excludeShopId,
    String? directoryPath,
  }) async {
    final dir = await _resolveDir(directoryPath);
    final excludeName = (excludeShopId != null && excludeShopId.isNotEmpty)
        ? 'shop_$excludeShopId.sqlite'
        : null;
    final candidates = _candidateRecoveryFiles(
      dir: dir,
      excludeFileName: excludeName,
    );

    final results = <LocalRecoverySource>[];
    for (final file in candidates) {
      final db = AppDatabase.forTesting(NativeDatabase(file));
      try {
        final count = await _countBusinessRecords(db);
        if (count > 0) {
          final base = p.basename(file.path);
          final label = base == '$legacyDbFileName.migrated.bak'
              ? 'Previous App Database Backup'
              : (base == legacyDbFileName
                  ? 'Offline Device Database'
                  : 'Previous Shop Session ($base)');
          results.add(
            LocalRecoverySource(
              path: file.path,
              label: label,
              recordCount: count,
              modifiedAt: file.lastModifiedSync(),
            ),
          );
        }
      } catch (_) {
        // Ignore unreadable/corrupt backup candidates.
      } finally {
        await db.close();
      }
    }
    return results;
  }

  Future<Map<String, List<Map<String, dynamic>>>> readBackupTablesFromFile(
    String sourcePath,
  ) async {
    final file = File(sourcePath);
    if (!await file.exists()) {
      throw FileSystemException('Backup database file not found', sourcePath);
    }
    final db = AppDatabase.forTesting(NativeDatabase(file));
    try {
      return await SqliteBackupRepository(db).exportAllTables();
    } finally {
      await db.close();
    }
  }

  List<File> _candidateRecoveryFiles({
    required String dir,
    String? excludeFileName,
  }) {
    final candidates = <File>[];
    final legacy = File(p.join(dir, legacyDbFileName));
    if (legacy.existsSync() && p.basename(legacy.path) != excludeFileName) {
      candidates.add(legacy);
    }
    final migratedBak = File(p.join(dir, '$legacyDbFileName.migrated.bak'));
    if (migratedBak.existsSync()) {
      candidates.add(migratedBak);
    }

    final shopFiles = Directory(dir)
        .listSync()
        .whereType<File>()
        .where((f) {
          final name = p.basename(f.path);
          return name.startsWith('shop_') &&
              name.endsWith('.sqlite') &&
              name != excludeFileName;
        })
        .toList()
      ..sort(
        (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
      );
    candidates.addAll(shopFiles);
    return candidates;
  }

  Future<Map<String, List<Map<String, dynamic>>>?>
      _loadFirstPopulatedRecoveryTables({
    required String dir,
    required String excludePath,
  }) async {
    final candidates = _candidateRecoveryFiles(
      dir: dir,
      excludeFileName: p.basename(excludePath),
    );

    for (final file in candidates) {
      final db = AppDatabase.forTesting(NativeDatabase(file));
      try {
        if (await _countBusinessRecords(db) > 0) {
          return await SqliteBackupRepository(db).exportAllTables();
        }
      } catch (_) {
        // Skip unreadable/corrupt backup files and continue checking others.
      } finally {
        await db.close();
      }
    }
    return null;
  }

  Future<int> _queueTablesIntoOutbox({
    required AppDatabase shopDb,
    required String shopId,
    required Map<String, List<Map<String, dynamic>>> tables,
  }) async {
    int queued = 0;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    await shopDb.transaction(() async {
      for (final entry in syncEntityTypesByBackupTable.entries) {
        final rows = tables[entry.key] ?? const [];
        for (final row in rows) {
          final entityId = (row['id'] ?? row['name'] ?? '').toString();
          if (entityId.isEmpty) continue;
          await shopDb.into(shopDb.syncOutbox).insert(
                SyncOutboxCompanion.insert(
                  id: '${shopId}_${entry.value}_$entityId',
                  entityType: entry.value,
                  entityId: entityId,
                  operation: 'upsert',
                  payloadJson: jsonEncode(row),
                  createdAt: nowIso,
                ),
                mode: InsertMode.insertOrIgnore,
              );
          queued++;
        }
      }
    });
    return queued;
  }
}
