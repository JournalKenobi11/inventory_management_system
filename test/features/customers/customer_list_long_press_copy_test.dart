import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/customers/repositories/sqlite/sqlite_customer_repository.dart';
import 'package:inventory_management_system/features/customers/screens/customer_detail_screen.dart';
import 'package:inventory_management_system/features/customers/screens/customer_list_screen.dart';
import 'package:inventory_management_system/features/customers/services/customer_service.dart';

void main() {
  group('CustomerListScreen Long-Press Copy Tests', () {
    late AppDatabase db;
    String? clipboardText;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      clipboardText = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<dynamic, dynamic>;
          clipboardText = args['text'] as String?;
        }
        return null;
      });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      await db.close();
    });

    testWidgets(
      'long-press on mobile copies number, menu copies name, and tap opens detail',
      (tester) async {
        final service = CustomerService(SqliteCustomerRepository(db));
        await service.createCustomer(
          name: 'Rahul Sharma',
          mobile: '9876543210',
          vehicleName: 'Honda Activa',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
            ],
            child: const MaterialApp(
              home: CustomerListScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.longPress(find.text('9876543210'));
        await tester.pumpAndSettle();
        expect(clipboardText, '9876543210');
        expect(find.text('Copied mobile: 9876543210'), findsOneWidget);

        // Copy Name via overflow menu
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy Name'));
        await tester.pumpAndSettle();
        expect(clipboardText, 'Rahul Sharma');
        expect(find.text('Copied name: Rahul Sharma'), findsOneWidget);

        // Normal tap on name still navigates to CustomerDetailScreen
        await tester.tap(find.text('Rahul Sharma'));
        await tester.pumpAndSettle();
        expect(find.byType(CustomerDetailScreen), findsOneWidget);
      },
    );
  });
}
