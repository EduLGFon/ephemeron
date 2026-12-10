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

/// Opens libc for directory fsync. Android links `libc.so`; glibc hosts
/// expose `libc.so.6`, while musl/nix/snap hosts may only provide `libc.so`.
/// Returns null when no candidate loads so the caller skips the hint.
/// [open] is an injectable loader seam (defaults to [DynamicLibrary.open])
/// so tests can cover the candidate fallback without a real linker.
DynamicLibrary? _openLibc(
  DynamicLibrary Function(String name) open, {
  List<String>? candidates,
}) {
  if (Platform.isAndroid) {
    try {
      return open('libc.so');
    } catch (_) {
      return null;
    }
  }
  final names = candidates ?? const <String>['libc.so.6', 'libc.so'];
  for (final name in names) {
    try {
      return open(name);
    } catch (_) {
      continue;
    }
  }
  return null;
}

/// Best-effort directory durability after renaming a pre-restore snapshot.
/// Dart's IO API can flush file contents but cannot fsync a directory. Linux
/// and Android expose openat/fsync through libc; other IO targets skip it.
/// [libraryOpener] and [libraryCandidates] are injectable loader seams
/// (defaulting to [DynamicLibrary.open] and the platform candidates) so
/// tests can cover the candidate fallback with a bogus first entry plus a
/// genuinely loadable real libc name.
Future<void> fsyncBackupDirectory(
  Directory directory, {
  DynamicLibrary Function(String name)? libraryOpener,
  List<String>? libraryCandidates,
}) async {
  if (!Platform.isLinux && !Platform.isAndroid) return;
  try {
    final lib = _openLibc(
      libraryOpener ?? DynamicLibrary.open,
      candidates: libraryCandidates,
    );
    if (lib == null) return;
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
