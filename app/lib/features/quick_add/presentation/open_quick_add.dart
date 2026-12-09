// Helper to open the FAB quick-add pill as the task edit/create surface.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/quick_create_request.dart';
import '../application/quick_add_draft.dart' show QuickAddKind;
import 'quick_add_pill.dart' show quickCreateRequestProvider;

void _setTaskEdit(WidgetRef ref, String taskId, {Object? restoredDraft}) {
  ref.read(quickCreateRequestProvider.notifier).state = QuickCreateRequest(
    kind: QuickAddKind.task,
    entityId: taskId,
    mode: QuickCreateMode.edit,
    restoredDraft: restoredDraft,
  );
}

void _setTaskCreate(WidgetRef ref, {String? parentId, Object? restoredDraft}) {
  ref.read(quickCreateRequestProvider.notifier).state = QuickCreateRequest(
    kind: QuickAddKind.task,
    parentId: parentId,
    mode: QuickCreateMode.create,
    restoredDraft: restoredDraft,
  );
}

void _setTaskEditContext(
  BuildContext context,
  String taskId, {
  Object? restoredDraft,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  container
      .read(quickCreateRequestProvider.notifier)
      .state = QuickCreateRequest(
    kind: QuickAddKind.task,
    entityId: taskId,
    mode: QuickCreateMode.edit,
    restoredDraft: restoredDraft,
  );
}

void _setTaskCreateContext(
  BuildContext context, {
  String? parentId,
  Object? restoredDraft,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  container
      .read(quickCreateRequestProvider.notifier)
      .state = QuickCreateRequest(
    kind: QuickAddKind.task,
    parentId: parentId,
    mode: QuickCreateMode.create,
    restoredDraft: restoredDraft,
  );
}

void openQuickAddTaskEdit(
  WidgetRef ref, {
  required String taskId,
  Object? restoredDraft,
}) => _setTaskEdit(ref, taskId, restoredDraft: restoredDraft);

void openQuickAddTaskCreate(
  WidgetRef ref, {
  String? parentId,
  Object? restoredDraft,
}) => _setTaskCreate(ref, parentId: parentId, restoredDraft: restoredDraft);

void openQuickAddTaskEditContext(
  BuildContext context, {
  required String taskId,
  Object? restoredDraft,
}) => _setTaskEditContext(context, taskId, restoredDraft: restoredDraft);

void openQuickAddTaskCreateContext(
  BuildContext context, {
  String? parentId,
  Object? restoredDraft,
}) => _setTaskCreateContext(
  context,
  parentId: parentId,
  restoredDraft: restoredDraft,
);

void openTaskQuickAddEdit(
  WidgetRef ref, {
  required String taskId,
  Object? restoredDraft,
}) => openQuickAddTaskEdit(ref, taskId: taskId, restoredDraft: restoredDraft);
void openTaskQuickAddEditContext(
  BuildContext context, {
  required String taskId,
  Object? restoredDraft,
}) => openQuickAddTaskEditContext(
  context,
  taskId: taskId,
  restoredDraft: restoredDraft,
);
void openTaskQuickAddCreate(
  WidgetRef ref, {
  String? parentId,
  Object? restoredDraft,
}) => openQuickAddTaskCreate(
  ref,
  parentId: parentId,
  restoredDraft: restoredDraft,
);
void openTaskQuickAddCreateContext(
  BuildContext context, {
  String? parentId,
  Object? restoredDraft,
}) => openQuickAddTaskCreateContext(
  context,
  parentId: parentId,
  restoredDraft: restoredDraft,
);

void openFabTaskEdit(
  WidgetRef ref, {
  required String taskId,
  Object? restoredDraft,
}) => openQuickAddTaskEdit(ref, taskId: taskId, restoredDraft: restoredDraft);
void openFabTaskEditContext(
  BuildContext context, {
  required String taskId,
  Object? restoredDraft,
}) => openQuickAddTaskEditContext(
  context,
  taskId: taskId,
  restoredDraft: restoredDraft,
);
void openFabTaskCreate(
  WidgetRef ref, {
  String? parentId,
  Object? restoredDraft,
}) => openQuickAddTaskCreate(
  ref,
  parentId: parentId,
  restoredDraft: restoredDraft,
);
void openFabTaskCreateContext(
  BuildContext context, {
  String? parentId,
  Object? restoredDraft,
}) => openQuickAddTaskCreateContext(
  context,
  parentId: parentId,
  restoredDraft: restoredDraft,
);

void openQuickAddTask(
  WidgetRef ref, {
  String? taskId,
  String? parentId,
  Object? restoredDraft,
}) {
  if (taskId != null) {
    openQuickAddTaskEdit(ref, taskId: taskId);
  } else {
    openQuickAddTaskCreate(
      ref,
      parentId: parentId,
      restoredDraft: restoredDraft,
    );
  }
}

void openQuickAddTaskContext(
  BuildContext context, {
  String? taskId,
  String? parentId,
  Object? restoredDraft,
}) {
  if (taskId != null) {
    openQuickAddTaskEditContext(context, taskId: taskId);
  } else {
    openQuickAddTaskCreateContext(
      context,
      parentId: parentId,
      restoredDraft: restoredDraft,
    );
  }
}
