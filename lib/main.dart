import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/widgets/animated_app_drawer.dart';
import 'features/auth/auth.dart';
import 'features/billing/billing.dart';
import 'features/customers/customers.dart';
import 'features/dashboard/dashboard.dart';
import 'features/export/export.dart';
import 'features/parts/parts.dart';
import 'features/reports/reports.dart';
import 'features/sync/sync.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: InventoryManagementApp()));
}

class InventoryManagementApp extends ConsumerWidget {
  const InventoryManagementApp({super.key});

  static final GlobalKey<NavigatorState> rootNavigatorKey =
      GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authAsync = ref.watch(authStateProvider);

    ref.listen<AsyncValue<AppSessionState>>(authStateProvider, (prev, next) {
      final state = next.asData?.value;
      if (state is SessionUnauthenticated || state is SessionNeedsShopSetup) {
        rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      }
    });

    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: const String.fromEnvironment(
        'APP_NAME',
        defaultValue: 'Inventory Management System',
      ),
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0D47A1)),
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: ZoomPageTransitionsBuilder(),
            TargetPlatform.iOS: ZoomPageTransitionsBuilder(),
            TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          },
        ),
      ),
      home: authAsync.when(
        loading: () => const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        ),
        error: (_, __) => const LoginScreen(),
        data: (sessionState) {
          return switch (sessionState) {
            SessionUnauthenticated(:final isDeviceReplaced) =>
              LoginScreen(isDeviceReplaced: isDeviceReplaced),
            SessionNeedsShopSetup() => const ShopSetupScreen(),
            SessionReadOnlyGraceExpired() =>
              const MainNavigationShell(isReadOnly: true),
            SessionActiveWritable() =>
              const MainNavigationShell(isReadOnly: false),
          };
        },
      ),
    );
  }
}

class MainNavigationShell extends ConsumerStatefulWidget {
  final bool isReadOnly;

  const MainNavigationShell({
    super.key,
    this.isReadOnly = false,
  });

  @override
  ConsumerState<MainNavigationShell> createState() =>
      _MainNavigationShellState();
}

class _MainNavigationShellState extends ConsumerState<MainNavigationShell>
    with WidgetsBindingObserver {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      if (mounted) {
        final sync = ref.read(syncServiceProvider);
        sync.startAutoSync();
        sync.scheduleDebouncedSync(delay: const Duration(milliseconds: 400));
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(syncServiceProvider).scheduleDebouncedSync(
            delay: const Duration(milliseconds: 500),
          );
    }
  }

  final List<Widget> _screens = const [
    DashboardScreen(),
    BillingScreen(),
    PartListScreen(),
    CustomerListScreen(),
    ReportsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final useNavigationRail = screenWidth >= 720;

    final bodyContent = useNavigationRail
        ? SafeArea(
            child: Row(
              children: [
                NavigationRail(
                  selectedIndex: _currentIndex,
                  onDestinationSelected: (idx) =>
                      setState(() => _currentIndex = idx),
                  labelType: NavigationRailLabelType.all,
                  leading: Builder(
                    builder: (ctx) => IconButton(
                      icon: const Icon(Icons.menu),
                      tooltip: 'Menu',
                      onPressed: () => Scaffold.of(ctx).openDrawer(),
                    ),
                  ),
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.dashboard_outlined),
                      selectedIcon: Icon(Icons.dashboard_rounded),
                      label: Text('Dashboard'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.point_of_sale_outlined),
                      selectedIcon: Icon(Icons.point_of_sale_rounded),
                      label: Text('Billing'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.inventory_2_outlined),
                      selectedIcon: Icon(Icons.inventory_2_rounded),
                      label: Text('Inventory'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.people_alt_outlined),
                      selectedIcon: Icon(Icons.people_alt_rounded),
                      label: Text('Customers'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.analytics_outlined),
                      selectedIcon: Icon(Icons.analytics_rounded),
                      label: Text('Reports'),
                    ),
                  ],
                ),
                const VerticalDivider(thickness: 1, width: 1),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: KeyedSubtree(
                      key: ValueKey<int>(_currentIndex),
                      child: _screens[_currentIndex],
                    ),
                  ),
                ),
              ],
            ),
          )
        : AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: KeyedSubtree(
              key: ValueKey<int>(_currentIndex),
              child: _screens[_currentIndex],
            ),
          );

    final migrationError = ref.watch(lastMigrationErrorProvider);

    return Scaffold(
      drawer: AnimatedAppDrawer(
        currentIndex: _currentIndex,
        onNavigate: (idx) => setState(() => _currentIndex = idx),
      ),
      body: Column(
        children: [
          if (widget.isReadOnly)
            MaterialBanner(
              content: const Text(
                'Offline verification expired (over 24 hours). Connect to the internet to verify and continue editing.',
              ),
              leading: const Icon(Icons.lock_clock_outlined),
              actions: [
                TextButton(
                  onPressed: () => ref
                      .read(authStateProvider.notifier)
                      .refreshEntitlement(),
                  child: const Text('Verify Now'),
                ),
              ],
            ),
          if (migrationError != null)
            MaterialBanner(
              content: Text(
                'Previous workshop data needs attention: $migrationError',
              ),
              leading: const Icon(Icons.warning_amber_rounded),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const BackupScreen()),
                    );
                  },
                  child: const Text('Open Backup & Restore'),
                ),
                TextButton(
                  onPressed: () => ref
                      .read(lastMigrationErrorProvider.notifier)
                      .setError(null),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          Expanded(child: bodyContent),
        ],
      ),
      bottomNavigationBar: useNavigationRail
          ? null
          : NavigationBar(
              selectedIndex: _currentIndex,
              onDestinationSelected: (idx) =>
                  setState(() => _currentIndex = idx),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard_rounded),
                  label: 'Dashboard',
                ),
                NavigationDestination(
                  icon: Icon(Icons.point_of_sale_outlined),
                  selectedIcon: Icon(Icons.point_of_sale_rounded),
                  label: 'Billing',
                ),
                NavigationDestination(
                  icon: Icon(Icons.inventory_2_outlined),
                  selectedIcon: Icon(Icons.inventory_2_rounded),
                  label: 'Inventory',
                ),
                NavigationDestination(
                  icon: Icon(Icons.people_alt_outlined),
                  selectedIcon: Icon(Icons.people_alt_rounded),
                  label: 'Customers',
                ),
                NavigationDestination(
                  icon: Icon(Icons.analytics_outlined),
                  selectedIcon: Icon(Icons.analytics_rounded),
                  label: 'Reports',
                ),
              ],
            ),
    );
  }
}
