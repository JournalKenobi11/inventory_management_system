import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth.dart';
import '../../features/expenses/expenses.dart';
import '../../features/export/export.dart';
import '../../features/personal_finance/personal_finance.dart';
import '../../features/purchases/purchases.dart';
import '../../features/salaries/salaries.dart';
import '../../features/settings/settings.dart';
import '../config/establishment_config.dart';

/// A modern, high-performance Material 3 sidebar drawer.
/// Optimized with [RepaintBoundary] and hardware acceleration to eliminate
/// gesture drag jitter and ensure 120fps fluid scrolling.
class AnimatedAppDrawer extends ConsumerWidget {
  final int currentIndex;
  final ValueChanged<int> onNavigate;

  const AnimatedAppDrawer({
    super.key,
    required this.currentIndex,
    required this.onNavigate,
  });

  void _navigatePush(BuildContext context, Widget screen) {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(MaterialPageRoute(builder: (_) => screen));
  }

  Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
    // Capture container and root navigator BEFORE closing the drawer, because
    // popping the drawer unmounts AnimatedAppDrawer and invalidates its ref.
    final container = ProviderScope.containerOf(context, listen: false);
    final navigator = Navigator.of(context, rootNavigator: true);
    navigator.pop();
    final confirmed = await showDialog<bool>(
      context: navigator.context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign Out'),
        content: const Text(
          'Sign out of your account? Your workshop data stored on this device will stay safe.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await container.read(authStateProvider.notifier).logout();
      navigator.popUntil((route) => route.isFirst);
    }
  }

  Widget _buildSectionLabel(String label, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.1,
          color: theme.colorScheme.onSurfaceVariant.withAlpha(180),
        ),
      ),
    );
  }

  Widget _buildDrawerItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    bool isSelected = false,
    Color? iconColor,
    required ThemeData theme,
  }) {
    final colorScheme = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: isSelected
            ? colorScheme.primaryContainer.withAlpha(140)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
      ),
      child: ListTile(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        dense: true,
        visualDensity: const VisualDensity(horizontal: 0, vertical: -1),
        leading: Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: isSelected
                ? colorScheme.primary
                : colorScheme.surfaceContainerHighest.withAlpha(100),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            size: 19,
            color: isSelected
                ? colorScheme.onPrimary
                : (iconColor ?? colorScheme.onSurfaceVariant),
          ),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected
                ? colorScheme.onPrimaryContainer
                : colorScheme.onSurface,
          ),
        ),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 18,
          color: isSelected
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant.withAlpha(90),
        ),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final settings = ref.watch(shopSettingsProvider).value;
    final authState = ref.watch(authStateProvider).asData?.value;
    final signedInUser = switch (authState) {
      SessionActiveWritable(:final user) => user,
      SessionReadOnlyGraceExpired(:final user) => user,
      SessionNeedsShopSetup(:final user) => user,
      _ => null,
    };
    final accountLabel = signedInUser == null
        ? null
        : (signedInUser.phone.isNotEmpty
            ? signedInUser.phone
            : signedInUser.email);

    final businessName = (settings != null && settings.businessName.trim().isNotEmpty)
        ? settings.businessName.trim()
        : EstablishmentConfig.name;

    final servicesSubtitle = (settings != null && settings.services.trim().isNotEmpty)
        ? settings.services.trim()
        : ((settings != null && settings.ownerName.trim().isNotEmpty)
            ? settings.ownerName.trim()
            : EstablishmentConfig.services);

    return Drawer(
      elevation: 4,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(28)),
      ),
      child: RepaintBoundary(
        child: Column(
          children: [
            // 1. Premium Brand Header
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(
                20,
                MediaQuery.paddingOf(context).top + 16,
                20,
                20,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    colorScheme.primary,
                    colorScheme.primary.withAlpha(210),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(45),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.white.withAlpha(60),
                          ),
                        ),
                        child: const Icon(
                          Icons.garage_rounded,
                          size: 34,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(35),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle,
                              size: 11,
                              color: Colors.white,
                            ),
                            SizedBox(width: 4),
                            Text(
                              'Active',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    businessName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.2,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    servicesSubtitle,
                    style: TextStyle(
                      color: Colors.white.withAlpha(200),
                      fontSize: 12,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (accountLabel != null && accountLabel.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Signed in: $accountLabel',
                      style: TextStyle(
                        color: Colors.white.withAlpha(220),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),

            // 2. High-performance Navigation List
            Expanded(
              child: ListView(
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  _buildSectionLabel('INVENTORY & BILLS', theme),
                  _buildDrawerItem(
                    context,
                    icon: Icons.inventory_2_rounded,
                    title: 'Parts & Inventory',
                    isSelected: currentIndex == 2,
                    theme: theme,
                    onTap: () {
                      Navigator.pop(context);
                      onNavigate(2);
                    },
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.shopping_cart_checkout_rounded,
                    title: 'Record Purchase (Stock-In)',
                    iconColor: Colors.teal,
                    theme: theme,
                    onTap: () => _navigatePush(
                      context,
                      const PurchaseEntryScreen(),
                    ),
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.analytics_rounded,
                    title: 'Reports & Analytics',
                    isSelected: currentIndex == 4,
                    iconColor: Colors.deepPurple,
                    theme: theme,
                    onTap: () {
                      Navigator.pop(context);
                      onNavigate(4);
                    },
                  ),

                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 6,
                    ),
                    child: Divider(
                      height: 1,
                      color: colorScheme.outlineVariant.withAlpha(60),
                    ),
                  ),

                  _buildSectionLabel('FINANCES & STAFF', theme),
                  _buildDrawerItem(
                    context,
                    icon: Icons.account_balance_wallet_rounded,
                    title: 'Expenses',
                    iconColor: Colors.orange.shade700,
                    theme: theme,
                    onTap: () => _navigatePush(
                      context,
                      const ExpensesScreen(),
                    ),
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.account_balance_rounded,
                    title: 'Personal Finance',
                    iconColor: Colors.indigo,
                    theme: theme,
                    onTap: () => _navigatePush(
                      context,
                      const PersonalFinanceScreen(),
                    ),
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.badge_rounded,
                    title: 'Staff & Salaries',
                    iconColor: Colors.blueGrey,
                    theme: theme,
                    onTap: () => _navigatePush(
                      context,
                      const EmployeeListScreen(),
                    ),
                  ),

                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 6,
                    ),
                    child: Divider(
                      height: 1,
                      color: colorScheme.outlineVariant.withAlpha(60),
                    ),
                  ),

                  _buildSectionLabel('SYSTEM', theme),
                  _buildDrawerItem(
                    context,
                    icon: Icons.storefront_rounded,
                    title: 'Shop Settings',
                    iconColor: Colors.teal,
                    theme: theme,
                    onTap: () => _navigatePush(
                      context,
                      const ShopSettingsScreen(),
                    ),
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.cloud_sync_rounded,
                    title: 'Backup & Restore',
                    iconColor: Colors.blue,
                    theme: theme,
                    onTap: () => _navigatePush(
                      context,
                      const BackupScreen(),
                    ),
                  ),
                  _buildDrawerItem(
                    context,
                    icon: Icons.logout_rounded,
                    title: 'Sign Out',
                    iconColor: colorScheme.error,
                    theme: theme,
                    onTap: () => _confirmLogout(context, ref),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
