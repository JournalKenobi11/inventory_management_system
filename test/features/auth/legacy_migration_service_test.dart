import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/auth/services/legacy_migration_service.dart';

void main() {
  late Directory tempDir;
  late LegacyMigrationService migrationService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('legacy_mig_test_');
    migrationService = LegacyMigrationService();
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('returns none when no legacy database exists', () async {
    final preview = await migrationService.detectLegacyDatabase(
      directoryPath: tempDir.path,
    );
    expect(preview.hasLegacyDatabase, isFalse);
    expect(preview.totalRecords, 0);
  });

  test('detects legacy database, pre-fills shop settings, migrates to shop_<id>.sqlite, queues outbox, imports personal finance, and renames legacy file', () async {
    final legacyFile = File(p.join(tempDir.path, 'inventory_management.sqlite'));
    final legacyDb = AppDatabase.forTesting(NativeDatabase(legacyFile));

    await legacyDb.into(legacyDb.customers).insert(
          CustomersCompanion.insert(
            id: 'cust-1',
            name: 'Ramesh',
            mobile: '9876543210',
            createdDate: '2026-10-01T10:00:00Z',
          ),
        );
    await legacyDb.into(legacyDb.parts).insert(
          PartsCompanion.insert(
            id: 'part-1',
            partNumber: 'SP-001',
            partName: 'Spark Plug',
            purchasePrice: 100.0,
            sellingPrice: 150.0,
          ),
        );
    await legacyDb.into(legacyDb.personalFinanceTransactions).insert(
          PersonalFinanceTransactionsCompanion.insert(
            id: 'pf-tx-1',
            accountId: 'default-owner-account',
            type: 'debit',
            amount: 250.0,
            category: 'Food',
            transactionDate: '2026-10-02T12:00:00Z',
          ),
        );
    await legacyDb.close();

    // 1. Detect preview
    final preview = await migrationService.detectLegacyDatabase(
      directoryPath: tempDir.path,
    );
    expect(preview.hasLegacyDatabase, isTrue);
    expect(preview.totalRecords, 3);
    expect(preview.shopSettings, isNotNull);
    expect(preview.shopSettings!.businessName, 'Mestry Motors');

    // 2. Migrate to new shopId
    Map<String, List<Map<String, dynamic>>>? importedPf;
    final result = await migrationService.migrateLegacyToShop(
      shopId: 'shop-abc-123',
      directoryPath: tempDir.path,
      importPersonalFinance: (payload) async {
        importedPf = payload;
      },
    );

    expect(result.migrated, isTrue);
    expect(result.queuedMutations, greaterThanOrEqualTo(3)); // customer, part, counter
    expect(result.exportedPersonalFinanceRows, 2); // 1 default account + 1 tx

    // 3. Verify personal finance was sent to importer
    expect(importedPf, isNotNull);
    expect(importedPf!['accounts']!.length, 1);
    expect(importedPf!['transactions']!.length, 1);

    // 4. Verify legacy DB was renamed to .migrated.bak
    expect(await legacyFile.exists(), isFalse);
    expect(
      await File(p.join(tempDir.path, 'inventory_management.sqlite.migrated.bak')).exists(),
      isTrue,
    );

    // 5. Verify new shop_<id>.sqlite has the migrated customer, part, and sync_outbox rows
    final migratedFile = File(p.join(tempDir.path, 'shop_shop-abc-123.sqlite'));
    expect(await migratedFile.exists(), isTrue);
    final shopDb = AppDatabase.forTesting(NativeDatabase(migratedFile));
    try {
      final customers = await shopDb.select(shopDb.customers).get();
      expect(customers.length, 1);
      expect(customers.first.name, 'Ramesh');

      final outbox = await shopDb.select(shopDb.syncOutbox).get();
      expect(outbox.any((r) => r.entityType == 'customer' && r.entityId == 'cust-1'), isTrue);
      expect(outbox.any((r) => r.entityType == 'part' && r.entityId == 'part-1'), isTrue);

      // Online-only Personal Finance rows must be cleared from local synced shop DB
      expect(await shopDb.select(shopDb.personalFinanceTransactions).get(), isEmpty);
      expect(await shopDb.select(shopDb.personalFinanceAccounts).get(), isEmpty);
    } finally {
      await shopDb.close();
    }
  });
}
