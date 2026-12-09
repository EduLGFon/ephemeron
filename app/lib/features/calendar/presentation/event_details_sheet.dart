// Event details sheet: view, edit, delete with scope, duplicate.
//
// The sheet implementation is split across `part` files under
// `event_details_sheet/` while this file stays the public entry point.
import 'package:material_ui/material_ui.dart';
import 'package:ephemeron/core/time/device_date_format.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/system_launcher.dart';
import '../../../core/ui/app_feedback.dart';

import '../../../data/drift/app_database.dart';
import '../../../core/db/db_provider.dart';
import '../../../data/repositories/event_repository.dart';
import '../../auth/application/auth_providers.dart';
import '../../countdowns/presentation/countdown_formatters.dart';
import '../../countdowns/presentation/entity_countdown_section.dart';
import '../../notes/application/notes_providers.dart';
import '../../sync/application/pending_operations.dart';
import '../../tasks/application/tasks_providers.dart';
import '../../notes/presentation/markdown_preview.dart';
import '../../quick_add/presentation/open_quick_add.dart';
import '../application/calendar_providers.dart';
import '../../sync/application/sync_providers/sync_parity_strings.dart';
import 'calendar_source_picker.dart';
import 'event_parity_fields.dart';
import 'scope_sheet.dart';

part 'event_details_sheet/details_actions.dart';
part 'event_details_sheet/details_sheet.dart';
part 'event_details_sheet/details_widgets.dart';
part 'event_details_sheet/event_details_body.dart';
