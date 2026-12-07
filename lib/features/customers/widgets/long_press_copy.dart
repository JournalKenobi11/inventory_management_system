import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Wraps [child] so a long-press copies [valueToCopy] to the clipboard and
/// shows a brief confirmation snackbar, without intercepting normal taps.
class LongPressCopy extends StatelessWidget {
  final String valueToCopy;
  final String label;
  final Widget child;

  const LongPressCopy({
    super.key,
    required this.valueToCopy,
    required this.label,
    required this.child,
  });

  static Future<void> copy(
    BuildContext context, {
    required String valueToCopy,
    required String label,
  }) async {
    final trimmed = valueToCopy.trim();
    if (trimmed.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: trimmed));
    await HapticFeedback.selectionClick();
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text('Copied $label: $trimmed'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => copy(
        context,
        valueToCopy: valueToCopy,
        label: label,
      ),
      child: child,
    );
  }
}
