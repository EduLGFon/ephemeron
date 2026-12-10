// Linux startup hardening: database directory fallback and battery errors.
import 'dart:ffi';
import 'dart:io';

import 'package:ephemeron/core/db/database_directory.dart';
import 'package:ephemeron/features/auth/data/google_auth.dart';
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

  test('directory fsync never fails the snapshot path', () async {
    await fsyncBackupDirectory(root);
  });

  test('directory fsync tolerates an unavailable directory', () async {
    // A missing directory fails the native open; the hint is skipped and the
    // snapshot path never throws.
    await fsyncBackupDirectory(Directory('${root.path}/gone'));
  });

  test('directory fsync falls back to a loadable libc candidate', () async {
    final attempted = <String>[];
    await fsyncBackupDirectory(
      root,
      libraryCandidates: const <String>['libephemeron-bogus.so.6', 'libc.so.6'],
      // Real opener throughout: the bogus first name fails inside dlopen
      // and the fallback genuinely loads the host libc.
      libraryOpener: (name) {
        attempted.add(name);
        return DynamicLibrary.open(name);
      },
    );
    expect(attempted, <String>['libephemeron-bogus.so.6', 'libc.so.6']);
    // The fallback candidate really loads and resolves symbols here.
    expect(DynamicLibrary.open('libc.so.6').providesSymbol('openat'), isTrue);
  }, skip: !Platform.isLinux);

  test('directory fsync skips the hint when no libc candidate loads', () async {
    final attempted = <String>[];
    await fsyncBackupDirectory(
      root,
      libraryCandidates: const <String>[
        'libephemeron-nope-a.so',
        'libephemeron-nope-b.so',
      ],
      libraryOpener: (name) {
        attempted.add(name);
        return DynamicLibrary.open(name);
      },
    );
    expect(attempted, <String>[
      'libephemeron-nope-a.so',
      'libephemeron-nope-b.so',
    ]);
  }, skip: !Platform.isLinux);

  test(
    'backup store falls back when platform directories are unavailable',
    () async {
      final store = NativeBackupFileStore(
        resolveBaseDirectory: () => resolveDatabaseDirectory(
          documents: _missing,
          support: _missing,
          systemTemp: root,
        ),
      );
      final file = await store.write(
        prefix: 'ephemeron-backup',
        raw: '{"version":1}',
        at: DateTime.utc(2026, 1, 2),
      );
      expect(
        file.path,
        startsWith(
          '${root.path}${Platform.pathSeparator}ephemeron'
          '${Platform.pathSeparator}backups',
        ),
      );
      expect(await store.listJson(), hasLength(1));
      expect(await store.read(file), '{"version":1}');
    },
  );

  test(
    'windows browser launch keeps the full OAuth URL in one argument',
    () async {
      // Regression: an unquoted `cmd /c start` splits the URL at `&`, so
      // sign-in could never complete. The URL must stay one quoted argv
      // entry, passed through the injectable launcher seam.
      expect(debugDesktopBrowserRun, isNull);
      const url =
          'https://accounts.google.com/o/oauth2/v2/auth?client_id=abc123'
          '&redirect_uri=http://127.0.0.1:8085&response_type=code'
          '&scope=openid+email&state=xyz';
      final args = buildWindowsBrowserArgs(url);
      expect(args, <String>['/c', 'start', '', '"$url"']);
      expect(quoteWindowsCmdArg('a&b|c^d<e>f'), '"a&b|c^d<e>f"');
      expect(quoteWindowsCmdArg('a%b'), '"a%%b"');
    },
  );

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
