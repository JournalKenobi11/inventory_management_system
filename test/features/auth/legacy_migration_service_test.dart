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

  test('detects legacy database, migrates to shop_<id>.sqlite preserving personal finance, queues outbox, and renames legacy file', () async {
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
    expect(preview.shopSettings!.businessName, 'My Workshop');

    // 2. Migrate to new shopId
    final result = await migrationService.migrateLegacyToShop(
      shopId: 'shop-abc-123',
      directoryPath: tempDir.path,
    );

    expect(result.migrated, isTrue);
    expect(result.queuedMutations, greaterThanOrEqualTo(5)); // customer, part, pf account, pf tx, counter
    expect(result.exportedPersonalFinanceRows, 2); // 1 default account + 1 tx

    // 3. Verify legacy DB was renamed to .migrated.bak
    expect(await legacyFile.exists(), isFalse);
    expect(
      await File(p.join(tempDir.path, 'inventory_management.sqlite.migrated.bak')).exists(),
      isTrue,
    );

    // 4. Verify new shop_<id>.sqlite kept all data including Personal Finance and queued outbox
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
      expect(
        outbox.any((r) => r.entityType == 'personal_finance_transaction' && r.entityId == 'pf-tx-1'),
        isTrue,
      );

      // Personal Finance rows must be preserved locally for offline-first sync
      expect((await shopDb.select(shopDb.personalFinanceTransactions).get()).length, 1);
      expect((await shopDb.select(shopDb.personalFinanceAccounts).get()).length, 1);
    } finally {
      await shopDb.close();
    }
  });

  test('recovers an empty shop_<id>.sqlite automatically from inventory_management.sqlite.migrated.bak', () async {
    final bakFile = File(p.join(tempDir.path, 'inventory_management.sqlite.migrated.bak'));
    final bakDb = AppDatabase.forTesting(NativeDatabase(bakFile));
    await bakDb.into(bakDb.customers).insert(
          CustomersCompanion.insert(
            id: 'cust-bak',
            name: 'Recovered Owner',
            mobile: '9876543211',
            createdDate: '2026-10-01T10:00:00Z',
          ),
        );
    await bakDb.into(bakDb.personalFinanceTransactions).insert(
          PersonalFinanceTransactionsCompanion.insert(
            id: 'pf-bak',
            accountId: 'default-owner-account',
            type: 'credit',
            amount: 1200.0,
            category: 'Savings',
            transactionDate: '2026-10-02T12:00:00Z',
          ),
        );
    await bakDb.close();

    // Empty active shop DB (e.g. after earlier epoch reset or new shop_id)
    final emptyShopFile = File(p.join(tempDir.path, 'shop_shop-new-1.sqlite'));
    final emptyDb = AppDatabase.forTesting(NativeDatabase(emptyShopFile));
    await emptyDb.select(emptyDb.customers).get();
    await emptyDb.close();

    final result = await migrationService.migrateLegacyToShop(
      shopId: 'shop-new-1',
      directoryPath: tempDir.path,
    );

    expect(result.migrated, isTrue);
    expect(result.queuedMutations, greaterThanOrEqualTo(3));

    final recoveredDb = AppDatabase.forTesting(NativeDatabase(emptyShopFile));
    try {
      final customers = await recoveredDb.select(recoveredDb.customers).get();
      expect(customers.length, 1);
      expect(customers.first.name, 'Recovered Owner');
      final txs = await recoveredDb.select(recoveredDb.personalFinanceTransactions).get();
      expect(txs.length, 1);
      final outbox = await recoveredDb.select(recoveredDb.syncOutbox).get();
      expect(outbox.any((r) => r.entityId == 'cust-bak'), isTrue);
      expect(outbox.any((r) => r.entityId == 'pf-bak'), isTrue);
    } finally {
      await recoveredDb.close();
    }
  });

  test('copies inventory_management.sqlite into pre-existing empty shop_<id>.sqlite', () async {
    final legacyFile = File(p.join(tempDir.path, 'inventory_management.sqlite'));
    final legacyDb = AppDatabase.forTesting(NativeDatabase(legacyFile));
    await legacyDb.into(legacyDb.customers).insert(
          CustomersCompanion.insert(
            id: 'cust-pre',
            name: 'Pre-Existing Shop',
            mobile: '9888877777',
            createdDate: '2026-10-01T10:00:00Z',
          ),
        );
    await legacyDb.close();

    // Empty shop_<id>.sqlite already exists on disk (e.g. from prior session/reset)
    final emptyShopFile = File(p.join(tempDir.path, 'shop_shop-pre-1.sqlite'));
    final emptyShopDb = AppDatabase.forTesting(NativeDatabase(emptyShopFile));
    await emptyShopDb.select(emptyShopDb.customers).get();
    await emptyShopDb.close();

    final result = await migrationService.migrateLegacyToShop(
      shopId: 'shop-pre-1',
      directoryPath: tempDir.path,
    );

    expect(result.migrated, isTrue);
    expect(result.queuedMutations, greaterThanOrEqualTo(1));
    expect(await legacyFile.exists(), isFalse);

    final verifiedDb = AppDatabase.forTesting(NativeDatabase(emptyShopFile));
    try {
      final customers = await verifiedDb.select(verifiedDb.customers).get();
      expect(customers.length, 1);
      expect(customers.first.name, 'Pre-Existing Shop');
    } finally {
      await verifiedDb.close();
    }
  });

  test('findRecoverableDatabases lists populated .migrated.bak and excludes active shop', () async {
    final bakFile = File(p.join(tempDir.path, 'inventory_management.sqlite.migrated.bak'));
    final bakDb = AppDatabase.forTesting(NativeDatabase(bakFile));
    await bakDb.into(bakDb.customers).insert(
          CustomersCompanion.insert(
            id: 'cust-find',
            name: 'Found Customer',
            mobile: '9777766666',
            createdDate: '2026-10-01T10:00:00Z',
          ),
        );
    await bakDb.close();

    final activeFile = File(p.join(tempDir.path, 'shop_active-1.sqlite'));
    final activeDb = AppDatabase.forTesting(NativeDatabase(activeFile));
    await activeDb.into(activeDb.customers).insert(
          CustomersCompanion.insert(
            id: 'cust-active',
            name: 'Current Customer',
            mobile: '9666655555',
            createdDate: '2026-10-01T10:00:00Z',
          ),
        );
    await activeDb.close();

    final sources = await migrationService.findRecoverableDatabases(
      excludeShopId: 'active-1',
      directoryPath: tempDir.path,
    );
    expect(sources.length, 1);
    expect(sources.first.recordCount, 1);

    final tables = await migrationService.readBackupTablesFromFile(sources.first.path);
    expect(tables['customers']!.length, 1);
    expect(tables['customers']!.first['name'], 'Found Customer');
  });
}
