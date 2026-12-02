import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show InsertMode;
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../database/app_database.dart';
import '../../export/repositories/sqlite/sqlite_backup_repository.dart';
import '../../settings/models/shop_settings.dart';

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

typedef PersonalFinanceImporter = Future<void> Function(
  Map<String, List<Map<String, dynamic>>> payload,
);

class LegacyMigrationService {
  static const String legacyDbFileName = 'inventory_management.sqlite';

  Future<String> _resolveDir(String? customDirPath) async {
    if (customDirPath != null && customDirPath.isNotEmpty) {
      return customDirPath;
    }
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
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
      final customersCount = (await db.select(db.customers).get()).length;
      final partsCount = (await db.select(db.parts).get()).length;
      final invoicesCount = (await db.select(db.invoices).get()).length;
      final expensesCount = (await db.select(db.expenses).get()).length;
      final employeesCount = (await db.select(db.employees).get()).length;
      final pfTxCount =
          (await db.select(db.personalFinanceTransactions).get()).length;

      final total = customersCount +
          partsCount +
          invoicesCount +
          expensesCount +
          employeesCount +
          pfTxCount;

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

  /// Copies `inventory_management.sqlite` to `shop_<shopId>.sqlite`, runs Drift
  /// migration (v7 -> v8), queues all synced business rows into `sync_outbox`
  /// in dependency order, exports legacy Personal Finance rows via
  /// [importPersonalFinance], and renames the legacy DB to `.migrated.bak`.
  Future<LegacyMigrationResult> migrateLegacyToShop({
    required String shopId,
    String? directoryPath,
    PersonalFinanceImporter? importPersonalFinance,
  }) async {
    final dir = await _resolveDir(directoryPath);
    final legacyFile = File(p.join(dir, legacyDbFileName));
    if (!await legacyFile.exists()) {
      return const LegacyMigrationResult(
        queuedMutations: 0,
        exportedPersonalFinanceRows: 0,
        migrated: false,
      );
    }

    final targetFile = File(p.join(dir, 'shop_$shopId.sqlite'));
    if (!await targetFile.exists()) {
      await legacyFile.copy(targetFile.path);
    }

    final shopDb = AppDatabase.forTesting(NativeDatabase(targetFile));
    int queued = 0;
    int pfRows = 0;

    try {
      final backupRepo = SqliteBackupRepository(shopDb);
      final tables = await backupRepo.exportAllTables();

      // Upload legacy Personal Finance rows to online-only server endpoint
      final pfAccounts = tables['personalFinanceAccounts'] ?? const [];
      final pfTxs = tables['personalFinanceTransactions'] ?? const [];
      pfRows = pfAccounts.length + pfTxs.length;
      if (pfRows > 0 && importPersonalFinance != null) {
        await importPersonalFinance({
          'accounts': pfAccounts,
          'transactions': pfTxs,
        });
      }

      // Queue synced tables into sync_outbox in foreign-key dependency order
      const orderedTables = <String, String>{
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
      };

      final nowIso = DateTime.now().toUtc().toIso8601String();
      await shopDb.transaction(() async {
        // Clear online-only Personal Finance rows from the synced shop DB
        await shopDb.delete(shopDb.personalFinanceTransactions).go();
        await shopDb.delete(shopDb.personalFinanceAccounts).go();

        for (final entry in orderedTables.entries) {
          final rows = tables[entry.key] ?? const [];
          for (final row in rows) {
            final entityId =
                (row['id'] ?? row['name'] ?? '').toString();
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
    } finally {
      await shopDb.close();
    }

    // Rename legacy file to .migrated.bak so it is never imported twice
    final backupPath = p.join(dir, '$legacyDbFileName.migrated.bak');
    if (await File(backupPath).exists()) {
      await File(backupPath).delete();
    }
    await legacyFile.rename(backupPath);

    return LegacyMigrationResult(
      queuedMutations: queued,
      exportedPersonalFinanceRows: pfRows,
      migrated: true,
    );
  }
}
