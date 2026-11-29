// Web backup controls and the shared restore-preview dialog.
import 'dart:convert';
import 'dart:typed_data';

import 'package:ephemeron/l10n/src/app_localizations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../application/settings_providers.dart';
import '../data/backup_service.dart';
import '../data/backup_service/backup_file_store.dart';

String backupAgeLabel(DateTime? last, {DateTime? now}) {
  if (last == null) return 'Never';
  final days = (now ?? DateTime.now()).difference(last.toLocal()).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 30) return '$days days ago';
  if (days < 365) return '${(days / 30).floor()} months ago';
  return '${(days / 365).floor()} years ago';
}

Future<bool> showBackupPreviewDialog(
  BuildContext context,
  BackupPreview preview,
) async {
  final strings = AppLocalizations.of(context);
  final exported = preview.exportedAt;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(strings.backupRestoreTitle),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  exported == null
                      ? 'Exported: Not recorded'
                      : 'Exported: ${DateFormat('yyyy-MM-dd HH:mm').format(exported.toLocal())}',
                ),
                Text('Backup version: ${preview.version}'),
                Text('Rows: ${preview.totalRows}'),
                const SizedBox(height: 8),
                for (final entry in preview.tableRowCounts.entries)
                  Text('${entry.key}: ${entry.value}'),
                const SizedBox(height: 12),
                Text(
                  strings.backupRestoreBody,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 8),
                const Text(
                  'A snapshot of current data will be saved before anything is replaced.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(strings.backupCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(strings.backupRestore),
            ),
          ],
        ),
      ) ??
      false;
}

class BackupSectionWeb extends ConsumerStatefulWidget {
  const BackupSectionWeb({super.key});

  @override
  ConsumerState<BackupSectionWeb> createState() => _BackupSectionWebState();
}

class _BackupSectionWebState extends ConsumerState<BackupSectionWeb> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context);
    final lastBackup = ref.watch(lastBackupAtProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton(
            onPressed: _busy ? null : _export,
            child: Text(strings.backupExport),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : _import,
            child: const Text('Import backup'),
          ),
          const SizedBox(height: 8),
          Text('Last backup: ${backupAgeLabel(lastBackup.value)}'),
          const SizedBox(height: 4),
          const Text(
            'Backups download to a location you choose. Attachment files are not included, only their index.',
          ),
        ],
      ),
    );
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final service = ref.read(backupServiceProvider);
      final raw = service.encode(await service.exportJson());
      final name = backupFileName(manualBackupPrefix, DateTime.now());
      // A returned URI is a definitive saved path. The default browser
      // download returns null for both completion and cancellation, so that
      // case requires explicit user confirmation before advancing metadata.
      final savedPath = await FilePicker.saveFile(
        fileName: name,
        bytes: Uint8List.fromList(utf8.encode(raw)),
        mimeType: 'application/json',
      );
      if (savedPath == null) {
        final confirmed = await _confirmDownload(
          title: 'Backup download',
          message: 'A backup download has been triggered. Confirm only after your browser saved it.',
          confirmLabel: 'Backup saved',
        );
        if (!confirmed || !mounted) return;
      }
      await service.recordSuccessfulBackup();
      ref.invalidate(lastBackupAtProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).backupExported(name)),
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

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (file == null || !mounted) return;
      final service = ref.read(backupServiceProvider);
      final Uint8List? bytes;
      try {
        bytes = await file.readAsBytes();
      } on TypeError {
        throw BackupFormatException('The selected backup could not be read.');
      }
      final backup = service.decodeBytes(bytes);
      final preview = BackupPreview.fromBackup(backup);
      if (!mounted) return;
      if (!await showBackupPreviewDialog(context, preview) || !mounted) return;
      await service.restoreWithSnapshotWriter(
        backup,
        (current) => _saveSnapshotAndConfirm(service, current),
      );
      ref.invalidate(lastBackupAtProvider);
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
        ).showSnackBar(const SnackBar(content: Text('Backup import failed.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmDownload({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(AppLocalizations.of(context).backupCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(confirmLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _saveSnapshotAndConfirm(
    BackupService service,
    Map<String, dynamic> current,
  ) async {
    final name = backupFileName(preRestoreBackupPrefix, DateTime.now());
    await FilePicker.saveFile(
      fileName: name,
      bytes: Uint8List.fromList(utf8.encode(service.encode(current))),
      mimeType: 'application/json',
    );
    if (!mounted) {
      throw const BackupSnapshotException('Restore cancelled.');
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pre-restore snapshot'),
        content: const Text(
          'A snapshot download has been triggered. Confirm only after your browser saved it. Restore cannot continue without this snapshot.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(AppLocalizations.of(context).backupCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Snapshot saved, restore'),
          ),
        ],
      ),
    );
    if (saved != true) {
      throw const BackupSnapshotException(
        'Snapshot download was not confirmed. Restore cancelled.',
      );
    }
  }
}
