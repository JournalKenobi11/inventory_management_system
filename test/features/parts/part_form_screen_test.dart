import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/parts/repositories/sqlite/sqlite_part_repository.dart';
import 'package:inventory_management_system/features/parts/screens/part_form_screen.dart';
import 'package:inventory_management_system/features/parts/services/part_service.dart';

void main() {
  group('PartFormScreen Category Suggestions Tests', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets(
      'removes category chips and shows starts-with suggestions only when typing',
      (tester) async {
        final service = PartService(SqlitePartRepository(db));
        await service.createPart(
          partNumber: 'p-custom',
          partName: 'cabin filter',
          category: 'ac & cooling',
          purchasePrice: 250,
          sellingPrice: 400,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
            ],
            child: const MaterialApp(
              home: PartFormScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // No ChoiceChip strip is rendered
        expect(find.byType(ChoiceChip), findsNothing);

        // Tapping into empty Category field does not open suggestions
        final categoryFinder = find.widgetWithText(TextFormField, 'Category');
        await tester.tap(categoryFinder);
        await tester.pumpAndSettle();
        expect(find.text('brakes'), findsNothing);
        expect(find.text('lubricants'), findsNothing);

        // Typing 'l' shows 'lubricants' (starts-with only, not 'electrical' or 'clutch')
        await tester.enterText(categoryFinder, 'l');
        await tester.pumpAndSettle();
        expect(find.text('lubricants'), findsOneWidget);
        expect(find.text('electrical'), findsNothing);
        expect(find.text('clutch'), findsNothing);

        // Typing 'a' shows existing custom category 'ac & cooling' and tapping populates Category
        await tester.enterText(categoryFinder, 'a');
        await tester.pumpAndSettle();
        expect(find.text('ac & cooling'), findsOneWidget);

        await tester.tap(find.text('ac & cooling'));
        await tester.pumpAndSettle();

        final categoryField = tester.widget<TextFormField>(categoryFinder);
        expect(categoryField.controller?.text, 'ac & cooling');
      },
    );

    testWidgets(
      'auto-fills Category from Part Name and preserves manual user override',
      (tester) async {
        final service = PartService(SqlitePartRepository(db));
        await service.createPart(
          partNumber: 'oil-old',
          partName: 'castrol activ 20w40',
          category: 'lubricants',
          purchasePrice: 280,
          sellingPrice: 390,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
            ],
            child: const MaterialApp(
              home: PartFormScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final partNameFinder = find.widgetWithText(TextFormField, 'Part Name');
        final categoryFinder = find.widgetWithText(TextFormField, 'Category');

        await tester.enterText(partNameFinder, 'Castrol Power1 10W30');
        await tester.pumpAndSettle();

        final categoryField = tester.widget<TextFormField>(categoryFinder);
        expect(categoryField.controller?.text, 'lubricants');
        expect(
          find.textContaining('Auto-filled from similar shop part'),
          findsOneWidget,
        );

        // Once user edits Category manually, typing in Part Name no longer overwrites it
        await tester.enterText(categoryFinder, 'engine');
        await tester.pumpAndSettle();
        await tester.enterText(partNameFinder, 'Castrol Power1 10W30 Synthetic');
        await tester.pumpAndSettle();

        expect(categoryField.controller?.text, 'engine');
      },
    );
  });
}
