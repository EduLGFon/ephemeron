import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/time/device_date_format.dart';
import '../../../core/ui/app_feedback.dart';
import '../../../core/ui/app_sheet.dart';
import '../../../core/ui/escape_to_close.dart';
import '../../../core/db/db_provider.dart';
import '../../../data/drift/app_database.dart';
import '../../../data/repositories/task_repository.dart';
import '../../../domain/sources/microsoft_source.dart';
import '../../tasks/application/tasks_providers.dart';
import '../../tasks/presentation/task_editor_sheet.dart';
import '../../today/application/today_plan.dart';
import '../../today/presentation/today_strings.dart';
import '../../calendar/application/calendar_cache_coordinator.dart';
import '../../calendar/application/calendar_state.dart';

part 'task_action_sheet/sheet.dart';
part 'task_action_sheet/actions.dart';
part 'task_action_sheet/sections.dart';
part 'task_action_sheet/view.dart';

Future<void> showTaskActionSheet(
  BuildContext context, {
  required String taskId,
  required String occurrenceDate,
}) {
  return showAppSheet<void>(
    context,
    builder: (_) => EscapeToClose(
      child: TaskActionSheet(taskId: taskId, occurrenceDate: occurrenceDate),
    ),
  );
}
