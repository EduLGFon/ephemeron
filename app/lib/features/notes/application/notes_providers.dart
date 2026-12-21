// Riverpod providers for notes. UI reads only from Drift streams.
import 'package:flutter/foundation.dart' show kIsWeb;

import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/db/db_provider.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/note_repository.dart';
import '../../../features/auth/application/auth_providers.dart';
import '../../../features/settings/application/settings_providers.dart';
import '../../../features/settings/data/settings_repository.dart';
import '../../../features/sync/data/microsoft_graph_client.dart';
import '../../../features/sync/data/microsoft_notes_sync.dart';
import '../../../features/sync/data/sync_lease.dart';
import '../presentation/notes_strings.dart';

final noteRepositoryProvider = Provider<NoteRepository>((ref) {
  return NoteRepository(ref.watch(appDatabaseProvider));
});

final foldersProvider = StreamProvider.family<List<Folder>, String?>((
  ref,
  parentId,
) {
  return ref.watch(noteRepositoryProvider).watchChildFolders(parentId);
});

final allFoldersProvider = StreamProvider<List<Folder>>((ref) {
  return ref.watch(noteRepositoryProvider).watchAllFolders();
});

final folderNotesProvider = StreamProvider.family<List<Note>, String?>((
  ref,
  folderId,
) {
  return ref.watch(noteRepositoryProvider).watchNotesInFolder(folderId);
});

final noteTrashProvider = StreamProvider<List<Note>>((ref) {
  return ref.watch(noteRepositoryProvider).watchTrash();
});

/// Attachment rows for one note; the editor section rebuilds when a file is
/// added or removed without reloading the note itself.
final noteAttachmentsProvider = StreamProvider.family<List<Attachment>, String>(
  (ref, noteId) {
    return ref.watch(noteRepositoryProvider).watchAttachments(noteId);
  },
);

/// Native attachment store path. Null on web or when the platform directory
/// is unavailable. Overridable in tests to avoid platform I/O.
final attachmentStoreProvider = FutureProvider<String?>((ref) async {
  if (kIsWeb) return null;
  try {
    final docs = await getApplicationDocumentsDirectory();
    return '${docs.path}/notes_attachments';
  } catch (_) {
    return null;
  }
});

/// Notes linked to one event; reactive so event details update after the
/// note editor closes.
final eventNotesProvider = StreamProvider.family<List<Note>, String>((
  ref,
  eventId,
) {
  return ref.watch(noteRepositoryProvider).watchNotesForEvent(eventId);
});

/// Null means the top level (unfiled notes).
final selectedFolderProvider = NotifierProvider<SelectedFolder, String?>(
  SelectedFolder.new,
);

/// Opt-in OneNote sync flag, mirrored from settings for UI convenience.
final onenoteSyncEnabledProvider = FutureProvider<bool>((ref) async {
  final repo = await ref.watch(settingsRepositoryProvider.future);
  return repo.onenoteSyncEnabled;
});

/// Whether OneNote sync may run: opt-in enabled and a Microsoft account is
/// signed in.
bool oneNoteSyncAllowed(SettingsRepository settings, List<String> accounts) =>
    settings.onenoteSyncEnabled && accounts.isNotEmpty;

Locale _appLocale(SettingsRepository settings) {
  final code = settings.localeCode;
  if (code == 'system' || code.isEmpty) {
    return WidgetsBinding.instance.platformDispatcher.locale;
  }
  return Locale(code);
}

final oneNoteSyncStatusProvider = StateProvider<String?>((ref) => null);

class OneNoteSyncController {
  OneNoteSyncController(this.ref, {this.onSync});

  final Ref? ref;
  final Future<void> Function()? onSync;
  Timer? _timer;
  Timer? _quietTimer;
  bool _syncing = false;
  bool _quiet = false;
  bool _pendingWhileQuiet = false;
  int scheduleCallCount = 0;

  bool get isSyncing => _syncing;

