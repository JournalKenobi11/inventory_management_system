import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:inventory_management_system/core/config/establishment_config.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/core/network/connectivity_service.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';
import 'package:inventory_management_system/database/app_database.dart';
import 'package:inventory_management_system/features/auth/auth.dart';
import 'package:inventory_management_system/main.dart';

class _TestAuthNotifier extends AuthNotifier {
  final AppSessionState _initial;
  _TestAuthNotifier(this._initial);

  @override
  Future<AppSessionState> build() async => _initial;
}

void main() {
  testWidgets('Unauthenticated launch shows LoginScreen', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageProvider.overrideWithValue(InMemorySecureStorageService()),
          connectivityServiceProvider.overrideWithValue(StaticConnectivityService()),
        ],
        child: const InventoryManagementApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('App shell loads smoke test when authenticated', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageProvider.overrideWithValue(InMemorySecureStorageService()),
          connectivityServiceProvider.overrideWithValue(StaticConnectivityService()),
          authStateProvider.overrideWith(
            () => _TestAuthNotifier(
              const SessionActiveWritable(isLegacyBypass: true),
            ),
          ),
        ],
        child: const InventoryManagementApp(),
      ),
    );

    expect(find.byType(InventoryManagementApp), findsOneWidget);
  });

  testWidgets(
    'Hamburger button is present at top-left and opens existing Drawer on tap',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageProvider.overrideWithValue(InMemorySecureStorageService()),
            connectivityServiceProvider.overrideWithValue(StaticConnectivityService()),
            authStateProvider.overrideWith(
              () => _TestAuthNotifier(
                const SessionActiveWritable(isLegacyBypass: true),
              ),
            ),
          ],
          child: const InventoryManagementApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final menuButtonFinder = find.byIcon(Icons.menu);
      expect(menuButtonFinder, findsWidgets);

      expect(find.text(EstablishmentConfig.name), findsNothing);

      await tester.tap(menuButtonFinder.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(Drawer), findsOneWidget);
      expect(find.text(EstablishmentConfig.name), findsOneWidget);
      expect(find.text('Personal Finance'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Sign Out'),
        150,
        scrollable: find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('Sign Out'), findsOneWidget);
    },
  );

  testWidgets(
    'Tapping Sign Out in Drawer confirms and navigates cleanly to LoginScreen',
    (WidgetTester tester) async {
      final storage = InMemorySecureStorageService();
      await storage.write('auth_refresh_token', 'tok');
      await storage.write('auth_user_json', '{"id":"u1","email":"a@b.com","phone":"9999999999","display_name":"Test","shop_id":"shop1"}');

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            secureStorageProvider.overrideWithValue(storage),
            connectivityServiceProvider.overrideWithValue(
              StaticConnectivityService(),
            ),
            authStateProvider.overrideWith(
              () => _TestAuthNotifier(
                const SessionActiveWritable(
                  user: AppUser(
                    id: 'u1',
                    email: 'a@b.com',
                    phone: '9999999999',
                    displayName: 'Test',
                    shopId: 'shop1',
                    deviceId: 'dev1',
                  ),
                ),
              ),
            ),
          ],
          child: const InventoryManagementApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byIcon(Icons.menu).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.scrollUntilVisible(
        find.text('Sign Out'),
        150,
        scrollable: find.descendant(
          of: find.byType(Drawer),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Sign Out'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Sign Out'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(await storage.read('auth_refresh_token'), isNull);
      expect(await storage.read('auth_user_json'), isNull);
    },
  );
}
