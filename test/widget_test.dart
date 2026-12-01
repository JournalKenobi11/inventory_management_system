import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:inventory_management_system/core/config/establishment_config.dart';
import 'package:inventory_management_system/core/di/providers.dart';
import 'package:inventory_management_system/core/network/connectivity_service.dart';
import 'package:inventory_management_system/core/network/secure_storage_service.dart';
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
    },
  );
}
