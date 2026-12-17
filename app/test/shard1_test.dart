// GENERATED CODE - DO NOT MODIFY BY HAND.
// Run: dart run tools/gen_test_runner.dart
//
// Shard 1 of 4. Each shard owns a contiguous
// range of cases and pays one kernel compile.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
import 'cases/l10n_case.dart' as l10n;
import 'cases/linux_boot_case.dart' as linux_boot;
import 'cases/loading_case.dart' as loading;
import 'cases/log_hygiene_case.dart' as log_hygiene;
import 'cases/markdown_editing_controller_case.dart'
    as markdown_editing_controller;
import 'cases/matrix_case.dart' as matrix;
import 'cases/matrix_layout_case.dart' as matrix_layout;
import 'cases/matrix_planned_case.dart' as matrix_planned;
import 'cases/microsoft_auth_case.dart' as microsoft_auth;
import 'cases/microsoft_auto_sync_case.dart' as microsoft_auto_sync;
import 'cases/microsoft_calendar_parity_case.dart' as microsoft_calendar_parity;
import 'cases/microsoft_events_two_way_case.dart' as microsoft_events_two_way;
import 'cases/microsoft_graph_case.dart' as microsoft_graph;
import 'cases/microsoft_graph_select_case.dart' as microsoft_graph_select;
import 'cases/microsoft_onenote_sync_case.dart' as microsoft_onenote_sync;
import 'cases/microsoft_recurring_deletion_case.dart'
    as microsoft_recurring_deletion;
import 'cases/microsoft_shared_calendar_case.dart' as microsoft_shared_calendar;
import 'cases/microsoft_sync_engine_case.dart' as microsoft_sync_engine;
import 'cases/microsoft_sync_foundation_case.dart' as microsoft_sync_foundation;
import 'cases/microsoft_tasks_two_way_case.dart' as microsoft_tasks_two_way;
import 'cases/microsoft_todo_parity_case.dart' as microsoft_todo_parity;
import 'cases/migration_replay_v11_v14_case.dart' as migration_replay_v11_v14;
import 'cases/migration_replay_v11_v16_case.dart' as migration_replay_v11_v16;
import 'cases/migration_v4_v5_case.dart' as migration_v4_v5;
import 'cases/migration_v7_v11_regression_case.dart'
    as migration_v7_v11_regression;
