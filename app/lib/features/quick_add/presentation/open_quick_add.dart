// Opens the FAB quick-add pill as the task edit/create surface. Call sites
// only have a BuildContext, so these helpers resolve the provider container
// and set the typed request; PillShell listens and opens the pill.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/quick_add_draft.dart' show QuickAddKind;
import '../application/quick_create_request.dart';
import 'quick_add_pill.dart' show quickCreateRequestProvider;

void _open(BuildContext context, QuickCreateRequest request) {
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(quickCreateRequestProvider.notifier).state = request;
}

/// Opens the pill in task edit mode for [taskId].
void openQuickAddTaskEditContext(
  BuildContext context, {
  required String taskId,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.task,
      entityId: taskId,
      mode: QuickCreateMode.edit,
      restoredDraft: restoredDraft,
    ),
  );
}

/// Opens the pill in task create mode, optionally as a subtask of [parentId].
void openQuickAddTaskCreateContext(
  BuildContext context, {
  String? parentId,
  Object? restoredDraft,
}) {
  _open(
    context,
    QuickCreateRequest(
      kind: QuickAddKind.task,
      parentId: parentId,
      mode: QuickCreateMode.create,
      restoredDraft: restoredDraft,
    ),
  );
}
