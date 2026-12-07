import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/parts/repositories/sqlite/sqlite_part_repository.dart';
import 'package:inventory_management_system/features/parts/screens/part_list_screen.dart';
import 'package:inventory_management_system/features/parts/services/part_service.dart';

void main() {
  group('PartListScreen Inventory Priority Tests', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets('renders low stock items at the top and normal items alphabetically',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final service = PartService(
        SqlitePartRepository(db),
      );

      // Seed parts
      await service.createPart(
        partNumber: 'P-Z',
        partName: 'Zebra Tyres',
        purchasePrice: 1000,
        sellingPrice: 1500,
        currentStock: 20,
        lowStockThreshold: 5,
      );
      await service.createPart(
        partNumber: 'P-A',
        partName: 'Alpha Battery',
        purchasePrice: 2000,
        sellingPrice: 2500,
        currentStock: 10,
        lowStockThreshold: 5,
      );
      await service.createPart(
        partNumber: 'P-EMPTY',
        partName: 'Brake Disc',
        purchasePrice: 300,
        sellingPrice: 500,
        currentStock: 0,
        lowStockThreshold: 5,
      );
      await service.createPart(
        partNumber: 'P-LOW',
        partName: 'Chain Lubricant',
        purchasePrice: 150,
        sellingPrice: 250,
        currentStock: 2,
        lowStockThreshold: 5,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: PartListScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Find all part name text widgets in order
      final nameFinder = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.style?.fontWeight == FontWeight.bold) &&
            [
              'brake disc',
              'chain lubricant',
              'alpha battery',
              'zebra tyres',
            ].contains(widget.data),
      );

      final renderedNames = tester
          .widgetList<Text>(nameFinder)
          .map((t) => t.data)
          .toList();

      // 0 stock: brake disc
      // 2 stock: chain lubricant
      // Normal in-stock: alpha battery, then zebra tyres
      expect(renderedNames, [
        'brake disc',
        'chain lubricant',
        'alpha battery',
        'zebra tyres',
      ]);

      // Both LOW STOCK badges should be visible
      expect(find.text('LOW STOCK'), findsNWidgets(2));
      // Both IN STOCK badges should be visible
      expect(find.text('IN STOCK'), findsNWidgets(2));
    });

    testWidgets('supports sorting via bottom sheet and stock bracket chips',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final service = PartService(SqlitePartRepository(db));
      await service.createPart(
        partNumber: 'prt-c',
        partName: 'cheap bolt',
        category: 'hardware',
        purchasePrice: 10,
        sellingPrice: 20,
        currentStock: 0,
        lowStockThreshold: 5,
      );
      await service.createPart(
        partNumber: 'prt-e',
        partName: 'expensive kit',
        category: 'engine',
        purchasePrice: 1500,
        sellingPrice: 2500,
        currentStock: 10,
        lowStockThreshold: 2,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: PartListScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Sort & Filter bottom sheet and choose Selling Price (High -> Low)
      await tester.tap(find.text('Sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Selling Price (High → Low)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      final nameFinder = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.style?.fontWeight == FontWeight.bold &&
            ['cheap bolt', 'expensive kit'].contains(widget.data),
      );
      expect(
        tester.widgetList<Text>(nameFinder).map((t) => t.data).toList(),
        ['expensive kit', 'cheap bolt'],
      );

      // Tap Out of Stock (0) bracket chip -> only cheap bolt remains
      await tester.tap(find.text('Out of Stock (0)'));
      await tester.pumpAndSettle();

      expect(find.text('cheap bolt'), findsOneWidget);
      expect(find.text('expensive kit'), findsNothing);
    });
  });
}
