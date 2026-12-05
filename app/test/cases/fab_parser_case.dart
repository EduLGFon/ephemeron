import 'package:ephemeron/features/quick_add/domain/quick_add_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// Monday 2 March 2026, 10:30 local time.
final DateTime _now = DateTime(2026, 3, 2, 10, 30);

class _ExpectedToken {
  _ExpectedToken(this.kind, this.raw, this.label, [this.value]);

  final ParsedTokenKind kind;
  final String raw;
  final String label;
  final Object? value;
}

class _ParseCase {
  _ParseCase({
    required this.name,
    required this.locale,
    required this.input,
    required this.plainText,
    required this.tokens,
  });

  final String name;
  final String locale;
  final String input;
  final String plainText;
  final List<_ExpectedToken> tokens;
}

_ExpectedToken _date(String raw, String label, int year, int month, int day) =>
    _ExpectedToken(
      ParsedTokenKind.date,
      raw,
      label,
      DateTime(year, month, day),
    );

_ExpectedToken _time(String raw, String label, int minutes) =>
    _ExpectedToken(ParsedTokenKind.time, raw, label, minutes);

_ExpectedToken _duration(String raw, String label, int minutes) =>
    _ExpectedToken(ParsedTokenKind.duration, raw, label, minutes);

_ExpectedToken _repeat(String raw, String label, String rrule) =>
    _ExpectedToken(ParsedTokenKind.repeat, raw, label, rrule);

_ExpectedToken _priority(String raw, String label, int value) =>
    _ExpectedToken(ParsedTokenKind.priority, raw, label, value);

_ExpectedToken _tag(String raw, String label, String name) =>
    _ExpectedToken(ParsedTokenKind.tag, raw, label, name);

_ExpectedToken _container(String raw, String label, String name) =>
    _ExpectedToken(ParsedTokenKind.container, raw, label, name);

