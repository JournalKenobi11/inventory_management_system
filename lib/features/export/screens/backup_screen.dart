import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/di/providers.dart';
import '../../auth/auth.dart';
import '../../sync/sync.dart';
import '../models/export_models.dart';
import '../providers/export_provider.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _isProcessing = false;
  List<LocalRecoverySource> _recoverySources = const [];

  @override
  void initState() {
    super.initState();
    Future.microtask(_scanLocalRecoverySources);
  }

  Future<void> _scanLocalRecoverySources() async {
    try {
      final activeShopId = ref.read(activeShopIdProvider);
      final sources = await ref
          .read(legacyMigrationServiceProvider)
          .findRecoverableDatabases(excludeShopId: activeShopId);
      if (mounted) {
        setState(() => _recoverySources = sources);
      }
    } catch (_) {
      // Safe no-op if storage path is unavailable.
    }
  }

  Future<void> _handleCloudSyncNow() async {
    setState(() => _isProcessing = true);
    try {
      final result = await ref.read(syncControllerProvider.notifier).syncNow();
      if (!mounted) return;
      _showSnack(
        'Cloud backup complete (uploaded ${result.pushedCount}, downloaded ${result.pulledCount}).',
        color: Colors.green.shade800,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Cloud backup failed: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleRestoreFromCloud() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore All Data from Cloud?'),
        content: const Text(
          'This will upload any unsaved local changes first, then refresh all your customers, parts, invoices, and expenses from your online account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore from Cloud'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isProcessing = true);
    try {
      final result = await ref
          .read(syncControllerProvider.notifier)
          .restoreFromCloud();
      if (!mounted) return;
      _showSnack(
        'Restored ${result.pulledCount} change(s) from the cloud.',
        color: Colors.green.shade800,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Cloud restore failed: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleRecoverFromLocalSource(LocalRecoverySource source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore Previous Workshop Data?'),
        content: Text(
          'Found ${source.recordCount} record(s) in "${source.label}".\n\n'
          'Restoring will replace your current empty/active shop data on this phone with these records and queue them to sync to your account.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore Data'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isProcessing = true);
    try {
      final migration = ref.read(legacyMigrationServiceProvider);
      final tables = await migration.readBackupTablesFromFile(source.path);
      final result = await ref
          .read(backupControllerProvider.notifier)
          .restoreFromTables(tables);

      final syncRepo = ref.read(syncRepositoryProvider);
      for (final entry
          in LegacyMigrationService.syncEntityTypesByBackupTable.entries) {
        final rows = tables[entry.key] ?? const [];
        for (final row in rows) {
          final entityId = (row['id'] ?? row['name'] ?? '').toString();
          if (entityId.isEmpty) continue;
          await syncRepo.enqueueMutation(
            entityType: entry.value,
            entityId: entityId,
            operation: 'upsert',
            payload: row,
          );
        }
      }
      ref.read(syncServiceProvider).scheduleDebouncedSync(
            delay: const Duration(milliseconds: 200),
          );

      if (!mounted) return;
      _showSnack(result.message, color: Colors.green.shade800);
    } catch (e) {
      if (!mounted) return;
      _showSnack('Recovery failed: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleSaveAndShareBackup() async {
    setState(() => _isProcessing = true);
    try {
      final summary = await ref
          .read(backupControllerProvider.notifier)
          .createBackup();

      if (!mounted) return;

      if (summary.filePath != null) {
        await ref
            .read(shareServiceProvider)
            .shareBackupFile(
              File(summary.filePath!),
              subject: 'Workshop Backup (${summary.totalRecords} records)',
            );
      }

      if (!mounted) return;
      _showSnack(
        'Backup saved (${summary.totalRecords} records).',
        color: Colors.green.shade800,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to create backup: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleShareDatabaseFile() async {
    setState(() => _isProcessing = true);
    try {
      final backupFile = await ref
          .read(backupServiceProvider)
          .exportDatabaseFile();

      if (!mounted) return;

      await ref
          .read(shareServiceProvider)
          .shareBackupFile(backupFile, subject: 'Workshop Database File');
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to export database file: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handlePickFileToRestore() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Choose a backup file (.json or .sqlite)',
      type: FileType.any,
    );
    if (picked.isEmpty) return;

    final filePath = picked.first.path;
    if (filePath == null || filePath.isEmpty) {
      if (mounted) {
        _showSnack('Could not read the selected file path.', color: Colors.red);
      }
      return;
    }

    final ext = p.extension(filePath).toLowerCase();
    if (ext != '.json' && ext != '.sqlite' && ext != '.db' && ext != '.bak') {
      if (mounted) {
        _showSnack(
          'Please pick a .json or .sqlite backup file.',
          color: Colors.red,
        );
      }
      return;
    }

    if (!mounted) return;
    await _confirmAndRestoreFile(File(filePath));
  }

  Future<void> _confirmAndRestoreFile(File file) async {
    final fileName = p.basename(file.path);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore from Backup File?'),
        content: Text(
          'Selected file: "$fileName"\n\n'
          'Restoring will replace your current local workshop data with the records inside this file.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore Now'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isProcessing = true);
    try {
      final result = await ref
          .read(backupControllerProvider.notifier)
          .restoreFromFile(file);

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore Successful'),
          content: Text(result.message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to restore file: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleDeleteSavedBackup(LocalBackupFile backup) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Saved Backup?'),
        content: Text(
          'Delete "${backup.fileName}" from this phone? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade700,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await ref
        .read(backupControllerProvider.notifier)
        .deleteSavedBackup(File(backup.path));
    if (mounted) {
      _showSnack('Deleted ${backup.fileName}', color: Colors.grey.shade800);
    }
  }

  Future<void> _handleSeedFakeData() async {
    setState(() => _isProcessing = true);
    try {
      final count = await ref
          .read(backupControllerProvider.notifier)
          .seedExtremeFakeData();
      if (!mounted) return;
      _showSnack(
        'Successfully seeded $count extreme fake records!',
        color: Colors.deepPurple,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to seed fake data: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleDeleteFakeData() async {
    setState(() => _isProcessing = true);
    try {
      final count = await ref
          .read(backupControllerProvider.notifier)
          .deleteFakeData();
      if (!mounted) return;
      _showSnack(
        'Cleanly deleted $count fake records. Real data intact.',
        color: Colors.green.shade800,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to delete fake data: $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _showSnack(String message, {required Color color}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: color),
    );
  }

  String _formatDateTime(DateTime dt) {
    final local = dt.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '${months[local.month - 1]} ${local.day}, ${local.year} • $hour12:$minute $period';
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final syncState = ref.watch(syncControllerProvider).value;
    final savedBackupsAsync = ref.watch(savedBackupsProvider);

    String syncStatusText = 'Your data backs up automatically when online.';
    if (syncState is SyncIdle) {
      final pendingNote = syncState.pendingCount > 0
          ? ' (${syncState.pendingCount} waiting to upload)'
          : '';
      if (syncState.lastSyncAt != null) {
        final parsed = DateTime.tryParse(syncState.lastSyncAt!);
        final formatted =
            parsed != null ? _formatDateTime(parsed) : syncState.lastSyncAt!;
        syncStatusText = 'Last synced: $formatted$pendingNote';
      } else {
        syncStatusText = 'Not synced yet$pendingNote';
      }
    } else if (syncState is SyncOffline) {
      syncStatusText =
          'Offline (${syncState.pendingCount} change(s) saved on phone)';
    } else if (syncState is SyncError) {
      syncStatusText = 'Last sync had an issue (${syncState.pendingCount} pending)';
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Backup & Restore')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: _isProcessing
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Processing backup operation...'),
                      ],
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // 1. Cloud Backup
                      const Text(
                        'Cloud Backup (Automatic)',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.cloud_done_outlined,
                                    color: Colors.blue.shade700,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      syncStatusText,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  FilledButton.icon(
                                    onPressed: _handleCloudSyncNow,
                                    icon: const Icon(Icons.sync, size: 18),
                                    label: const Text('Back Up Now'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _handleRestoreFromCloud,
                                    icon: const Icon(
                                      Icons.cloud_download_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Restore from Cloud'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      // 2. Previous Workshop Data Recovery (if detected)
                      if (_recoverySources.isNotEmpty) ...[
                        const Text(
                          'Recover Previous Workshop Data',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Card(
                          color: Colors.amber.shade50,
                          child: Column(
                            children: _recoverySources.map((src) {
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: Colors.amber.shade200,
                                  child: const Icon(Icons.restore_page_outlined),
                                ),
                                title: Text(src.label),
                                subtitle: Text(
                                  '${src.recordCount} record(s) found on this phone',
                                ),
                                trailing: FilledButton.icon(
                                  onPressed: () =>
                                      _handleRecoverFromLocalSource(src),
                                  icon: const Icon(Icons.restore, size: 18),
                                  label: const Text('Restore'),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      // 3. Phone / WhatsApp File Backup & Restore
                      const Text(
                        'Phone & WhatsApp Backup',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: Column(
                          children: [
                            ListTile(
                              leading: const CircleAvatar(
                                child: Icon(Icons.share_outlined),
                              ),
                              title: const Text('Save & Share Backup File'),
                              subtitle: const Text(
                                'Save a backup copy and send it to WhatsApp, Google Drive, or Files.',
                              ),
                              trailing: FilledButton.tonalIcon(
                                onPressed: _handleSaveAndShareBackup,
                                icon: const Icon(Icons.send_outlined, size: 18),
                                label: const Text('Share'),
                              ),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const CircleAvatar(
                                child: Icon(Icons.folder_open_outlined),
                              ),
                              title: const Text('Choose Backup File to Restore'),
                              subtitle: const Text(
                                'Pick a .json or .sqlite backup file from Downloads, Drive, or WhatsApp.',
                              ),
                              trailing: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.red.shade700,
                                ),
                                onPressed: _handlePickFileToRestore,
                                icon: const Icon(Icons.upload_file, size: 18),
                                label: const Text('Pick File'),
                              ),
                            ),
                            const Divider(height: 1),
                            ListTile(
                              leading: const CircleAvatar(
                                child: Icon(Icons.storage_outlined),
                              ),
                              title: const Text('Export Raw Database (.sqlite)'),
                              subtitle: const Text(
                                'Share the raw database file for technical support or archiving.',
                              ),
                              trailing: OutlinedButton.icon(
                                onPressed: _handleShareDatabaseFile,
                                icon: const Icon(Icons.share, size: 18),
                                label: const Text('Export'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),

                      // 4. Saved Backups on This Phone
                      const Text(
                        'Saved Backups on This Phone',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      savedBackupsAsync.when(
                        loading: () => const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        ),
                        error: (e, _) => Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text('Could not load saved backups: $e'),
                          ),
                        ),
                        data: (backups) {
                          if (backups.isEmpty) {
                            return const Card(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: Text(
                                  'No local backup files saved yet. Tap "Save & Share Backup File" above to create one.',
                                  style: TextStyle(color: Colors.black54),
                                ),
                              ),
                            );
                          }
                          return Card(
                            child: Column(
                              children: [
                                for (var i = 0; i < backups.length; i++) ...[
                                  if (i > 0) const Divider(height: 1),
                                  ListTile(
                                    leading: const CircleAvatar(
                                      child: Icon(Icons.history),
                                    ),
                                    title: Text(
                                      _formatDateTime(backups[i].createdAt),
                                    ),
                                    subtitle: Text(
                                      '${backups[i].totalRecords} records • ${_formatBytes(backups[i].fileSizeBytes)}',
                                    ),
                                    trailing: Wrap(
                                      spacing: 4,
                                      children: [
                                        IconButton(
                                          tooltip: 'Share',
                                          icon: const Icon(Icons.share_outlined),
                                          onPressed: () {
                                            ref
                                                .read(shareServiceProvider)
                                                .shareBackupFile(
                                                  File(backups[i].path),
                                                );
                                          },
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              _confirmAndRestoreFile(
                                                File(backups[i].path),
                                              ),
                                          child: const Text('Restore'),
                                        ),
                                        IconButton(
                                          tooltip: 'Delete',
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            color: Colors.red,
                                          ),
                                          onPressed: () =>
                                              _handleDeleteSavedBackup(
                                                backups[i],
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 24),

                      // 5. QA & Stress Testing
                      const Text(
                        'QA & Stress Testing (Tracked Fake Data)',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.deepPurple,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Populate the app with extreme long names, huge currency values, and large quantities (all prefixed with [FAKE] and ID fake_*) to stress-test UI formatting and overflow boundaries. Delete whenever satisfied.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  FilledButton.tonalIcon(
                                    icon: const Icon(Icons.playlist_add_rounded),
                                    label: const Text('Fill Extreme Fake Data'),
                                    onPressed: _handleSeedFakeData,
                                  ),
                                  OutlinedButton.icon(
                                    icon: const Icon(
                                      Icons.delete_sweep_rounded,
                                      color: Colors.red,
                                    ),
                                    label: const Text(
                                      'Delete All Fake Data',
                                      style: TextStyle(color: Colors.red),
                                    ),
                                    onPressed: _handleDeleteFakeData,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
