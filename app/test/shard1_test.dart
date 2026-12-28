// GENERATED CODE - DO NOT MODIFY BY HAND.
// Run: dart run tools/gen_test_runner.dart
//
// Shard 1 of 4. Each shard owns a contiguous
// range of cases and pays one kernel compile.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'cases/fab_event_case.dart' as fab_event;
import 'cases/fab_event_edit_case.dart' as fab_event_edit;
import 'cases/fab_habit_case.dart' as fab_habit;
import 'cases/fab_l10n_case.dart' as fab_l10n;
import 'cases/fab_note_case.dart' as fab_note;
import 'cases/fab_parser_case.dart' as fab_parser;
import 'cases/fab_phase0_foundation_case.dart' as fab_phase0_foundation;
import 'cases/fab_prim_inputs_case.dart' as fab_prim_inputs;
import 'cases/fab_prim_pickers_case.dart' as fab_prim_pickers;
import 'cases/fab_prim_tokens_case.dart' as fab_prim_tokens;
import 'cases/fab_prim_wheels_case.dart' as fab_prim_wheels;
import 'cases/fab_shell_case.dart' as fab_shell;
import 'cases/fab_state_case.dart' as fab_state;
import 'cases/fab_task_case.dart' as fab_task;
import 'cases/fab_title_width_case.dart' as fab_title_width;
import 'cases/fallback_alarm_engine_poll_backoff_case.dart'
    as fallback_alarm_engine_poll_backoff;
import 'cases/focus_breaks_metrics_case.dart' as focus_breaks_metrics;
import 'cases/focus_goal_case.dart' as focus_goal;
import 'cases/focus_goal_credit_case.dart' as focus_goal_credit;
import 'cases/focus_overtime_case.dart' as focus_overtime;
import 'cases/focus_screen_case.dart' as focus_screen;
import 'cases/focus_stopwatch_case.dart' as focus_stopwatch;
import 'cases/google_calendar_parity_case.dart' as google_calendar_parity;
import 'cases/google_restore_case.dart' as google_restore;
import 'cases/google_sync_resilience_case.dart' as google_sync_resilience;
import 'cases/google_tasks_parity_case.dart' as google_tasks_parity;
import 'cases/habit_calendar_repository_case.dart' as habit_calendar_repository;
import 'cases/habit_delete_case.dart' as habit_delete;
import 'cases/habit_focus_case.dart' as habit_focus;
import 'cases/habit_percent_case.dart' as habit_percent;
import 'cases/habit_schedule_case.dart' as habit_schedule;
import 'cases/habit_stats_case.dart' as habit_stats;
import 'cases/habit_stats_screen_case.dart' as habit_stats_screen;
import 'cases/habit_streak_case.dart' as habit_streak;
import 'cases/habits_screen_case.dart' as habits_screen;
import 'cases/habits_timer_case.dart' as habits_timer;
import 'cases/headless_widget_push_case.dart' as headless_widget_push;
import 'cases/home_widget_binder_case.dart' as home_widget_binder;
import 'cases/home_widget_callback_case.dart' as home_widget_callback;
import 'cases/home_widget_case.dart' as home_widget;