final List<_ParseCase> _enCases = <_ParseCase>[
  _ParseCase(
    name: 'dentist tomorrow 14h',
    locale: 'en',
    input: 'Dentist tomorrow 14h',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[
      _date('tomorrow', 'Tomorrow', 2026, 3, 3),
      _time('14h', '14:00', 840),
    ],
  ),
  _ParseCase(
    name: 'today',
    locale: 'en',
    input: 'Dentist today',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('today', 'Today', 2026, 3, 2)],
  ),
  _ParseCase(
    name: '24h time with colon',
    locale: 'en',
    input: 'Dentist 14:30',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('14:30', '14:30', 870)],
  ),
  _ParseCase(
    name: 'compact 24h time',
    locale: 'en',
    input: 'Dentist 14h30',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('14h30', '14:30', 870)],
  ),
  _ParseCase(
    name: '12h pm time',
    locale: 'en',
    input: 'Dentist 2pm',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('2pm', '14:00', 840)],
  ),
  _ParseCase(
    name: '12h pm with minutes',
    locale: 'en',
    input: 'Dentist 2:15pm',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('2:15pm', '14:15', 855)],
  ),
  _ParseCase(
    name: '12h am',
    locale: 'en',
    input: 'Dentist 9am',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('9am', '09:00', 540)],
  ),
  _ParseCase(
    name: '12am is midnight',
    locale: 'en',
    input: 'Dentist 12am',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('12am', '00:00', 0)],
  ),
  _ParseCase(
    name: '12pm is noon',
    locale: 'en',
    input: 'Dentist 12pm',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('12pm', '12:00', 720)],
  ),
  _ParseCase(
    name: 'spaced 24h time',
    locale: 'en',
    input: 'Dentist 14 h',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('14 h', '14:00', 840)],
  ),
  _ParseCase(
    name: '9h keeps existing time convention',
    locale: 'en',
    input: 'Dentist 9h',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('9h', '09:00', 540)],
  ),
  _ParseCase(
    name: 'weekday monday',
    locale: 'en',
    input: 'Dentist monday',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('monday', 'Monday', 2026, 3, 2)],
  ),
  _ParseCase(
    name: 'weekday abbreviation friday',
    locale: 'en',
    input: 'Dentist fri',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('fri', 'Friday', 2026, 3, 6)],
  ),
  _ParseCase(
    name: 'next mon skips today',
    locale: 'en',
    input: 'Dentist next mon',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('next mon', 'Next Monday', 2026, 3, 9)],
  ),
  _ParseCase(
    name: 'next tue',
    locale: 'en',
    input: 'Dentist next tue',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('next tue', 'Next Tuesday', 2026, 3, 3)],
  ),
  _ParseCase(
    name: 'next sun',
    locale: 'en',
    input: 'Dentist next sun',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('next sun', 'Next Sunday', 2026, 3, 8)],
  ),
  _ParseCase(
    name: 'in 3 days',
    locale: 'en',
    input: 'Dentist in 3 days',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('in 3 days', 'In 3 days', 2026, 3, 5)],
  ),
  _ParseCase(
    name: 'in 1 day singular',
    locale: 'en',
    input: 'Dentist in 1 day',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('in 1 day', 'In 1 day', 2026, 3, 3)],
  ),
  _ParseCase(
    name: 'for 90min',
    locale: 'en',
    input: 'Run for 90min',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('for 90min', '1 h 30 min', 90)],
  ),
  _ParseCase(
    name: 'bare 90min',
    locale: 'en',
    input: 'Run 90min',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('90min', '1 h 30 min', 90)],
  ),
  _ParseCase(
    name: 'for 1h',
    locale: 'en',
    input: 'Run for 1h',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('for 1h', '1 h', 60)],
  ),
  _ParseCase(
    name: 'bare 1h is duration shorthand',
    locale: 'en',
    input: 'Run 1h',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('1h', '1 h', 60)],
  ),
  _ParseCase(
    name: 'bare 1h30',
    locale: 'en',
    input: 'Run 1h30',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('1h30', '1 h 30 min', 90)],
  ),
  _ParseCase(
    name: 'for 2h',
    locale: 'en',
    input: 'Run for 2h',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('for 2h', '2 h', 120)],
  ),
  _ParseCase(
    name: '45min',
    locale: 'en',
    input: 'Run 45min',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('45min', '45 min', 45)],
  ),
  _ParseCase(
    name: 'daily repeat',
    locale: 'en',
    input: 'Gym daily',
    plainText: 'Gym',
    tokens: <_ExpectedToken>[_repeat('daily', 'Daily', 'FREQ=DAILY')],
  ),
  _ParseCase(
    name: 'weekdays repeat',
    locale: 'en',
    input: 'Gym weekdays',
    plainText: 'Gym',
    tokens: <_ExpectedToken>[_repeat('weekdays', 'Weekdays', 'FREQ=WEEKDAYS')],
  ),
  _ParseCase(
    name: 'weekly repeat',
    locale: 'en',
    input: 'Gym weekly',
    plainText: 'Gym',
    tokens: <_ExpectedToken>[_repeat('weekly', 'Weekly', 'FREQ=WEEKLY')],
  ),
  _ParseCase(
    name: 'monthly repeat',
    locale: 'en',
    input: 'Gym monthly',
    plainText: 'Gym',
    tokens: <_ExpectedToken>[_repeat('monthly', 'Monthly', 'FREQ=MONTHLY')],
  ),
  _ParseCase(
    name: 'yearly repeat',
    locale: 'en',
    input: 'Gym yearly',
    plainText: 'Gym',
    tokens: <_ExpectedToken>[_repeat('yearly', 'Yearly', 'FREQ=YEARLY')],
  ),
  _ParseCase(
    name: 'every day alias',
    locale: 'en',
    input: 'Gym every day',
    plainText: 'Gym',
    tokens: <_ExpectedToken>[_repeat('every day', 'Daily', 'FREQ=DAILY')],
  ),
  _ParseCase(
    name: 'tag',
    locale: 'en',
    input: 'Buy milk #groceries',
    plainText: 'Buy milk',
    tokens: <_ExpectedToken>[_tag('#groceries', '#groceries', 'groceries')],
  ),
  _ParseCase(
    name: 'tag is normalized to lowercase',
    locale: 'en',
    input: 'Buy milk #Groceries',
    plainText: 'Buy milk',
    tokens: <_ExpectedToken>[_tag('#Groceries', '#groceries', 'groceries')],
  ),
  _ParseCase(
    name: 'quoted tag keeps spaces',
    locale: 'en',
    input: 'Buy milk #"my tag"',
    plainText: 'Buy milk',
    tokens: <_ExpectedToken>[_tag('#"my tag"', '#my tag', 'my tag')],
  ),
  _ParseCase(
    name: 'list container',
    locale: 'en',
    input: 'Plan ~home',
    plainText: 'Plan',
    tokens: <_ExpectedToken>[_container('~home', '~home', 'home')],
  ),
  _ParseCase(
    name: 'at container',
    locale: 'en',
    input: 'Plan @work',
    plainText: 'Plan',
    tokens: <_ExpectedToken>[_container('@work', '@work', 'work')],
  ),
  _ParseCase(
    name: 'quoted container keeps spaces and case',
    locale: 'en',
    input: 'Plan @"Work List"',
    plainText: 'Plan',
    tokens: <_ExpectedToken>[
      _container('@"Work List"', '@Work List', 'Work List'),
    ],
  ),
  _ParseCase(
    name: 'priority -p1 is max',
    locale: 'en',
    input: 'Task -p1',
    plainText: 'Task',
    tokens: <_ExpectedToken>[_priority('-p1', 'P1', 4)],
  ),
  _ParseCase(
    name: 'priority -p4 is low',
    locale: 'en',
    input: 'Task -p4',
    plainText: 'Task',
    tokens: <_ExpectedToken>[_priority('-p4', 'P4', 1)],
  ),
  _ParseCase(
    name: 'priority -p3',
    locale: 'en',
    input: 'Task -p3',
    plainText: 'Task',
    tokens: <_ExpectedToken>[_priority('-p3', 'P3', 2)],
  ),
  _ParseCase(
    name: 'priority !3 alias',
    locale: 'en',
    input: 'Task !3',
    plainText: 'Task',
    tokens: <_ExpectedToken>[_priority('!3', 'P3', 2)],
  ),
  _ParseCase(
    name: 'priority !2 alias',
    locale: 'en',
    input: 'Task !2',
    plainText: 'Task',
    tokens: <_ExpectedToken>[_priority('!2', 'P2', 3)],
  ),
  _ParseCase(
    name: 'priority !4 alias',
    locale: 'en',
    input: 'Task !4',
    plainText: 'Task',
    tokens: <_ExpectedToken>[_priority('!4', 'P4', 1)],
  ),
  _ParseCase(
    name: 'priority !1 alias',
    locale: 'en',
    input: '!1',
    plainText: '',
    tokens: <_ExpectedToken>[_priority('!1', 'P1', 4)],
  ),
  _ParseCase(
    name: 'multiple tokens in one input',
    locale: 'en',
    input: 'Dentist tomorrow 14h for 1h #health @clinic',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[
      _date('tomorrow', 'Tomorrow', 2026, 3, 3),
      _time('14h', '14:00', 840),
      _duration('for 1h', '1 h', 60),
      _tag('#health', '#health', 'health'),
      _container('@clinic', '@clinic', 'clinic'),
    ],
  ),
  _ParseCase(
    name: 'tokens keep textual order when typed in reverse',
    locale: 'en',
    input: 'Dentist 14h tomorrow',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[
      _time('14h', '14:00', 840),
      _date('tomorrow', 'Tomorrow', 2026, 3, 3),
    ],
  ),
  _ParseCase(
    name: 'tokens earlier in the sentence are not stripped',
    locale: 'en',
    input: 'Tomorrow I will call the dentist',
    plainText: 'Tomorrow I will call the dentist',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'only trailing tokens are stripped',
    locale: 'en',
    input: 'Dentist tomorrow at 14h',
    plainText: 'Dentist tomorrow at',
    tokens: <_ExpectedToken>[_time('14h', '14:00', 840)],
  ),
  _ParseCase(
    name: 'punctuation blocks a trailing token',
    locale: 'en',
    input: 'Dentist tomorrow,',
    plainText: 'Dentist tomorrow,',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'empty input',
    locale: 'en',
    input: '',
    plainText: '',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'whitespace input',
    locale: 'en',
    input: '   ',
    plainText: '',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'malformed words',
    locale: 'en',
    input: 'tomorrowx 14hx',
    plainText: 'tomorrowx 14hx',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'out of range hour',
    locale: 'en',
    input: 'Dentist 99h',
    plainText: 'Dentist 99h',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'out of range colon time',
    locale: 'en',
    input: 'Dentist 25:99',
    plainText: 'Dentist 25:99',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'empty tag',
    locale: 'en',
    input: 'Dentist #',
    plainText: 'Dentist #',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'uppercase input is matched case-insensitively',
    locale: 'en',
    input: 'DENTIST TOMORROW 14H',
    plainText: 'DENTIST',
    tokens: <_ExpectedToken>[
      _date('TOMORROW', 'Tomorrow', 2026, 3, 3),
      _time('14H', '14:00', 840),
    ],
  ),
  _ParseCase(
    name: 'token-only input leaves empty plain text',
    locale: 'en',
    input: 'tomorrow',
    plainText: '',
    tokens: <_ExpectedToken>[_date('tomorrow', 'Tomorrow', 2026, 3, 3)],
  ),
  _ParseCase(
    name: 'trailing whitespace is ignored',
    locale: 'en',
    input: 'Dentist tomorrow 14h   ',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[
      _date('tomorrow', 'Tomorrow', 2026, 3, 3),
      _time('14h', '14:00', 840),
    ],
  ),
  _ParseCase(
    name: '12h with a space',
    locale: 'en',
    input: 'Dentist 2 pm',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_time('2 pm', '14:00', 840)],
  ),
  _ParseCase(
    name: 'for duration with a space before h',
    locale: 'en',
    input: 'Run for 1 h',
    plainText: 'Run',
    tokens: <_ExpectedToken>[_duration('for 1 h', '1 h', 60)],
  ),
  _ParseCase(
    name: 'weekday long form',
    locale: 'en',
    input: 'Dentist wednesday',
    plainText: 'Dentist',
    tokens: <_ExpectedToken>[_date('wednesday', 'Wednesday', 2026, 3, 4)],
  ),
];

