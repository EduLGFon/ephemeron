import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// A platform directory lookup that may fail on headless hosts.
typedef DirectoryLookup = Future<Directory> Function();

/// Resolves a writable directory for the local database.
///
/// Headless Linux hosts often have no XDG documents directory, so
/// [getApplicationDocumentsDirectory] throws
/// `MissingPlatformDirectoryException`. Fall back to the support directory and
/// then to `<systemTemp>/ephemeron`. The chosen directory is created and probe
/// written before it is returned so a later database open cannot fail on a
/// missing or unwritable path.
Future<Directory> resolveDatabaseDirectory({
  DirectoryLookup documents = getApplicationDocumentsDirectory,
  DirectoryLookup support = getApplicationSupportDirectory,
  Directory? systemTemp,
}) async {
  for (final lookup in <DirectoryLookup>[documents, support]) {
    try {
      return await _prepare(await lookup());
    } catch (_) {
      // This directory is unavailable; try the next candidate.
    }
  }
  final temp = systemTemp ?? Directory.systemTemp;
  return _prepare(Directory('${temp.path}${Platform.pathSeparator}ephemeron'));
}

Future<Directory> _prepare(Directory directory) async {
  await directory.create(recursive: true);
  final probe = File(
    '${directory.path}${Platform.pathSeparator}.ephemeron-writable',
  );
  await probe.writeAsString('');
  await probe.delete();
  return directory;
}