const _allCases = <String>{
  'account_email_case.dart',
  'adaptive_shell_case.dart',
  'alarm_migration_v4v5_case.dart',
  'alarm_notification_actions_case.dart',
  'alarm_overdue_case.dart',
  'alarm_repository_case.dart',
  'alarm_title_case.dart',
  'alarm_window_case.dart',
  'app_lock_case.dart',
  'app_motion_case.dart',
  'auth_screen_case.dart',
  'backup_case.dart',
  'backup_v2_case.dart',
  'boot_screen_case.dart',
  'calendar_atomic_load_case.dart',
  'calendar_cache_coordinator_case.dart',
  'calendar_color_case.dart',
  'calendar_header_case.dart',
  'calendar_list_pagination_case.dart',
  'calendar_perf_case.dart',
  'calendar_screen_ui_case.dart',
  'calendar_settings_case.dart',
  'calendar_swipe_case.dart',
  'calendar_ux_source_case.dart',
  'calendar_week_nav_case.dart',
  'cloud_backup_validate_case.dart',
  'cloud_conflict_case.dart',
  'cloud_restore_case.dart',
  'cloud_schema_case.dart',
  'cloud_storage_sync_case.dart',
  'contacts_sync_case.dart',
  'content_converters_case.dart',
  'countdown_link_case.dart',
  'countdowns_screen_case.dart',
  'date_time_regressions_case.dart',
  'day_plan_case.dart',
  'db_case.dart',
  'derived_data_coordinator_case.dart',
  'design_components_case.dart',
  'design_data_components_case.dart',
  'design_foundation_case.dart',
  'device_calendar_import_case.dart',
  'dirty_guard_case.dart',
  'entity_detail_panes_case.dart',
  'ephemeron_brand_case.dart',
  'event_rsvp_case.dart',
  'event_scope_case.dart',
  'event_source_case.dart',
  'fab_contracts_case.dart',
  'fab_contracts_event_case.dart',
  'fab_contracts_misc_case.dart',
  'fab_contracts_task_case.dart',
  'fab_countdown_case.dart',
  'fab_event_case.dart',
  'fab_event_edit_case.dart',
  'fab_habit_case.dart',
  'fab_l10n_case.dart',
  'fab_note_case.dart',
  'fab_parser_case.dart',
  'fab_phase0_foundation_case.dart',
  'fab_prim_inputs_case.dart',
  'fab_prim_pickers_case.dart',
  'fab_prim_tokens_case.dart',
  'fab_prim_wheels_case.dart',
  'fab_shell_case.dart',
  'fab_state_case.dart',
  'fab_task_case.dart',
  'fab_title_width_case.dart',
  'fallback_alarm_engine_poll_backoff_case.dart',
  'focus_breaks_metrics_case.dart',
  'focus_goal_case.dart',
  'focus_goal_credit_case.dart',
  'focus_overtime_case.dart',
  'focus_screen_case.dart',
  'focus_stopwatch_case.dart',
  'google_calendar_parity_case.dart',
  'google_restore_case.dart',
  'google_sync_resilience_case.dart',
  'google_tasks_parity_case.dart',
  'habit_calendar_repository_case.dart',
  'habit_delete_case.dart',
  'habit_focus_case.dart',
  'habit_percent_case.dart',
  'habit_schedule_case.dart',
  'habit_stats_case.dart',
  'habit_stats_screen_case.dart',
  'habit_streak_case.dart',
  'habits_screen_case.dart',
  'habits_timer_case.dart',
  'headless_widget_push_case.dart',
  'home_widget_binder_case.dart',
  'home_widget_callback_case.dart',
  'home_widget_case.dart',
  'l10n_case.dart',
  'linux_boot_case.dart',
  'loading_case.dart',
  'log_hygiene_case.dart',
  'markdown_editing_controller_case.dart',
  'matrix_case.dart',
  'matrix_layout_case.dart',
  'matrix_planned_case.dart',
  'microsoft_auth_case.dart',
  'microsoft_auto_sync_case.dart',
  'microsoft_calendar_parity_case.dart',
  'microsoft_events_two_way_case.dart',
  'microsoft_graph_case.dart',
  'microsoft_graph_select_case.dart',
  'microsoft_onenote_sync_case.dart',
  'microsoft_recurring_deletion_case.dart',
  'microsoft_shared_calendar_case.dart',
  'microsoft_sync_engine_case.dart',
  'microsoft_sync_foundation_case.dart',
  'microsoft_tasks_two_way_case.dart',
  'microsoft_todo_parity_case.dart',
  'migration_replay_v11_v14_case.dart',
  'migration_replay_v11_v16_case.dart',
  'migration_v4_v5_case.dart',
  'migration_v7_v11_regression_case.dart',
  'month_view_case.dart',
  'note_attachments_case.dart',
  'note_editor_case.dart',
  'note_repository_case.dart',
  'notes_screen_grid_case.dart',
  'oauth_raw_define_case.dart',
  'occurrence_cache_case.dart',
  'onboarding_case.dart',
  'onboarding_screen_case.dart',
  'onenote_delta_case.dart',
  'onenote_hierarchy_case.dart',
  'onenote_merge_case.dart',
  'onenote_pages_case.dart',
  'onenote_reconcile_case.dart',
  'onenote_resources_case.dart',
  'onenote_tags_case.dart',
  'parser_case.dart',
  'phase1_habits_widget_case.dart',
  'phase1_matrix_widget_case.dart',
  'phase1_month_widget_case.dart',
  'phase1_shared_widget_case.dart',
  'phase1_widget_actions_case.dart',
  'phase1_widget_ui_case.dart',
  'phase1_wiring_case.dart',
  'picker_memory_case.dart',
  'power_saving_case.dart',
  'pwa_manifest_case.dart',
  'quick_add_case.dart',
  'quick_add_generation_case.dart',
  'recurrence_case.dart',
  'remediation_core_case.dart',
  'safe_storage_case.dart',
  'search_actions_case.dart',
  'search_case.dart',
  'search_operators_case.dart',
  'session_restore_case.dart',
  'settings_case.dart',
  'settings_screen_case.dart',
  'settings_sync_status_case.dart',
  'shared_calendar_dedupe_case.dart',
  'shell_shortcut_order_case.dart',
  'smart_filter_case.dart',
  'source_label_case.dart',
  'source_move_case.dart',
  'source_picker_case.dart',
  'startup_sync_gate_case.dart',
  'support_fixtures_case.dart',
  'sync_all_case.dart',
  'sync_attention_case.dart',
  'sync_calendar_integrity_case.dart',
  'sync_diagnostics_case.dart',
  'sync_engine_case.dart',
  'sync_engine_core_case.dart',
  'sync_engine_errors_case.dart',
  'sync_engine_ownership_case.dart',
  'sync_engine_task_lists_case.dart',
  'sync_fix_case.dart',
  'sync_indicator_case.dart',
  'sync_lease_case.dart',
  'sync_parity_case.dart',
  'sync_parity_ui_case.dart',
  'sync_reliability_case.dart',
  'sync_title_case.dart',
  'task_action_sheet_case.dart',
  'task_inbox_duplicate_case.dart',
  'task_repository_crud_case.dart',
  'task_repository_lifecycle_case.dart',
  'task_repository_lists_case.dart',
  'task_repository_recurrence_case.dart',
  'task_repository_smart_filter_case.dart',
  'tasks_screen_ui_case.dart',
  'timeline_layout_case.dart',
  'timeline_multiday_overflow_case.dart',
  'timeline_now_controller_case.dart',
  'timeline_persist_case.dart',
  'timeline_title_wrap_case.dart',
  'timeline_view_case.dart',
  'today_providers_case.dart',
  'today_screen_case.dart',
  'todo_coverage_case.dart',
  'todo_layout_scale_case.dart',
  'todo_sync_status_case.dart',
  'ui_preferences_case.dart',
  'ux_alarms_case.dart',
  'ux_calendar_case.dart',
  'ux_foundation_case.dart',
  'ux_notes_case.dart',
  'ux_search_case.dart',
  'ux_shell_case.dart',
  'ux_wellness_case.dart',
  'week_calendar_case.dart',
  'week_widget_options_case.dart',
  'weekly_review_case.dart',
  'wellness_ui_case.dart',
  'wheel_picker_case.dart',
  'widget_case.dart',
  'widget_config_case.dart',
  'widget_image_case.dart',
  'widget_palette_case.dart',
  'widget_provider_match_case.dart',
  'year_view_case.dart',
};