final List<_ParseCase> _ptCases = <_ParseCase>[
  _ParseCase(
    name: 'dentista amanhã 14h',
    locale: 'pt',
    input: 'Dentista amanhã 14h',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[
      _date('amanhã', 'Amanhã', 2026, 3, 3),
      _time('14h', '14:00', 840),
    ],
  ),
  _ParseCase(
    name: 'hoje 9h',
    locale: 'pt',
    input: 'Dentista hoje 9h',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[
      _date('hoje', 'Hoje', 2026, 3, 2),
      _time('9h', '09:00', 540),
    ],
  ),
  _ParseCase(
    name: 'unaccented amanha and 14h30',
    locale: 'pt',
    input: 'Dentista amanha 14h30',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[
      _date('amanha', 'Amanhã', 2026, 3, 3),
      _time('14h30', '14:30', 870),
    ],
  ),
  _ParseCase(
    name: 'bare weekday segunda',
    locale: 'pt',
    input: 'Dentista segunda',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_date('segunda', 'segunda', 2026, 3, 2)],
  ),
  _ParseCase(
    name: 'próxima seg skips today',
    locale: 'pt',
    input: 'Dentista próxima seg',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[
      _date('próxima seg', 'Próxima segunda', 2026, 3, 9),
    ],
  ),
  _ParseCase(
    name: 'proximo domingo',
    locale: 'pt',
    input: 'Dentista proximo domingo',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[
      _date('proximo domingo', 'Próximo domingo', 2026, 3, 8),
    ],
  ),
  _ParseCase(
    name: 'quarta-feira long form',
    locale: 'pt',
    input: 'Dentista quarta-feira',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_date('quarta-feira', 'quarta', 2026, 3, 4)],
  ),
  _ParseCase(
    name: 'próxima segunda-feira long form',
    locale: 'pt',
    input: 'Dentista próxima segunda-feira',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[
      _date('próxima segunda-feira', 'Próxima segunda', 2026, 3, 9),
    ],
  ),
  _ParseCase(
    name: 'em 3 dias',
    locale: 'pt',
    input: 'Dentista em 3 dias',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_date('em 3 dias', 'Em 3 dias', 2026, 3, 5)],
  ),
  _ParseCase(
    name: 'em 1 dia singular',
    locale: 'pt',
    input: 'Dentista em 1 dia',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_date('em 1 dia', 'Em 1 dia', 2026, 3, 3)],
  ),
  _ParseCase(
    name: 'em 0 dias',
    locale: 'pt',
    input: 'Dentista em 0 dias',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_date('em 0 dias', 'Em 0 dias', 2026, 3, 2)],
  ),
  _ParseCase(
    name: 'por 90min',
    locale: 'pt',
    input: 'Correr por 90min',
    plainText: 'Correr',
    tokens: <_ExpectedToken>[_duration('por 90min', '1 h 30 min', 90)],
  ),
  _ParseCase(
    name: 'bare 90min',
    locale: 'pt',
    input: 'Correr 90min',
    plainText: 'Correr',
    tokens: <_ExpectedToken>[_duration('90min', '1 h 30 min', 90)],
  ),
  _ParseCase(
    name: 'bare 1h30',
    locale: 'pt',
    input: 'Correr 1h30',
    plainText: 'Correr',
    tokens: <_ExpectedToken>[_duration('1h30', '1 h 30 min', 90)],
  ),
  _ParseCase(
    name: 'por 2h',
    locale: 'pt',
    input: 'Correr por 2h',
    plainText: 'Correr',
    tokens: <_ExpectedToken>[_duration('por 2h', '2 h', 120)],
  ),
  _ParseCase(
    name: 'diário repeat',
    locale: 'pt',
    input: 'Academia diário',
    plainText: 'Academia',
    tokens: <_ExpectedToken>[_repeat('diário', 'Diário', 'FREQ=DAILY')],
  ),
  _ParseCase(
    name: 'diario unaccented repeat',
    locale: 'pt',
    input: 'Academia diario',
    plainText: 'Academia',
    tokens: <_ExpectedToken>[_repeat('diario', 'Diário', 'FREQ=DAILY')],
  ),
  _ParseCase(
    name: 'todo dia alias',
    locale: 'pt',
    input: 'Academia todo dia',
    plainText: 'Academia',
    tokens: <_ExpectedToken>[_repeat('todo dia', 'Diário', 'FREQ=DAILY')],
  ),
  _ParseCase(
    name: 'dias úteis repeat',
    locale: 'pt',
    input: 'Academia dias úteis',
    plainText: 'Academia',
    tokens: <_ExpectedToken>[
      _repeat('dias úteis', 'Dias úteis', 'FREQ=WEEKDAYS'),
    ],
  ),
  _ParseCase(
    name: 'semanal repeat',
    locale: 'pt',
    input: 'Academia semanal',
    plainText: 'Academia',
    tokens: <_ExpectedToken>[_repeat('semanal', 'Semanal', 'FREQ=WEEKLY')],
  ),
  _ParseCase(
    name: 'mensal repeat',
    locale: 'pt',
    input: 'Academia mensal',
    plainText: 'Academia',
    tokens: <_ExpectedToken>[_repeat('mensal', 'Mensal', 'FREQ=MONTHLY')],
  ),
  _ParseCase(
    name: 'anual repeat',
    locale: 'pt',
    input: 'Academia anual',
    plainText: 'Academia',
    tokens: <_ExpectedToken>[_repeat('anual', 'Anual', 'FREQ=YEARLY')],
  ),
  _ParseCase(
    name: 'tag',
    locale: 'pt',
    input: 'Comprar #mercado',
    plainText: 'Comprar',
    tokens: <_ExpectedToken>[_tag('#mercado', '#mercado', 'mercado')],
  ),
  _ParseCase(
    name: 'list container',
    locale: 'pt',
    input: 'Planejar ~casa',
    plainText: 'Planejar',
    tokens: <_ExpectedToken>[_container('~casa', '~casa', 'casa')],
  ),
  _ParseCase(
    name: 'at container',
    locale: 'pt',
    input: 'Tarefa @trabalho',
    plainText: 'Tarefa',
    tokens: <_ExpectedToken>[_container('@trabalho', '@trabalho', 'trabalho')],
  ),
  _ParseCase(
    name: 'priority -p2',
    locale: 'pt',
    input: 'Tarefa -p2',
    plainText: 'Tarefa',
    tokens: <_ExpectedToken>[_priority('-p2', 'P2', 3)],
  ),
  _ParseCase(
    name: 'priority !1',
    locale: 'pt',
    input: 'Tarefa !1',
    plainText: 'Tarefa',
    tokens: <_ExpectedToken>[_priority('!1', 'P1', 4)],
  ),
  _ParseCase(
    name: 'priority !4',
    locale: 'pt',
    input: 'Tarefa !4',
    plainText: 'Tarefa',
    tokens: <_ExpectedToken>[_priority('!4', 'P4', 1)],
  ),
  _ParseCase(
    name: 'multiple tokens in one input',
    locale: 'pt',
    input: 'Dentista amanhã 14h por 1h #saúde @clínica',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[
      _date('amanhã', 'Amanhã', 2026, 3, 3),
      _time('14h', '14:00', 840),
      _duration('por 1h', '1 h', 60),
      _tag('#saúde', '#saúde', 'saúde'),
      _container('@clínica', '@clínica', 'clínica'),
    ],
  ),
  _ParseCase(
    name: 'tokens earlier in the sentence are not stripped',
    locale: 'pt',
    input: 'Amanhã eu vou ao dentista',
    plainText: 'Amanhã eu vou ao dentista',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'malformed weekday',
    locale: 'pt',
    input: 'Dentista amanhãx',
    plainText: 'Dentista amanhãx',
    tokens: <_ExpectedToken>[],
  ),
  _ParseCase(
    name: 'spaced 24h time',
    locale: 'pt',
    input: 'Dentista 14 h',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_time('14 h', '14:00', 840)],
  ),
  _ParseCase(
    name: '12h pm time',
    locale: 'pt',
    input: 'Dentista 2pm',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_time('2pm', '14:00', 840)],
  ),
  _ParseCase(
    name: '12pm is noon',
    locale: 'pt',
    input: 'Dentista 12pm',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_time('12pm', '12:00', 720)],
  ),
  _ParseCase(
    name: '24h colon time',
    locale: 'pt',
    input: 'Dentista 14:45',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_time('14:45', '14:45', 885)],
  ),
  _ParseCase(
    name: '12am is midnight',
    locale: 'pt',
    input: 'Dentista 12am',
    plainText: 'Dentista',
    tokens: <_ExpectedToken>[_time('12am', '00:00', 0)],
  ),
];

