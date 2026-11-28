// Platform-neutral local backup file contract. Native implementations use the
// application documents directory; web exports use file_picker directly.
abstract interface class BackupFileStore {
  Future<BackupFile> write({
    required String prefix,
    required String raw,
    required DateTime at,
  });

  /// Newest file first. Implementations must break timestamp ties by path.
  Future<List<BackupFile>> listJson();

  Future<String> read(BackupFile file);
  Future<void> delete(BackupFile file);
}

class BackupFile {
  const BackupFile({
    required this.path,
    required this.name,
    required this.modifiedAt,
  });

  final String path;
  final String name;
  final DateTime modifiedAt;
}

const manualBackupPrefix = 'ephemeron-backup';
const automaticBackupPrefix = 'ephemeron-auto';
const preRestoreBackupPrefix = 'ephemeron-pre-restore';
const automaticBackupRetention = 5;

String backupFileName(String prefix, DateTime at) {
  final stamp = at.toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  return '$prefix-$stamp.json';
}
