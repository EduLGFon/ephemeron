part of '../backup_service.dart';

class BackupPreview {
  const BackupPreview({
    required this.version,
    required this.exportedAt,
    required this.tableRowCounts,
  });

  factory BackupPreview.fromBackup(Map<String, dynamic> backup) {
    final rows = BackupService._validatedRows(backup);
    final exported = backup['exportedAt'];
    return BackupPreview(
      version: backup['version'] as int,
      exportedAt: exported is int
          ? DateTime.fromMillisecondsSinceEpoch(exported, isUtc: true)
          : null,
      tableRowCounts: Map.unmodifiable({
        for (final entry in rows.entries) entry.key: entry.value.length,
      }),
    );
  }

  final int version;
  final DateTime? exportedAt;
  final Map<String, int> tableRowCounts;

  int get totalRows =>
      tableRowCounts.values.fold(0, (total, count) => total + count);
}
