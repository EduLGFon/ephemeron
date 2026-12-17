import 'package:ephemeron/app/shell/app_shell.dart';
import 'package:ephemeron/data/services/month_widget_options.dart';
import 'package:ephemeron/data/services/week_widget_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseWidgetTabAction', () {
    test('routes matrix actions to matrix tab', () {
      expect(parseWidgetTabAction('matrix'), WidgetTabTarget.matrix);
      expect(parseWidgetTabAction('matrix/anything'), WidgetTabTarget.matrix);
    });

    test('routes habits actions to habits tab', () {
      expect(parseWidgetTabAction('habits'), WidgetTabTarget.habits);
      expect(parseWidgetTabAction('habit/123'), WidgetTabTarget.habits);
    });

    test('routes tasks action to tasks tab', () {
      expect(parseWidgetTabAction('tasks'), WidgetTabTarget.tasks);
    });

    test('returns null for unrelated actions', () {
      expect(parseWidgetTabAction(null), isNull);
      expect(parseWidgetTabAction(''), isNull);
      expect(parseWidgetTabAction('new_task'), isNull);
      expect(parseWidgetTabAction('search'), isNull);
      expect(parseWidgetTabAction('month/prev'), isNull);
      expect(parseWidgetTabAction('calendar/today'), isNull);
      expect(parseWidgetTabAction('focus_start_focus'), isNull);
    });
  });

  group('month widget action routing contract', () {
    test('parses month navigation actions', () {
      expect(parseMonthWidgetAction('month')?.nav, MonthWidgetNav.today);
      expect(parseMonthWidgetAction('month/today')?.nav, MonthWidgetNav.today);
      expect(parseMonthWidgetAction('month/prev')?.nav, MonthWidgetNav.prev);
      expect(parseMonthWidgetAction('month/next')?.nav, MonthWidgetNav.next);
    });

    test('parses month day action', () {
      final tap = parseMonthWidgetAction('month/day/2026-12-17');
      expect(tap?.nav, MonthWidgetNav.day);
      expect(tap?.day, DateTime(2026, 12, 17));
    });

    test('rejects malformed month actions', () {
      expect(parseMonthWidgetAction('month/day/bogus'), isNull);
      expect(parseMonthWidgetAction('month/day/2026-02-30'), isNull);
      expect(parseMonthWidgetAction('month/other'), isNull);
      expect(parseMonthWidgetAction('calendar/today'), isNull);
    });
  });

  group('widget action restore/calendar predicates', () {
    test('phase1 actions override restore', () {
      expect(widgetActionOverridesRestore('matrix'), isTrue);
      expect(widgetActionOverridesRestore('matrix/foo'), isTrue);
      expect(widgetActionOverridesRestore('habits'), isTrue);
      expect(widgetActionOverridesRestore('habit/abc'), isTrue);
      expect(widgetActionOverridesRestore('tasks'), isTrue);
      expect(widgetActionOverridesRestore('month/today'), isTrue);
      expect(widgetActionOverridesRestore('month/day/2026-12-17'), isTrue);
      expect(widgetActionOverridesRestore('month/prev'), isTrue);
      expect(widgetActionOverridesRestore('month/next'), isTrue);
    });

    test('month actions target calendar; tab actions do not', () {
      expect(widgetActionTargetsCalendar('month/today'), isTrue);
      expect(widgetActionTargetsCalendar('month/prev'), isTrue);
      expect(widgetActionTargetsCalendar('month/next'), isTrue);
      expect(widgetActionTargetsCalendar('month/day/2026-12-17'), isTrue);
      expect(widgetActionTargetsCalendar('matrix'), isFalse);
      expect(widgetActionTargetsCalendar('habits'), isFalse);
      expect(widgetActionTargetsCalendar('tasks'), isFalse);
    });

    test('existing actions keep their behavior', () {
      expect(widgetActionOverridesRestore('new_task'), isTrue);
      expect(widgetActionOverridesRestore('search'), isTrue);
      expect(widgetActionOverridesRestore('calendar/today'), isTrue);
      expect(widgetActionTargetsCalendar('calendar/today'), isTrue);
      expect(widgetActionTargetsCalendar('new_task'), isFalse);
    });
  });
}
