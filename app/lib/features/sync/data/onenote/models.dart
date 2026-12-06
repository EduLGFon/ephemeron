/// Canonical domain models for the OneNote sync module.
///
/// These are provider-neutral value objects. Persistence uses the Drift rows
/// in `app/lib/data/drift/tables/notes.dart`; these models are the in-memory
/// contract the engine and modules exchange.
///
/// Inputs/outputs: plain data, no Flutter/UI imports. Errors are surfaced as
/// ordinary exceptions by the modules that operate on these models.
/// A OneNote notebook discovered for an account.
class OneNoteNotebookModel {
  const OneNoteNotebookModel({
    required this.id,
    required this.account,
    required this.remoteId,
    this.displayName = '',
    this.isSelected = false,
    this.isDefault = false,
    this.createdUtc,
    this.modifiedUtc,
    this.etag,
    this.lastSyncedUtc,
  });

  final String id;
  final String account;
  final String remoteId;
  final String displayName;
  final bool isSelected;
  final bool isDefault;
  final int? createdUtc;
  final int? modifiedUtc;
  final String? etag;
  final int? lastSyncedUtc;
}

/// A OneNote section or section group.
class OneNoteSectionModel {
  const OneNoteSectionModel({
    required this.id,
    required this.account,
    required this.notebookId,
    required this.remoteId,
    this.parentGroupId,
    this.displayName = '',
    this.isSectionGroup = false,
    this.localFolderId,
    this.etag,
    this.lastSyncedUtc,
  });

  final String id;
  final String account;
  final String notebookId;
  final String? parentGroupId;
  final String remoteId;
  final String displayName;
  final bool isSectionGroup;
  final String? localFolderId;
  final String? etag;
  final int? lastSyncedUtc;
}

/// A OneNote page plus the base snapshot used for conflict detection.
class OneNotePageModel {
  const OneNotePageModel({
    required this.id,
    required this.account,
    required this.notebookId,
    required this.sectionId,
    required this.remoteId,
    this.noteId,
    this.level = 1,
    this.sortOrder = 0,
    this.remoteCreatedUtc,
    this.remoteModifiedUtc,
    this.etag,
    this.baseTitle,
    this.baseBody,
    this.remoteHtml,
    this.lastSyncedUtc,
  });

  final String id;
  final String? noteId;
  final String account;
  final String notebookId;
  final String sectionId;
  final String remoteId;
  final int level;
  final int sortOrder;
  final int? remoteCreatedUtc;
  final int? remoteModifiedUtc;
  final String? etag;
  final String? baseTitle;
  final String? baseBody;
  final String? remoteHtml;
  final int? lastSyncedUtc;
}

/// A native OneNote tag attached to a page.
class OneNotePageTagModel {
  const OneNotePageTagModel({
    required this.id,
    required this.pageId,
    required this.tag,
    this.status,
    this.label,
    this.rawJson,
  });

  final String id;
  final String pageId;
  final String tag;
  final String? status;
  final String? label;
  final String? rawJson;
}

/// A OneNote resource (image/attachment/audio) mapped to a local attachment.
class OneNoteResourceModel {
  const OneNoteResourceModel({
    required this.id,
    required this.pageId,
    this.attachmentId,
    this.remoteId,
    this.contentType,
    this.size,
    this.remoteUrl,
    this.etag,
  });

  final String id;
  final String pageId;
  final String? attachmentId;
  final String? remoteId;
  final String? contentType;
  final int? size;
  final String? remoteUrl;
  final String? etag;
}

/// Per-account incremental cursor entry.
class OneNoteCursor {
  const OneNoteCursor({required this.key, this.value});

  final String key;
  final String? value;
}

/// Result of a three-way merge attempt.
class OneNoteMergeResult {
  const OneNoteMergeResult({
    required this.title,
    required this.body,
    required this.conflict,
    this.conflictCopyTitle,
  });

  final String title;
  final String body;
  final bool conflict;
  final String? conflictCopyTitle;
}
