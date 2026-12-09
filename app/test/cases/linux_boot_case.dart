// Linux startup hardening: database directory fallback and battery errors.
import 'dart:io';

import 'package:ephemeron/core/db/database_directory.dart';
import 'package:ephemeron/core/power/power_saving_manager.dart';
import 'package:ephemeron/features/settings/data/backup_service/directory_fsync_io.dart';
import 'package:ephemeron/features/settings/data/backup_service/file_store_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

late Directory root;

Future<Directory> _missing() async =>
    throw const FileSystemException('XDG documents directory unavailable');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    root = Directory.systemTemp.createTempSync('ephem-linux-boot-');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/battery'),
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('ephemeron/system'),
          null,
        );
  });

  test('uses documents directory when available', () async {
    final documents = Directory('${root.path}/documents');
    final resolved = await resolveDatabaseDirectory(
      documents: () async => documents,
      support: _missing,
      systemTemp: root,
    );
    expect(resolved.path, documents.path);
    expect(documents.existsSync(), isTrue);
  });

  test('falls back to support directory', () async {
    final support = Directory('${root.path}/support');
    final resolved = await resolveDatabaseDirectory(
      documents: _missing,
      support: () async => support,
      systemTemp: root,
    );
    expect(resolved.path, support.path);
    expect(support.existsSync(), isTrue);
  });

  test('falls back to systemTemp/ephemeron when both providers fail', () async {
    final resolved = await resolveDatabaseDirectory(
      documents: _missing,
      support: _missing,
      systemTemp: root,
    );
    expect(resolved.path, '${root.path}${Platform.pathSeparator}ephemeron');
    expect(resolved.existsSync(), isTrue);
  });

  test('returns a writable directory that is ready for the database', () async {
    final resolved = await resolveDatabaseDirectory(
      documents: _missing,
      support: _missing,
      systemTemp: root,
    );
    final file = File('${resolved.path}/probe.sqlite');
    await file.writeAsString('ok');
    expect(await file.readAsString(), 'ok');
    expect(
      resolved.listSync().where((e) => e.path.endsWith('.ephemeron-writable')),
      isEmpty,
    );
  });

  test('backup file store writes under an explicit base directory', () async {
    final store = NativeBackupFileStore(directory: root);
    final file = await store.write(
      prefix: 'ephemeron-backup',
      raw: '{"version":1}',
      at: DateTime.utc(2026, 1, 2),
    );
    expect(file.name, startsWith('ephemeron-backup-'));
    expect(file.name, endsWith('.json'));
    final listed = await store.listJson();
    expect(listed.map((f) => f.name), contains(file.name));
    expect(await store.read(file), '{"version":1}');
    await store.delete(file);
    expect(await store.listJson(), isEmpty);
  });

  test('directory fsync never throws without libc', () async {
    await fsyncBackupDirectory(root);
  });

  test('battery dbus failure does not escape isLowBattery', () async {
    const channel = MethodChannel('dev.fluttercommunity.plus/battery');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: 'DBusError', message: 'no UPower');
        });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    expect(await PowerSavingManager.instance.isLowBattery, isFalse);
  });
}
