import 'package:flutter/material.dart';

class FeatureGatedWidget extends StatelessWidget {
  final bool isUnlocked;
  final String lockedMessage;
  final VoidCallback? onUpgradeTap;
  final Widget child;

  const FeatureGatedWidget({
    super.key,
    required this.isUnlocked,
    required this.child,
    this.lockedMessage = 'Upgrade to Pro to unlock this feature.',
    this.onUpgradeTap,
  });

  @override
  Widget build(BuildContext context) {
    if (isUnlocked) return child;

    return Stack(
      children: [
        IgnorePointer(
          child: Opacity(opacity: 0.45, child: child),
        ),
        Positioned.fill(
          child: Center(
            child: Card(
              margin: const EdgeInsets.all(24),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 40,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      lockedMessage,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    if (onUpgradeTap != null) ...[
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: onUpgradeTap,
                        icon: const Icon(Icons.workspace_premium_outlined),
                        label: const Text('Manage Access'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
