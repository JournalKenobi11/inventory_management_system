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
      'shows starter and existing custom category chips and populates Category on tap',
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

        expect(find.text('brakes'), findsOneWidget);
        expect(find.text('engine'), findsOneWidget);

        await tester.tap(find.text('brakes'));
        await tester.pumpAndSettle();

        final categoryField = tester.widget<TextFormField>(
          find.widgetWithText(TextFormField, 'Category'),
        );
        expect(categoryField.controller?.text, 'brakes');

        // Scroll horizontally to verify existing custom category is also suggested
        await tester.scrollUntilVisible(
          find.text('ac & cooling'),
          200,
          scrollable: find.descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text('ac & cooling'), findsOneWidget);
      },
    );
  });
}
