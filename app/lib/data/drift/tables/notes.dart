part of '../tables.dart';

class Folders extends Table {
  TextColumn get id => text()();
  TextColumn get parentId => text().nullable().references(Folders, #id)();
  TextColumn get name => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  TextColumn get microsoftAccount => text().nullable()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get remoteEtag => text().nullable()();
  TextColumn get onenoteNotebookId => text().nullable()();
  TextColumn get onenoteSectionId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Notes extends Table {
  TextColumn get id => text()();
  TextColumn get folderId => text().nullable().references(Folders, #id)();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get body => text().nullable()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  TextColumn get linkedEventId => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get deletedAt => integer().nullable()();
  BoolColumn get dirty => boolean().withDefault(const Constant(false))();
  TextColumn get remoteId => text().nullable()();
  TextColumn get remoteEtag => text().nullable()();
  TextColumn get microsoftAccount => text().nullable()();
  TextColumn get onenoteNotebookId => text().nullable()();
  TextColumn get onenoteSectionId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class NoteLinks extends Table {
  @ReferenceName('outgoingLinks')
  TextColumn get fromNoteId => text().references(Notes, #id)();
  @ReferenceName('incomingLinks')
  TextColumn get toNoteId => text().references(Notes, #id)();

  @override
  Set<Column> get primaryKey => {fromNoteId, toNoteId};
}

class NoteTags extends Table {
  TextColumn get noteId => text().references(Notes, #id)();
  TextColumn get tagId => text().references(Tags, #id)();

  @override
  Set<Column> get primaryKey => {noteId, tagId};
}

class Attachments extends Table {
  TextColumn get id => text()();
  TextColumn get ownerType => text()();
  TextColumn get ownerId => text()();
  TextColumn get path => text()();
  TextColumn get mime => text().nullable()();
  IntColumn get size => integer().nullable()();
  TextColumn get hash => text().nullable()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// OneNote notebook discovered for an account. Selection is local; the
/// default marks the notebook new pages are created in.
class OneNoteNotebooks extends Table {
  TextColumn get id => text()();
  TextColumn get account => text()();
  TextColumn get remoteId => text()();
  TextColumn get displayName => text().withDefault(const Constant(''))();
  BoolColumn get isSelected => boolean().withDefault(const Constant(false))();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  IntColumn get createdUtc => integer().nullable()();
  IntColumn get modifiedUtc => integer().nullable()();
  TextColumn get etag => text().nullable()();
  IntColumn get lastSyncedUtc => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// OneNote section or section group. Section groups nest via parentGroupId;
/// localFolderId links the mirrored local folder when one exists.
class OneNoteSections extends Table {
  TextColumn get id => text()();
  TextColumn get account => text()();
  TextColumn get notebookId => text().references(OneNoteNotebooks, #id)();
  TextColumn get parentGroupId => text().nullable()();
  TextColumn get remoteId => text()();
  TextColumn get displayName => text().withDefault(const Constant(''))();
  BoolColumn get isSectionGroup =>
      boolean().withDefault(const Constant(false))();
  TextColumn get localFolderId => text().nullable()();
  TextColumn get etag => text().nullable()();
  IntColumn get lastSyncedUtc => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// OneNote page metadata plus the base snapshot used for conflict detection.
/// `noteId` is null until the remote page is materialized as a local note.
class OneNotePages extends Table {
  TextColumn get id => text()();
  TextColumn get noteId => text().nullable().references(Notes, #id)();
  TextColumn get account => text()();
  TextColumn get notebookId => text()();
  TextColumn get sectionId => text()();
  TextColumn get remoteId => text()();
  IntColumn get level => integer().withDefault(const Constant(1))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get remoteCreatedUtc => integer().nullable()();
  IntColumn get remoteModifiedUtc => integer().nullable()();
  TextColumn get etag => text().nullable()();
  TextColumn get baseTitle => text().nullable()();
  TextColumn get baseBody => text().nullable()();
  TextColumn get remoteHtml => text().nullable()();
  IntColumn get lastSyncedUtc => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Native OneNote tags (to-do, important, starred, custom). Local hashtag
/// tags stay in NoteTags; unknown OneNote tags are preserved in rawJson.
class OneNotePageTags extends Table {
  TextColumn get id => text()();
  TextColumn get pageId => text().references(OneNotePages, #id)();
  TextColumn get tag => text()();
  TextColumn get status => text().nullable()();
  TextColumn get label => text().nullable()();
  TextColumn get rawJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Maps a OneNote resource to a local attachment row. The bytes remain in the
/// existing Attachments table; this table only carries the remote identity.
class OneNoteResources extends Table {
  TextColumn get id => text()();
  TextColumn get attachmentId =>
      text().nullable().references(Attachments, #id)();
  TextColumn get pageId => text().references(OneNotePages, #id)();
  TextColumn get remoteId => text().nullable()();
  TextColumn get contentType => text().nullable()();
  IntColumn get size => integer().nullable()();
  TextColumn get remoteUrl => text().nullable()();
  TextColumn get etag => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Per-account OneNote sync cursors (last full reconcile, last delta).
class OneNoteSyncCursors extends Table {
  TextColumn get key => text()();
  TextColumn get value => text().nullable()();

  @override
  Set<Column> get primaryKey => {key};
}