  void schedule() {
    if (_syncing) return;
    if (_quiet) {
      // Do not drop writes that arrive during the post-sync quiet window.
      // Schedule one delayed sync after the window instead of dropping them.
      if (!_pendingWhileQuiet) {
        _pendingWhileQuiet = true;
        scheduleCallCount++;
        _quietTimer?.cancel();
        _quietTimer = Timer(const Duration(seconds: 1), () {
          _quiet = false;
          if (_pendingWhileQuiet) {
            _pendingWhileQuiet = false;
            unawaited(syncNow());
          }
        });
      }
      return;
    }
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), () {
      unawaited(syncNow());
    });
    scheduleCallCount++;
  }

  Future<void> syncNow() async {
    if (_syncing) return;
    SyncLease? lease;
    if (ref != null) {
      final db = ref!.read(appDatabaseProvider);
      lease = SyncLease(db);
      if (!await lease.tryAcquire('onenote')) return;
    }
    _syncing = true;
    _quiet = true;
    _pendingWhileQuiet = false;
    _timer?.cancel();
    _quietTimer?.cancel();
    try {
      if (onSync != null) {
        await onSync!();
        return;
      }
      final settings = await ref!.read(settingsRepositoryProvider.future);
      final strings = NotesStrings(_appLocale(settings));
      final msAuth = ref!.read(microsoftAuthProvider);
      await msAuth.restore();
      final accounts = msAuth.accounts;
      if (!oneNoteSyncAllowed(settings, accounts)) {
        if (!settings.onenoteSyncEnabled) {
          ref!.read(oneNoteSyncStatusProvider.notifier).state =
              strings.oneNoteSyncOff;
        } else {
          ref!.read(oneNoteSyncStatusProvider.notifier).state =
              strings.oneNoteSignInRequired;
        }
        return;
      }
      ref!.read(oneNoteSyncStatusProvider.notifier).state =
          strings.oneNoteSyncing;
      var hadDeleteFailure = false;
      for (final acct in accounts) {
        await msAuth.setActiveAccount(acct);
        final client = HttpMicrosoftGraphClient(
          accessToken: () => msAuth.accessTokenFor(acct),
        );
        final db = ref!.read(appDatabaseProvider);
        final res = await OneNoteSyncEngine.syncAccount(
          db,
          client,
          acct,
          enabled: true,
        );
        if (res.authFailure) {
          ref!.read(oneNoteSyncStatusProvider.notifier).state =
              strings.oneNoteAuthRequired;
          return;
        }
        if (res.deleteFailures > 0) hadDeleteFailure = true;
      }
      ref!.read(oneNoteSyncStatusProvider.notifier).state = hadDeleteFailure
          ? strings.oneNoteSyncError
          : strings.oneNoteSynced;
    } catch (_) {
      if (ref != null) {
        try {
          final settings = await ref!.read(settingsRepositoryProvider.future);
          ref!.read(oneNoteSyncStatusProvider.notifier).state = NotesStrings(
            _appLocale(settings),
          ).oneNoteSyncError;
        } catch (_) {
          ref!
              .read(oneNoteSyncStatusProvider.notifier)
              .state = const NotesStrings(Locale('en'))
              .oneNoteSyncError;
        }
      }
    } finally {
      _syncing = false;
      if (lease != null) {
        unawaited(lease.release('onenote'));
      }
      _quietTimer = Timer(const Duration(seconds: 1), () {
        _quiet = false;
      });
    }
  }

  void dispose() {
    _timer?.cancel();
    _quietTimer?.cancel();
  }
}

final oneNoteSyncControllerProvider = Provider<OneNoteSyncController>((ref) {
  final controller = OneNoteSyncController(ref);
  ref.onDispose(controller.dispose);
  return controller;
});

/// Debounced auto-sync on first watch and after note writes, gated by the
/// opt-in setting and a signed-in Microsoft account. Also re-runs when the
/// signed-in set or reconnect state changes, so a fresh sign-in clears a
/// stale sign-in prompt and syncs without waiting for a note edit.
final oneNoteAutoSyncProvider = Provider<void>((ref) {
  ref.keepAlive();
  final controller = ref.read(oneNoteSyncControllerProvider);
  ref.watch(microsoftAccountsProvider);
  ref.watch(microsoftReconnectAccountsProvider);
  controller.schedule();
  final db = ref.read(appDatabaseProvider);
  final sub = db
      .select(db.folders)
      .watch()
      .listen((_) => controller.schedule());
  final sub2 = db.select(db.notes).watch().listen((_) => controller.schedule());
  ref.onDispose(sub.cancel);
  ref.onDispose(sub2.cancel);
});

class SelectedFolder extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

enum NotesViewMode { grid, list }

/// Persisted notes list view mode: grid (default) or list.
final notesViewModeProvider =
    NotifierProvider<NotesViewModeNotifier, NotesViewMode>(
      NotesViewModeNotifier.new,
    );

class NotesViewModeNotifier extends Notifier<NotesViewMode> {
  static const key = 'notes.viewMode';

  int _generation = 0;

  @override
  NotesViewMode build() {
    final g = ++_generation;
    _load(g);
    return NotesViewMode.grid;
  }

  Future<void> _load(int g) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(key);
      final mode = saved == 'list' ? NotesViewMode.list : NotesViewMode.grid;
      if (g == _generation && mode != state) state = mode;
    } catch (_) {}
  }

  Future<void> setMode(NotesViewMode mode) async {
    _generation++;
    state = mode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, mode == NotesViewMode.list ? 'list' : 'grid');
    } catch (_) {}
  }
}
