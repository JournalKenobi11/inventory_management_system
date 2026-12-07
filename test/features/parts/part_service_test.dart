import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:inventory_management_system/core/errors/app_exceptions.dart';
import 'package:inventory_management_system/database/app_database.dart'
    as db;
import 'package:inventory_management_system/features/parts/models/part_query.dart';
import 'package:inventory_management_system/features/parts/repositories/sqlite/sqlite_part_repository.dart';
import 'package:inventory_management_system/features/parts/services/part_service.dart';

void main() {
  late db.AppDatabase database;
  late PartService service;

  setUp(() {
    database = db.AppDatabase.forTesting(
      NativeDatabase.memory(),
    );

    final repository = SqlitePartRepository(database);
    service = PartService(repository);
  });

  tearDown(() async {
    await database.close();
  });

  test('creates a part', () async {
    final part = await service.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      category: 'Brakes',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
      currentStock: 10,
      lowStockThreshold: 5,
    );

    expect(part.partNumber, 'brk-001');
    expect(part.partName, 'brake pad');
    expect(part.purchasePrice, 500.0);
    expect(part.sellingPrice, 750.0);
    expect(part.currentStock, 10);
  });

  test('rejects duplicate part number', () async {
    await service.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
    );

    expect(
      () => service.createPart(
        partNumber: 'BRK-001',
        partName: 'Another Brake Pad',
        purchasePrice: 600.0,
        sellingPrice: 850.0,
      ),
      throwsA(isA<DuplicatePartNumberException>()),
    );
  });

  test('rejects negative purchase price', () async {
    expect(
      () => service.createPart(
        partNumber: 'BRK-001',
        partName: 'Brake Pad',
        purchasePrice: -500.0,
        sellingPrice: 750.0,
      ),
      throwsA(isA<ValidationException>()),
    );
  });

  test('rejects negative selling price', () async {
    expect(
      () => service.createPart(
        partNumber: 'BRK-001',
        partName: 'Brake Pad',
        purchasePrice: 500.0,
        sellingPrice: -750.0,
      ),
      throwsA(isA<ValidationException>()),
    );
  });

  test('rejects negative initial stock', () async {
    expect(
      () => service.createPart(
        partNumber: 'BRK-001',
        partName: 'Brake Pad',
        purchasePrice: 500.0,
        sellingPrice: 750.0,
        currentStock: -1,
      ),
      throwsA(isA<ValidationException>()),
    );
  });

  test('adjusts stock upward', () async {
    final part = await service.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
      currentStock: 10,
    );

    await service.adjustStock(part.id, 5);

    final updated = await service.getPartById(part.id);

    expect(updated!.currentStock, 15);
  });

  test('rejects stock adjustment that makes stock negative', () async {
    final part = await service.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
      currentStock: 3,
    );

    expect(
      () => service.adjustStock(part.id, -4),
      throwsA(isA<InsufficientStockException>()),
    );

    final unchanged = await service.getPartById(part.id);

    expect(unchanged!.currentStock, 3);
  });

  test('returns low stock parts', () async {
    await service.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
      currentStock: 3,
      lowStockThreshold: 5,
    );

    await service.createPart(
      partNumber: 'OIL-001',
      partName: 'Engine Oil',
      purchasePrice: 300.0,
      sellingPrice: 450.0,
      currentStock: 20,
      lowStockThreshold: 5,
    );

    final lowStockParts = await service.getLowStockParts();

    expect(lowStockParts.length, 1);
    expect(lowStockParts.first.partNumber, 'brk-001');
  });

  test('updates part without falsely triggering duplicate part number',
      () async {
    final part = await service.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
    );

    final updated = part.copyWith(
      partName: 'Premium Brake Pad',
      sellingPrice: 850.0,
    );

    await service.updatePart(updated);

    final result = await service.getPartById(part.id);

    expect(result!.partName, 'premium brake pad');
    expect(result.sellingPrice, 850.0);
    expect(result.partNumber, 'brk-001');
  });

  test('rejects changing part number to an existing part number',
      () async {
    final first = await service.createPart(
      partNumber: 'BRK-001',
      partName: 'Brake Pad',
      purchasePrice: 500.0,
      sellingPrice: 750.0,
    );

    await service.createPart(
      partNumber: 'OIL-001',
      partName: 'Engine Oil',
      purchasePrice: 300.0,
      sellingPrice: 450.0,
    );

    final changed = first.copyWith(
      partNumber: 'OIL-001',
    );

    expect(
      () => service.updatePart(changed),
      throwsA(isA<DuplicatePartNumberException>()),
    );
  });

  test('sorts inventory parts with priority: low stock first (lowest stock at top), then alphabetically', () async {
    // Normal in-stock items
    await service.createPart(
      partNumber: 'P-Z',
      partName: 'Zebra Part',
      purchasePrice: 100,
      sellingPrice: 150,
      currentStock: 25,
      lowStockThreshold: 5,
    );
    await service.createPart(
      partNumber: 'P-A',
      partName: 'Alpha Part',
      purchasePrice: 100,
      sellingPrice: 150,
      currentStock: 10,
      lowStockThreshold: 5,
    );

    // Low stock items
    await service.createPart(
      partNumber: 'P-LOW-3',
      partName: 'Clutch Wire',
      purchasePrice: 100,
      sellingPrice: 150,
      currentStock: 3,
      lowStockThreshold: 5,
    );
    await service.createPart(
      partNumber: 'P-ZERO',
      partName: 'Battery Unit',
      purchasePrice: 1000,
      sellingPrice: 1500,
      currentStock: 0,
      lowStockThreshold: 5,
    );
    await service.createPart(
      partNumber: 'P-LOW-1',
      partName: 'Air Filter',
      purchasePrice: 100,
      sellingPrice: 150,
      currentStock: 1,
      lowStockThreshold: 5,
    );

    final sortedParts = await service.getAllParts();
    final names = sortedParts.map((p) => p.partName).toList();

    // Priority 1 & 2: Low stock sorted by lowest stock first
    // 0 stock: BATTERY UNIT
    // 1 stock: AIR FILTER
    // 3 stock: CLUTCH WIRE
    // Priority 3: Normal in-stock sorted alphabetically
    // 10 stock: ALPHA PART
    // 25 stock: ZEBRA PART
    expect(names, [
      'battery unit',
      'air filter',
      'clutch wire',
      'alpha part',
      'zebra part',
    ]);
  });

  test('normalizes partNumber/partName to lowercase and rejects case-variant duplicates', () async {
    final created = await service.createPart(
      partNumber: 'PRT-Case-99',
      partName: 'Spark Plug Pro',
      category: 'Engine',
      purchasePrice: 50,
      sellingPrice: 100,
    );
    expect(created.partNumber, 'prt-case-99');
    expect(created.partName, 'spark plug pro');
    expect(created.category, 'engine');

    expect(
      () => service.createPart(
        partNumber: 'prt-case-99',
        partName: 'Another Name',
        purchasePrice: 50,
        sellingPrice: 100,
      ),
      throwsA(isA<DuplicatePartNumberException>()),
    );
  });

  test('filterAndSortParts supports all sort options, brackets, and categories', () async {
    await service.createPart(
      partNumber: 'p-1',
      partName: 'oil filter',
      category: 'engine',
      purchasePrice: 150,
      sellingPrice: 300,
      currentStock: 0,
      lowStockThreshold: 5,
    );
    await service.createPart(
      partNumber: 'p-2',
      partName: 'brake pad',
      category: 'brakes',
      purchasePrice: 600,
      sellingPrice: 1200,
      currentStock: 3,
      lowStockThreshold: 5,
    );
    await service.createPart(
      partNumber: 'p-3',
      partName: 'alloy wheel',
      category: 'wheels',
      purchasePrice: 2200,
      sellingPrice: 3500,
      currentStock: 10,
      lowStockThreshold: 2,
    );

    final all = await service.getAllParts();

    expect(service.extractCategories(all), ['brakes', 'engine', 'wheels']);

    // Sort by name A->Z and Z->A
    expect(
      service
          .filterAndSortParts(all, sortBy: PartSortOption.nameAsc)
          .map((p) => p.partName)
          .toList(),
      ['alloy wheel', 'brake pad', 'oil filter'],
    );
    expect(
      service
          .filterAndSortParts(all, sortBy: PartSortOption.nameDesc)
          .map((p) => p.partName)
          .toList(),
      ['oil filter', 'brake pad', 'alloy wheel'],
    );

    // Sort by selling price & purchase price
    expect(
      service
          .filterAndSortParts(all, sortBy: PartSortOption.sellingPriceDesc)
          .map((p) => p.partNumber)
          .toList(),
      ['p-3', 'p-2', 'p-1'],
    );
    expect(
      service
          .filterAndSortParts(all, sortBy: PartSortOption.purchasePriceAsc)
          .map((p) => p.partNumber)
          .toList(),
      ['p-1', 'p-2', 'p-3'],
    );

    // Sort by stock quantity
    expect(
      service
          .filterAndSortParts(all, sortBy: PartSortOption.stockDesc)
          .map((p) => p.partNumber)
          .toList(),
      ['p-3', 'p-2', 'p-1'],
    );

    // Stock brackets
    expect(
      service
          .filterAndSortParts(all, stockBracket: PartStockBracket.outOfStock)
          .map((p) => p.partNumber)
          .toList(),
      ['p-1'],
    );
    expect(
      service
          .filterAndSortParts(all, stockBracket: PartStockBracket.lowStock)
          .map((p) => p.partNumber)
          .toList(),
      ['p-1', 'p-2'],
    );
    expect(
      service
          .filterAndSortParts(all, stockBracket: PartStockBracket.inStock)
          .map((p) => p.partNumber)
          .toList(),
      ['p-3'],
    );

    // Price brackets
    expect(
      service
          .filterAndSortParts(all, priceBracket: PartPriceBracket.under500)
          .map((p) => p.partNumber)
          .toList(),
      ['p-1'],
    );
    expect(
      service
          .filterAndSortParts(all, priceBracket: PartPriceBracket.from500To2000)
          .map((p) => p.partNumber)
          .toList(),
      ['p-2'],
    );
    expect(
      service
          .filterAndSortParts(all, priceBracket: PartPriceBracket.above2000)
          .map((p) => p.partNumber)
          .toList(),
      ['p-3'],
    );

    // Category filter
    expect(
      service
          .filterAndSortParts(all, category: 'brakes')
          .map((p) => p.partNumber)
          .toList(),
      ['p-2'],
    );
  });

  test('getCategorySuggestions merges starter categories and custom inventory categories', () async {
    await service.createPart(
      partNumber: 'p-10',
      partName: 'coolant',
      category: 'ac & cooling',
      purchasePrice: 100,
      sellingPrice: 180,
    );
    await service.createPart(
      partNumber: 'p-11',
      partName: 'disc pad',
      category: 'brakes',
      purchasePrice: 200,
      sellingPrice: 350,
    );

    final all = await service.getAllParts();
    final suggestions = service.getCategorySuggestions(all);

    expect(suggestions, containsAll(['brakes', 'engine', 'ac & cooling']));
    expect(suggestions.where((c) => c == 'brakes').length, 1);
  });
}