import 'cases/month_view_case.dart' as month_view;
import 'cases/note_attachments_case.dart' as note_attachments;
import 'cases/note_editor_case.dart' as note_editor;
import 'cases/note_repository_case.dart' as note_repository;
import 'cases/notes_screen_grid_case.dart' as notes_screen_grid;
import 'cases/oauth_raw_define_case.dart' as oauth_raw_define;
import 'cases/occurrence_cache_case.dart' as occurrence_cache;
import 'cases/onboarding_case.dart' as onboarding;
import 'cases/onboarding_screen_case.dart' as onboarding_screen;
import 'cases/onenote_delta_case.dart' as onenote_delta;
import 'cases/onenote_hierarchy_case.dart' as onenote_hierarchy;
import 'cases/onenote_merge_case.dart' as onenote_merge;
import 'cases/onenote_pages_case.dart' as onenote_pages;
import 'cases/onenote_reconcile_case.dart' as onenote_reconcile;
import 'cases/onenote_resources_case.dart' as onenote_resources;
import 'cases/onenote_tags_case.dart' as onenote_tags;
import 'cases/parser_case.dart' as parser;
import 'cases/phase1_habits_widget_case.dart' as phase1_habits_widget;
import 'cases/phase1_matrix_widget_case.dart' as phase1_matrix_widget;
import 'cases/phase1_month_widget_case.dart' as phase1_month_widget;
import 'cases/phase1_shared_widget_case.dart' as phase1_shared_widget;
import 'cases/phase1_widget_actions_case.dart' as phase1_widget_actions;
import 'cases/phase1_widget_ui_case.dart' as phase1_widget_ui;
import 'cases/phase1_wiring_case.dart' as phase1_wiring;
import 'cases/picker_memory_case.dart' as picker_memory;
import 'cases/power_saving_case.dart' as power_saving;
import 'cases/pwa_manifest_case.dart' as pwa_manifest;
import 'cases/quick_add_case.dart' as quick_add;
import 'cases/recurrence_case.dart' as recurrence;
import 'cases/safe_storage_case.dart' as safe_storage;
import 'cases/search_actions_case.dart' as search_actions;
import 'cases/search_case.dart' as search;
import 'cases/search_operators_case.dart' as search_operators;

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
  'cloud_restore_case.dart',
  'cloud_schema_case.dart',
  'cloud_storage_sync_case.dart',
  'contacts_sync_case.dart',
  'content_converters_case.dart',
  'countdown_link_case.dart',
  'countdowns_screen_case.dart',
  'day_plan_case.dart',
  'db_case.dart',
  'design_components_case.dart',
  'design_data_components_case.dart',
  'design_foundation_case.dart',
  'device_calendar_import_case.dart',
  'dirty_guard_case.dart',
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
  'recurrence_case.dart',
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
  'stream_agenda_case.dart',
  'stream_agenda_host_case.dart',
  'stream_ambient_case.dart',
  'stream_ambient_mount_case.dart',
  'stream_capture_actions_case.dart',
  'stream_capture_bar_case.dart',
  'stream_capture_parser_case.dart',
  'stream_capture_plan_case.dart',
  'stream_chrome_widgets_case.dart',
  'stream_command_actions_case.dart',
  'stream_command_overlay_case.dart',
  'stream_command_palette_case.dart',
  'stream_command_parser_case.dart',
  'stream_countdown_edge_case.dart',
  'stream_countdown_landmark_case.dart',
  'stream_countdown_layer_case.dart',
  'stream_countdown_math_case.dart',
  'stream_culler_case.dart',
  'stream_day_cache_case.dart',
  'stream_day_canvas_case.dart',
  'stream_day_controller_case.dart',
  'stream_day_gestures_case.dart',
  'stream_drag_overlay_case.dart',
  'stream_focus_band_case.dart',
  'stream_focus_case.dart',
  'stream_fuzzy_case.dart',
  'stream_gesture_school_case.dart',
  'stream_habit_gutter_case.dart',
  'stream_habit_layer_case.dart',
  'stream_habit_streak_case.dart',
  'stream_hints_case.dart',
  'stream_interactions_case.dart',
  'stream_interchange_case.dart',
  'stream_launcher_case.dart',
  'stream_layout_mode_case.dart',
  'stream_level_data_case.dart',
  'stream_level_host_case.dart',
  'stream_level_streaks_case.dart',
  'stream_level_transition_case.dart',
  'stream_mark_hit_test_case.dart',
  'stream_mark_layout_case.dart',
  'stream_mark_mapper_case.dart',
  'stream_month_view_case.dart',
  'stream_offline_banner_host_case.dart',
  'stream_peek_data_case.dart',
  'stream_peek_editor_case.dart',
  'stream_peek_editor_state_case.dart',
  'stream_peek_panel_case.dart',
  'stream_peek_sheet_case.dart',
  'stream_permission_banner_case.dart',
  'stream_platform_case.dart',
  'stream_restore_nav_case.dart',
  'stream_route_params_case.dart',
  'stream_school_host_case.dart',
  'stream_school_preferences_case.dart',
  'stream_screen_case.dart',
  'stream_settings_sheet_case.dart',
  'stream_slipped_data_case.dart',
  'stream_slipped_keyboard_case.dart',
  'stream_slipped_school_case.dart',
  'stream_slipped_sheet_case.dart',
  'stream_slipped_trail_case.dart',
  'stream_slipped_trail_host_case.dart',
  'stream_slipped_triage_case.dart',
  'stream_states_case.dart',
  'stream_surface_dock_case.dart',
  'stream_theme_case.dart',
  'stream_theme_preferences_case.dart',
  'stream_time_viewport_case.dart',
  'stream_tray_chip_case.dart',
  'stream_tray_data_case.dart',
  'stream_tray_drop_case.dart',
  'stream_tray_panel_grouping_case.dart',
  'stream_tray_panel_interaction_case.dart',
  'stream_tray_strip_case.dart',
  'stream_viewport_case.dart',
  'stream_week_view_case.dart',
  'stream_year_view_case.dart',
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
  group('l10n', l10n.main);
  group('linux_boot', linux_boot.main);
  group('loading', loading.main);
  group('log_hygiene', log_hygiene.main);
  group('markdown_editing_controller', markdown_editing_controller.main);
  group('matrix', matrix.main);
  group('matrix_layout', matrix_layout.main);
  group('matrix_planned', matrix_planned.main);
  group('microsoft_auth', microsoft_auth.main);
  group('microsoft_auto_sync', microsoft_auto_sync.main);
  group('microsoft_calendar_parity', microsoft_calendar_parity.main);
  group('microsoft_events_two_way', microsoft_events_two_way.main);
  group('microsoft_graph', microsoft_graph.main);
  group('microsoft_graph_select', microsoft_graph_select.main);
  group('microsoft_onenote_sync', microsoft_onenote_sync.main);
  group('microsoft_recurring_deletion', microsoft_recurring_deletion.main);
  group('microsoft_shared_calendar', microsoft_shared_calendar.main);
  group('microsoft_sync_engine', microsoft_sync_engine.main);
  group('microsoft_sync_foundation', microsoft_sync_foundation.main);
  group('microsoft_tasks_two_way', microsoft_tasks_two_way.main);
  group('microsoft_todo_parity', microsoft_todo_parity.main);
  group('migration_replay_v11_v14', migration_replay_v11_v14.main);
  group('migration_replay_v11_v16', migration_replay_v11_v16.main);
  group('migration_v4_v5', migration_v4_v5.main);
  group('migration_v7_v11_regression', migration_v7_v11_regression.main);
  group('month_view', month_view.main);
  group('note_attachments', note_attachments.main);
  group('note_editor', note_editor.main);
  group('note_repository', note_repository.main);
  group('notes_screen_grid', notes_screen_grid.main);
  group('oauth_raw_define', oauth_raw_define.main);
  group('occurrence_cache', occurrence_cache.main);
  group('onboarding', onboarding.main);
  group('onboarding_screen', onboarding_screen.main);
  group('onenote_delta', onenote_delta.main);
  group('onenote_hierarchy', onenote_hierarchy.main);
  group('onenote_merge', onenote_merge.main);
  group('onenote_pages', onenote_pages.main);
  group('onenote_reconcile', onenote_reconcile.main);
  group('onenote_resources', onenote_resources.main);
  group('onenote_tags', onenote_tags.main);
  group('parser', parser.main);
  group('phase1_habits_widget', phase1_habits_widget.main);
  group('phase1_matrix_widget', phase1_matrix_widget.main);
  group('phase1_month_widget', phase1_month_widget.main);
  group('phase1_shared_widget', phase1_shared_widget.main);
  group('phase1_widget_actions', phase1_widget_actions.main);
  group('phase1_widget_ui', phase1_widget_ui.main);
  group('phase1_wiring', phase1_wiring.main);
  group('picker_memory', picker_memory.main);
  group('power_saving', power_saving.main);
  group('pwa_manifest', pwa_manifest.main);
  group('quick_add', quick_add.main);
  group('recurrence', recurrence.main);
  group('safe_storage', safe_storage.main);
  group('search_actions', search_actions.main);
  group('search', search.main);
  group('search_operators', search_operators.main);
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
