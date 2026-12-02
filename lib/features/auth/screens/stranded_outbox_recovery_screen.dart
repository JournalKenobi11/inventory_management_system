import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../sync/sync.dart';
import '../providers/auth_provider.dart';

class StrandedOutboxRecoveryScreen extends ConsumerStatefulWidget {
  final int unsyncedCount;

  const StrandedOutboxRecoveryScreen({
    super.key,
    required this.unsyncedCount,
  });

  @override
  ConsumerState<StrandedOutboxRecoveryScreen> createState() =>
      _StrandedOutboxRecoveryScreenState();
}

class _StrandedOutboxRecoveryScreenState
    extends ConsumerState<StrandedOutboxRecoveryScreen> {
  bool _exported = false;
  bool _busy = false;
  String? _statusMessage;

  Future<void> _exportUnsynced() async {
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final json =
          await ref.read(syncRepositoryProvider).exportUnsyncedOutboxJson();
      final dir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
      final file = File(p.join(dir.path, 'unsynced_outbox_$ts.json'));
      await file.writeAsString(json);
      if (mounted) {
        setState(() {
          _exported = true;
          _statusMessage = 'Exported unsynced outbox to ${file.path}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _statusMessage = 'Export failed: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _finishLogout() async {
    await ref.read(authStateProvider.notifier).logout();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Device Session Replaced')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  Icons.phonelink_erase_rounded,
                  size: 56,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  'Signed in on another device',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                Text(
                  'This device has ${widget.unsyncedCount} unsynced local change(s) in the outbox. '
                  'Your local database has been preserved in read-only recovery mode.\n\n'
                  'Please export your unsynced data (JSON) before signing out.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                if (_statusMessage != null) ...[
                  Text(
                    _statusMessage!,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton.icon(
                  onPressed: _busy ? null : _exportUnsynced,
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('Export Unsynced Data (JSON)'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: (_busy || !_exported) ? null : _finishLogout,
                  child: const Text('Clear Session & Return to Login'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
