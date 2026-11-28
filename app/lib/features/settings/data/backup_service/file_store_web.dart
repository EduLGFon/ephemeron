import 'backup_file_store.dart';

// Browsers have no application documents directory. The web settings section
// uses file_picker bytes for export, import, and pre-restore snapshots.
BackupFileStore? createBackupFileStore() => null;
