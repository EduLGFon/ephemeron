import 'dart:io';

import '../../../../core/db/database_directory.dart';

import 'backup_file_store.dart';
import 'directory_fsync_io.dart';

BackupFileStore? createBackupFileStore() => NativeBackupFileStore();

class NativeBackupFileStore implements BackupFileStore {
  NativeBackupFileStore({
    this.directory,
    Future<void> Function(Directory directory)? syncDirectory,
    Future<Directory> Function()? resolveBaseDirectory,
  }) : _syncDirectory = syncDirectory ?? fsyncBackupDirectory,
       _resolveBaseDirectory = resolveBaseDirectory ?? resolveDatabaseDirectory;

  final Directory? directory;
  final Future<void> Function(Directory directory) _syncDirectory;

  /// Test seam for the default base directory. Production resolves the
  /// platform database directory; tests inject failing lookups to cover the
  /// fallback base without touching path_provider.
  final Future<Directory> Function() _resolveBaseDirectory;

  Future<Directory> _backupDirectory() async {
    final base = directory ?? await _resolveBaseDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}backups');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<BackupFile> write({
    required String prefix,
    required String raw,
    required DateTime at,
  }) async {
    final dir = await _backupDirectory();
    final name = backupFileName(prefix, at);
    final sep = Platform.pathSeparator;
    var file = File('${dir.path}$sep$name');
    // Preserve every backup even when a clock has not advanced between writes.
    for (var suffix = 1; await file.exists(); suffix++) {
      file = File(
        '${dir.path}$sep${name.substring(0, name.length - 5)}-$suffix.json',
      );
    }
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(raw, flush: true);
    await temporary.rename(file.path);
    if (prefix == preRestoreBackupPrefix) {
      try {
        await _syncDirectory(dir);
      } catch (_) {
        // The snapshot file exists; directory fsync is a durability hint.
      }
    }
    return _describe(file);
  }

  @override
  Future<List<BackupFile>> listJson() async {
    final dir = await _backupDirectory();
    final files = <BackupFile>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      files.add(await _describe(entity));
    }
    files.sort((a, b) {
      final byTime = b.modifiedAt.compareTo(a.modifiedAt);
      return byTime != 0 ? byTime : b.path.compareTo(a.path);
    });
    return files;
  }

  @override
  Future<String> read(BackupFile file) => File(file.path).readAsString();

  @override
  Future<void> delete(BackupFile file) => File(file.path).delete();

  Future<BackupFile> _describe(File file) async {
    final stat = await file.stat();
    return BackupFile(
      path: file.path,
      name: file.uri.pathSegments.last,
      modifiedAt: stat.modified,
    );
  }
}
