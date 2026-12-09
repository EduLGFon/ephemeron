part of '../backup_service.dart';

extension BackupServiceFileOperations on BackupService {
  Future<BackupFile> exportToFile() async {
    final files = _files;
    if (files == null) {
      throw StateError('Local backup files are unavailable on this platform.');
    }
    final raw = encode(await exportJson());
    final file = await files.write(
      prefix: manualBackupPrefix,
      raw: raw,
      at: _now(),
    );
    await recordSuccessfulBackup();
    return file;
  }

  /// Best-effort automatic backup. Failures never escape into app startup
  /// or sync. When [force] is true (manual sync-all) the weekly due check
  /// is skipped and a fresh backup is written; throttled callers
  /// (startup, auto-sync ticks, headless tasks) keep the default.
  Future<bool> runAutomaticBackupIfNeeded({bool force = false}) async {
    final files = _files;
    if (files == null || _automaticBackupRunning) return false;
    _automaticBackupRunning = true;
    try {
      final now = _now();
      if (!force) {
        final last = await lastBackupAt;
        final elapsed = last == null ? null : now.difference(last);
        // A future or equal timestamp means the clock moved backward. Treat it
        // as due instead of suppressing backups indefinitely.
        if (elapsed != null &&
            elapsed > Duration.zero &&
            elapsed <= BackupService.automaticBackupInterval) {
          return false;
        }
      }
      final raw = encode(await exportJson());
      await files.write(prefix: automaticBackupPrefix, raw: raw, at: now);
      // The new backup is already durable. Record it before best-effort
      // cleanup so a rotation failure cannot trigger repeated backups.
      await recordSuccessfulBackup();
      try {
        final automatic = (await files.listJson())
            .where((file) => file.name.startsWith('$automaticBackupPrefix-'))
            .toList();
        for (final old in automatic.skip(automaticBackupRetention)) {
          await files.delete(old);
        }
      } catch (_) {
        // Retention cleanup is secondary to a successful backup.
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _automaticBackupRunning = false;
    }
  }

  Future<List<BackupFile>> localBackups() async {
    final files = _files;
    if (files == null) {
      throw StateError('Local backup files are unavailable on this platform.');
    }
    return files.listJson();
  }

  Future<Map<String, dynamic>> readLocalBackup(BackupFile file) async {
    final files = _files;
    if (files == null) {
      throw StateError('Local backup files are unavailable on this platform.');
    }
    return decode(await files.read(file));
  }

  Future<BackupFile> createPreRestoreSnapshot([
    Map<String, dynamic>? backup,
  ]) async {
    final files = _files;
    if (files == null) {
      throw const BackupSnapshotException(
        'A pre-restore snapshot could not be written on this platform.',
      );
    }
    final raw = encode(backup ?? await exportJson());
    try {
      return await files.write(
        prefix: preRestoreBackupPrefix,
        raw: raw,
        at: _now(),
      );
    } on BackupSnapshotException {
      rethrow;
    } catch (_) {
      throw const BackupSnapshotException(
        'A pre-restore snapshot could not be written. Restore cancelled.',
      );
    }
  }

  Future<void> restoreWithSnapshot(Map<String, dynamic> backup) {
    return restoreWithSnapshotWriter(backup, (current) async {
      await createPreRestoreSnapshot(current);
    });
  }

  /// [writeSnapshot] must finish successfully before any local row is replaced.
  Future<void> restoreWithSnapshotWriter(
    Map<String, dynamic> backup,
    Future<void> Function(Map<String, dynamic> currentBackup) writeSnapshot,
  ) async {
    BackupPreview.fromBackup(backup);
    final current = await exportJson();
    try {
      await writeSnapshot(current);
    } on BackupSnapshotException {
      rethrow;
    } catch (_) {
      throw const BackupSnapshotException(
        'A pre-restore snapshot could not be written. Restore cancelled.',
      );
    }
    await restoreJson(backup);
  }
}
