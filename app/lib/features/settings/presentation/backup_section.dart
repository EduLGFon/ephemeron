// Backup export and restore controls for the settings screen.
import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) _refreshFiles();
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
              onPressed: _busy ? null : () => _confirmRestore(file),
              child: Text(strings.backupRestore),
            ),
          ),
      ],
    );
  }

  Future<void> _export() async {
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
