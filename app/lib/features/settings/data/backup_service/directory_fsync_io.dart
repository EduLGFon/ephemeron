import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

typedef _OpenAtNative = Int32 Function(Int32, Pointer<Uint8>, Int32, Int32);
typedef _OpenAtDart = int Function(int, Pointer<Uint8>, int, int);
typedef _FsyncNative = Int32 Function(Int32);
typedef _FsyncDart = int Function(int);
typedef _CloseNative = Int32 Function(Int32);
typedef _CloseDart = int Function(int);
typedef _MallocNative = Pointer<Void> Function(IntPtr);
typedef _MallocDart = Pointer<Void> Function(int);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);

/// Best-effort directory durability after renaming a pre-restore snapshot.
/// Dart's IO API can flush file contents but cannot fsync a directory. Linux
/// and Android expose openat/fsync through libc; other IO targets skip it.
Future<void> fsyncBackupDirectory(Directory directory) async {
  if (!Platform.isLinux && !Platform.isAndroid) return;
  try {
    final lib = DynamicLibrary.open(
      Platform.isAndroid ? 'libc.so' : 'libc.so.6',
    );
    final openAt = lib.lookupFunction<_OpenAtNative, _OpenAtDart>('openat');
    final fsync = lib.lookupFunction<_FsyncNative, _FsyncDart>('fsync');
    final close = lib.lookupFunction<_CloseNative, _CloseDart>('close');
    final malloc = lib.lookupFunction<_MallocNative, _MallocDart>('malloc');
    final free = lib.lookupFunction<_FreeNative, _FreeDart>('free');
    final encoded = utf8.encode(directory.absolute.path);
    final path = malloc(encoded.length + 1).cast<Uint8>();
    if (path.address == 0) return;
    try {
      final bytes = path.asTypedList(encoded.length + 1);
      bytes.setRange(0, encoded.length, encoded);
      bytes[encoded.length] = 0;
      // AT_FDCWD, O_RDONLY. The mode argument is ignored without O_CREAT.
      final descriptor = openAt(-100, path, 0, 0);
      if (descriptor < 0) return;
      try {
        fsync(descriptor);
      } finally {
        close(descriptor);
      }
    } finally {
      free(path.cast());
    }
  } catch (_) {
    // Durability hints must not make an otherwise successful snapshot fail.
  }
}
