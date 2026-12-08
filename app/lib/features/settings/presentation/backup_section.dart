// Backup export and restore controls for the settings screen.
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../sync/data/cloud_storage_sync.dart' show CloudBackupEntry;
import '../application/cloud_restore_providers.dart';
import '../application/settings_providers.dart';
import '../data/backup_service.dart';
import '../data/backup_service/backup_file_store.dart';
import 'backup_section_web.dart' as web;

class BackupSection extends ConsumerStatefulWidget {
  const BackupSection({super.key});

  @override
  ConsumerState<BackupSection> createState() => _BackupSectionState();
}

class _BackupSectionState extends ConsumerState<BackupSection> {
  List<BackupFile> _files = [];
  // One gate for every backup operation: local export/restore and cloud
  // restore must never overlap and replace each other's data.
  bool _busy = false;
  bool _cloudLoading = true;
  CloudBackupListing? _cloud;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      _refreshFiles();
      _loadCloud();
    }
  }

  Future<void> _loadCloud() async {
    try {
      final listing = await ref.read(cloudRestoreServiceProvider).listLatest();
      if (mounted) {
        setState(() {
          _cloud = listing;
          _cloudLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _cloud = const CloudBackupListing(
            problem: CloudRestoreProblem.failed,
          );
          _cloudLoading = false;
        });
      }
    }
  }

  Future<void> _refreshFiles() async {
    try {
      final files = await ref.read(backupServiceProvider).localBackups();
      if (mounted) setState(() => _files = files);
    } catch (_) {
      // Storage unavailable: section stays empty.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const web.BackupSectionWeb();
    final strings = AppLocalizations.of(context);
    final lastBackup = ref.watch(lastBackupAtProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton(
            key: const ValueKey('backup-export'),
            onPressed: _busy ? null : _export,
            child: Text(strings.backupExport),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('Last backup: ${web.backupAgeLabel(lastBackup.value)}'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(strings.backupNote),
        ),
        for (final file in _files)
          ListTile(
            title: Text(file.name),
            trailing: TextButton(
              key: ValueKey('local-backup-restore-${file.name}'),
              onPressed: _busy ? null : () => _confirmRestore(file),
              child: Text(strings.backupRestore),
            ),
          ),
        const SizedBox(height: 16),
        _cloudBackupSection(strings),
      ],
    );
  }

  Widget _cloudBackupSection(AppLocalizations strings) {
    final listing = _cloud;
    return Column(
      key: const ValueKey('cloud-backups-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            'Cloud backups',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (_cloudLoading)
          const Padding(
            key: ValueKey('cloud-backups-loading'),
            padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text('Loading cloud backups...'),
          )
        else if (listing == null || !listing.canRestore)
          Padding(
            key: const ValueKey('cloud-backups-empty'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              cloudRestoreMessage(
                listing?.problem ?? CloudRestoreProblem.failed,
              ),
            ),
          )
        else
          ListTile(
            key: const ValueKey('cloud-backup-latest'),
            title: Text(
              '${cloudProviderLabel(listing.latest!.provider)}: ${listing.latest!.name}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(_cloudBackupMeta(listing.latest!)),
            trailing: TextButton(
              key: const ValueKey('cloud-backup-restore'),
              onPressed: _busy ? null : _confirmCloudRestore,
              child: Text(strings.backupRestore),
            ),
          ),
      ],
    );
  }

  String _cloudBackupMeta(CloudBackupEntry entry) {
    final date = entry.modifiedUtc == null
        ? 'unknown date'
        : DateFormat('yyyy-MM-dd HH:mm').format(
            DateTime.fromMillisecondsSinceEpoch(entry.modifiedUtc!).toLocal(),
          );
    final size = entry.size == null ? 'unknown size' : _sizeLabel(entry.size!);
    return '$date - $size';
  }

  String _sizeLabel(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  Future<void> _confirmCloudRestore() async {
    final listing = _cloud;
    if (_busy || listing == null || !listing.canRestore) return;
    setState(() => _busy = true);
    try {
      final service = ref.read(cloudRestoreServiceProvider);
      final download = await service.downloadLatest();
      if (!mounted) return;
      final preview = BackupPreview.fromBackup(download.json);
      final confirmed = await web.showBackupPreviewDialog(context, preview);
      if (confirmed != true || !mounted) return;
      await service.restore(download);
      ref.invalidate(lastBackupAtProvider);
      await _refreshFiles();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            key: ValueKey('cloud-restore-done'),
            content: Text('Cloud backup restored.'),
          ),
        );
      }
    } on CloudRestoreException catch (e) {
      _showCloudError(cloudRestoreMessage(e.problem));
    } on BackupFormatException {
      _showCloudError(cloudRestoreMessage(CloudRestoreProblem.invalid));
    } catch (_) {
      _showCloudError(cloudRestoreMessage(CloudRestoreProblem.failed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showCloudError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        key: const ValueKey('cloud-restore-error'),
        content: Text(message),
      ),
    );
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await ref.read(backupServiceProvider).exportToFile();
      ref.invalidate(lastBackupAtProvider);
      await _refreshFiles();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).backupExported(file.name),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).backupExportFailed),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmRestore(BackupFile file) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final service = ref.read(backupServiceProvider);
      final backup = await service.readLocalBackup(file);
      final preview = BackupPreview.fromBackup(backup);
      if (!mounted) return;
      final confirmed = await web.showBackupPreviewDialog(context, preview);
      if (confirmed != true || !mounted) return;
      await service.restoreWithSnapshot(backup);
      ref.invalidate(lastBackupAtProvider);
      await _refreshFiles();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).backupRestored)),
        );
      }
    } on BackupFormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } on BackupSnapshotException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Backup restore failed.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