void main() {
  test('test runner includes every case file', () {
    expect(
      _caseFilesOnDisk(),
      _allCases,
      reason:
          'test runners are stale. Run: '
          'dart run tools/gen_test_runner.dart',
    );
  });

  group('fab_event', fab_event.main);
  group('fab_event_edit', fab_event_edit.main);
  group('fab_habit', fab_habit.main);
  group('fab_l10n', fab_l10n.main);
  group('fab_note', fab_note.main);
  group('fab_parser', fab_parser.main);
  group('fab_phase0_foundation', fab_phase0_foundation.main);
  group('fab_prim_inputs', fab_prim_inputs.main);
  group('fab_prim_pickers', fab_prim_pickers.main);
  group('fab_prim_tokens', fab_prim_tokens.main);
  group('fab_prim_wheels', fab_prim_wheels.main);
  group('fab_shell', fab_shell.main);
  group('fab_state', fab_state.main);
  group('fab_task', fab_task.main);
  group('fab_title_width', fab_title_width.main);
  group(
    'fallback_alarm_engine_poll_backoff',
    fallback_alarm_engine_poll_backoff.main,
  );
  group('focus_breaks_metrics', focus_breaks_metrics.main);
  group('focus_goal', focus_goal.main);
  group('focus_goal_credit', focus_goal_credit.main);
  group('focus_overtime', focus_overtime.main);
  group('focus_screen', focus_screen.main);
  group('focus_stopwatch', focus_stopwatch.main);
  group('google_calendar_parity', google_calendar_parity.main);
  group('google_restore', google_restore.main);
  group('google_sync_resilience', google_sync_resilience.main);
  group('google_tasks_parity', google_tasks_parity.main);
  group('habit_calendar_repository', habit_calendar_repository.main);
  group('habit_delete', habit_delete.main);
  group('habit_focus', habit_focus.main);
  group('habit_percent', habit_percent.main);
  group('habit_schedule', habit_schedule.main);
  group('habit_stats', habit_stats.main);
  group('habit_stats_screen', habit_stats_screen.main);
  group('habit_streak', habit_streak.main);
  group('habits_screen', habits_screen.main);
  group('habits_timer', habits_timer.main);
  group('headless_widget_push', headless_widget_push.main);
  group('home_widget_binder', home_widget_binder.main);
  group('home_widget_callback', home_widget_callback.main);
  group('home_widget', home_widget.main);
}

Set<String> _caseFilesOnDisk() {
  _checkNoStrayEntrypoints();
  return Directory('test/cases')
      .listSync()
      .whereType<File>()
      .map((f) => f.uri.pathSegments.last)
      .where((name) => name.endsWith('_case.dart'))
      .toSet();
}

void _checkNoStrayEntrypoints() {
  final shard = RegExp(r'^test/shard[0-9]+_test\.dart$');
  final stray = Directory('test')
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => f.path.replaceAll(r'\', '/'))
      .where((path) => path.endsWith('_test.dart'))
      .where((path) => !shard.hasMatch(path))
      .toSet();
  expect(
    stray,
    isEmpty,
    reason:
        'Move top-level test files under test/cases/ as '
        '*_case.dart and regenerate the test runners.',
  );
}