void main() {
  _runParseCases('en', _enCases);
  _runParseCases('pt', _ptCases);

  group('scan', () {
    test('returns non-overlapping hits with exact spans', () {
      const text = 'Dentist tomorrow 14h';
      final hits = FabParser().scan(text, now: _now);
      expect(hits, hasLength(2));
      expect(hits[0].start, 8);
      expect(hits[0].end, 16);
      expect(text.substring(hits[0].start, hits[0].end), 'tomorrow');
      expect(hits[0].token.kind, ParsedTokenKind.date);
      expect(hits[0].token.label, 'Tomorrow');
      expect(hits[1].start, 17);
      expect(hits[1].end, 20);
      expect(text.substring(hits[1].start, hits[1].end), '14h');
      expect(hits[1].token.kind, ParsedTokenKind.time);
      expect(hits[1].token.value, 840);
    });

    test('spans multi-word tokens', () {
      const text = 'Call next mon for 90min in 3 days';
      final hits = FabParser().scan(text, now: _now);
      expect(_rawHits(text, hits), <String>[
        'next mon',
        'for 90min',
        'in 3 days',
      ]);
      expect(hits[0].start, 5);
      expect(hits[0].end, 13);
      expect(hits[1].start, 14);
      expect(hits[1].end, 23);
      expect(hits[2].start, 24);
      expect(hits[2].end, 33);
      expect(hits.map((hit) => hit.token.kind).toList(), <ParsedTokenKind>[
        ParsedTokenKind.date,
        ParsedTokenKind.duration,
        ParsedTokenKind.date,
      ]);
    });

    test('handles adjacent tokens without overlap', () {
      const text = 'for 90min 1h';
      final hits = FabParser().scan(text, now: _now);
      expect(_rawHits(text, hits), <String>['for 90min', '1h']);
      expect(hits[0].end, hits[1].start - 1);
      expect(hits[0].token.value, 90);
      expect(hits[1].token.value, 60);
    });

    test('matches a token at the end of the text', () {
      const text = 'tomorrow';
      final hits = FabParser().scan(text, now: _now);
      expect(hits, hasLength(1));
      expect(hits.single.start, 0);
      expect(hits.single.end, 8);
    });

    test('never matches mid-word', () {
      const inputs = <String>[
        'Dentisttomorrow',
        'x14h',
        'tomorrowx',
        'foo#tag',
        'nextmonday',
        '1h30x',
      ];
      for (final input in inputs) {
        expect(FabParser().scan(input, now: _now), isEmpty, reason: input);
      }
    });

    test('is case-insensitive for scan labels', () {
      const text = 'GYM DAILY #TAG';
      final hits = FabParser().scan(text, now: _now);
      expect(_rawHits(text, hits), <String>['DAILY', '#TAG']);
      expect(hits[0].token.label, 'Daily');
      expect(hits[1].token.label, '#tag');
    });
  });

  group('locale isolation', () {
    test('en parser ignores pt date words', () {
      final result = FabParser().parseAtCommit('Dentist amanhã', now: _now);
      expect(result.tokens, isEmpty);
      expect(result.plainText, 'Dentist amanhã');
    });

    test('pt parser ignores en date words', () {
      final result = FabParser(locale: 'pt')
          .parseAtCommit('Dentista tomorrow', now: _now);
      expect(result.tokens, isEmpty);
      expect(result.plainText, 'Dentista tomorrow');
    });

    test('pt-BR locale tag is accepted', () {
      final result = FabParser(locale: 'pt-BR')
          .parseAtCommit('Dentista amanhã', now: _now);
      expect(result.tokens, hasLength(1));
      expect(result.tokens.single.label, 'Amanhã');
    });
  });

  group('robustness', () {
    test('never throws on malformed input', () {
      const inputs = <String>[
        '',
        '   ',
        '##',
        '@',
        '~',
        'in days',
        'em dias',
        'next',
        'próxima',
        '999999999999999999999h',
        '99:99',
        'for',
        'por min',
        '!9',
        '-p9',
        'Dentist tomorrow,',
        '#',
        '@"',
        '1h99',
        '24h',
      ];
      for (final input in inputs) {
        expect(
          () => FabParser().parseAtCommit(input, now: _now),
          returnsNormally,
          reason: input,
        );
        expect(
          () => FabParser(locale: 'pt').scan(input, now: _now),
          returnsNormally,
          reason: input,
        );
      }
    });

    test('does not mutate earlier text or add separators', () {
      final result = FabParser().parseAtCommit(
        '  Dentist  tomorrow   at   14h  ',
        now: _now,
      );
      expect(result.plainText, '  Dentist  tomorrow   at');
      expect(result.tokens, hasLength(1));
      expect(result.tokens.single.raw, '14h');
    });
  });
}

void _runParseCases(String groupName, List<_ParseCase> cases) {
  group('parseAtCommit $groupName', () {
    for (final parseCase in cases) {
      test(parseCase.name, () {
        final result = FabParser(locale: parseCase.locale)
            .parseAtCommit(parseCase.input, now: _now);
        expect(result.plainText, parseCase.plainText);
        expect(result.tokens, hasLength(parseCase.tokens.length));
        for (var index = 0; index < parseCase.tokens.length; index++) {
          final actual = result.tokens[index];
          final expected = parseCase.tokens[index];
          expect(actual.kind, expected.kind, reason: 'kind at $index');
          expect(actual.raw, expected.raw, reason: 'raw at $index');
          expect(actual.label, expected.label, reason: 'label at $index');
          expect(actual.value, expected.value, reason: 'value at $index');
        }
      });
    }
  });
}

List<String> _rawHits(String text, List<FabTokenHit> hits) =>
    hits.map((hit) => text.substring(hit.start, hit.end)).toList();
