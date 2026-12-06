import 'package:ephemeron/core/db/db_provider.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/data/repositories/event_repository.dart';
import 'package:ephemeron/data/repositories/note_repository.dart';
import 'package:ephemeron/data/repositories/occurrence_repository.dart';
import 'package:ephemeron/features/notes/presentation/markdown_editing_controller.dart';
import 'package:ephemeron/features/notes/presentation/markdown_preview.dart';
import 'package:ephemeron/features/notes/presentation/note_editor_screen.dart';
import 'package:ephemeron/features/notes/presentation/notes_screen.dart';
import 'package:ephemeron/features/settings/application/settings_providers.dart';
import 'package:ephemeron/features/settings/data/settings_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fixtures.dart';

List<TextSpan> _flatten(TextSpan span) {
  final out = <TextSpan>[];
  void walk(InlineSpan node) {
    if (node is TextSpan) {
      if (node.text != null) out.add(node);
      for (final child in node.children ?? const <InlineSpan>[]) {
        walk(child);
      }
    }
  }

  walk(span);
  return out;
}

Future<void> _pumpNotes(
  WidgetTester tester,
  AppDatabase db, {
  bool reducedMotion = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reducedMotion),
            child: const NotesScreen(),
          ),
        ),
      ),
    ),
  );
  await settle(tester);
}

void main() {
  late AppDatabase db;
  setUpAll(() => db = newTestDb());
  setUp(() => resetTestDb(db));
  tearDownAll(() => db.close());
  testWidgets('opens in Read mode and edits one inline-styled body field', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(
      title: 'Read me',
      body: '# Heading\n\nHello **world**',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: MaterialApp(home: NoteEditorScreen(noteId: id)),
      ),
    );
    await settle(tester);

    // Read mode renders the body and shows the title as a heading.
    expect(find.text('Read me'), findsOneWidget);
    expect(find.byType(MarkdownPreview), findsOneWidget);
    expect(find.text('Heading'), findsOneWidget);
    expect(find.byTooltip('Edit'), findsOneWidget);
    expect(find.byKey(const Key('note-body')), findsNothing);

    await tester.tap(find.byTooltip('Edit'));
    await tester.pump();

    expect(find.byTooltip('Read'), findsOneWidget);
    expect(find.byKey(const Key('note-title')), findsOneWidget);
    final body = find.byKey(const Key('note-body'));
    expect(body, findsOneWidget);
    // Edit mode is one field; the old split preview pane is gone.
    expect(find.byKey(const Key('note-live-preview')), findsNothing);
    expect(find.byType(MarkdownPreview), findsNothing);

    await tester.enterText(body, '# Live\n\nTyped **now**');
    await tester.pump();

    final field = tester.widget<TextField>(body);
    expect(field.controller, isA<MarkdownEditingController>());
    expect(field.keyboardType, TextInputType.multiline);
    expect(field.textInputAction, TextInputAction.newline);
    final controller = field.controller! as MarkdownEditingController;
    final span = controller.buildTextSpan(
      context: tester.element(body),
      style: DefaultTextStyle.of(tester.element(body)).style,
      withComposing: false,
    );
    expect(_flatten(span).map((s) => s.text).join(), controller.text);
    expect(
      _flatten(
        span,
      ).any((s) => s.text == 'now' && s.style?.fontWeight == FontWeight.bold),
      isTrue,
    );

    await tester.tap(find.byTooltip('Read'));
    await tester.pump();
    expect(find.byTooltip('Edit'), findsOneWidget);
    expect(find.byType(MarkdownPreview), findsOneWidget);
    expect(find.byKey(const Key('note-body')), findsNothing);

    // Autosave flushes the latest text; leaving the screen also flushes.
    await tester.pump(const Duration(seconds: 1));
    final saved = await repo.getNote(id);
    expect(saved!.body, contains('Typed **now**'));

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('typing then back saves and closes exactly once', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(title: 'Back test');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => NoteEditorScreen(noteId: id),
                    ),
                  ),
                  child: const Text('Open note'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open note'));
    await settle(tester);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pump();

    await tester.enterText(
      find.byKey(const Key('note-body')),
      'Saved on the way out',
    );
    await tester.pump();

    await tester.pageBack();
    await settle(tester);

    expect(find.text('Open note'), findsOneWidget);
    expect(find.byType(NoteEditorScreen), findsNothing);
    final saved = await repo.getNote(id);
    expect(saved!.body, 'Saved on the way out');

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('shows a missing linked event indicator for a deleted event', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: null);
    final events = EventRepository(db, OccurrenceRepository(db));
    final calendar = await events.createCalendar('C');
    final eventId = await events.createEvent(
      calendarId: calendar,
      title: 'Meeting',
    );
    final id = await repo.createNote(
      title: 'Prep',
      body: 'notes',
      linkedEventId: eventId,
    );
    await events.deleteEvent(eventId);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: MaterialApp(home: NoteEditorScreen(noteId: id)),
      ),
    );
    await settle(tester);

    expect(find.text('Linked event not found'), findsOneWidget);
    expect(find.byKey(const Key('linked-event-missing')), findsOneWidget);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('preview keeps single and hard line breaks', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownPreview(body: 'alpha\nbeta\n\ngamma  \ndelta'),
        ),
      ),
    );
    final paragraphs = find.descendant(
      of: find.byType(MarkdownPreview),
      matching: find.byType(RichText),
    );
    expect(paragraphs, findsNWidgets(2));
    expect(
      tester
          .widgetList<RichText>(paragraphs)
          .map((r) => r.text.toPlainText())
          .toList(),
      ['alpha\nbeta', 'gamma\ndelta'],
    );
    // Two rendered lines per paragraph, not one collapsed line.
    expect(tester.getSize(paragraphs.at(0)).height, greaterThan(24));
    expect(tester.getSize(paragraphs.at(1)).height, greaterThan(24));
  });

  testWidgets('preview normalizes CRLF/CR and keeps backslash breaks', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownPreview(body: 'one\r\ntwo\rthree\\\nfour'),
        ),
      ),
    );
    final paragraphs = find.descendant(
      of: find.byType(MarkdownPreview),
      matching: find.byType(RichText),
    );
    expect(paragraphs, findsOneWidget);
    expect(
      tester.widget<RichText>(paragraphs).text.toPlainText(),
      'one\ntwo\nthree\nfour',
    );
  });

  testWidgets('typed single newlines render as line breaks in Read mode', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(title: 'Breaks');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: MaterialApp(home: NoteEditorScreen(noteId: id)),
      ),
    );
    await settle(tester);

    await tester.tap(find.byTooltip('Edit'));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('note-body')),
      'first line\nsecond line',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Read'));
    await tester.pump();

    final paragraphs = find.descendant(
      of: find.byType(MarkdownPreview),
      matching: find.byType(RichText),
    );
    expect(paragraphs, findsOneWidget);
    final text = tester.widget<RichText>(paragraphs).text.toPlainText();
    expect(text, 'first line\nsecond line');
    // Two rendered lines, not one collapsed line.
    expect(tester.getSize(paragraphs).height, greaterThan(24));

    await tester.pump(const Duration(seconds: 1));
    final saved = await repo.getNote(id);
    expect(saved!.body, 'first line\nsecond line');

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('preview keeps paragraphs, list items and bold on new lines', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownPreview(
            body:
                'alpha\nbeta\n\n- one\n  continued\n- two\n\n'
                '**bold one\nbold two**',
          ),
        ),
      ),
    );
    final richTexts = tester
        .widgetList<RichText>(
          find.descendant(
            of: find.byType(MarkdownPreview),
            matching: find.byType(RichText),
          ),
        )
        .map((r) => r.text.toPlainText())
        .toList();
    expect(richTexts, contains('alpha\nbeta'));
    expect(richTexts, contains('bold one\nbold two'));
    expect(find.text('- one\ncontinued'), findsOneWidget);
    expect(find.text('- two'), findsOneWidget);
  });

  testWidgets('preview normalizes Unicode line and paragraph separators', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: MarkdownPreview(body: 'one\u2028two\u2029three')),
      ),
    );
    final paragraph = find.descendant(
      of: find.byType(MarkdownPreview),
      matching: find.byType(RichText),
    );
    expect(paragraph, findsOneWidget);
    expect(
      tester.widget<RichText>(paragraph).text.toPlainText(),
      'one\ntwo\nthree',
    );
  });

  testWidgets('preview leaves fenced code blocks unchanged', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownPreview(
            body: 'before\n\n```dart\nline one\nline two\n```\n\nafter',
          ),
        ),
      ),
    );
    final code = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(MarkdownPreview),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data)
        .whereType<String>()
        .firstWhere((t) => t.contains('line one'));
    expect(code, contains('line one\nline two'));
    expect(code, isNot(contains('line one  ')));
    expect(code, isNot(contains('line two  ')));
  });

  test('preprocessing leaves indented code blocks verbatim', () {
    expect(
      prepareMarkdownForRender(
        'before\n\n    line one\n    line two\n\nafter\nnext',
      ).split('\n'),
      ['before  ', '', '    line one', '    line two', '', 'after  ', 'next  '],
    );
  });

  test('preprocessing keeps nested fences inside longer fences', () {
    expect(
      prepareMarkdownForRender('````\n```dart\ncode\n```\n````\nafter\nnext')
          .split('\n'),
      ['````', '```dart', 'code', '```', '````', 'after  ', 'next  '],
    );
  });

  test('preprocessing closes fences with longer markers', () {
    expect(
      prepareMarkdownForRender('```\ncode\n`````\nafter\nnext').split('\n'),
      ['```', 'code', '`````', 'after  ', 'next  '],
    );
  });

  test('preprocessing preserves literal markup in code blocks', () {
    const indented = '    <b>not bold</b>\n    *not italic*';
    expect(prepareMarkdownForRender(indented), indented);
    const fenced = '```html\n<b>not bold</b>\n*not italic*\n```';
    expect(prepareMarkdownForRender(fenced), fenced);
  });

  testWidgets('preview renders literal markup in code blocks as text', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownPreview(
            body: '```html\n<b>not bold</b>\n*not italic*\n```',
          ),
        ),
      ),
    );
    final code = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(MarkdownPreview),
            matching: find.byType(Text),
          ),
        )
        .firstWhere((t) => t.data?.contains('not bold') ?? false);
    expect(code.data, contains('&lt;b&gt;not bold&lt;/b&gt;'));
    expect(code.data, contains('*not italic*'));
    expect(code.style?.fontWeight, isNot(FontWeight.bold));
  });

  testWidgets('note row removal fades out and settles', (tester) async {
    SharedPreferences.setMockInitialValues({'notes.viewMode': 'list'});
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(title: 'Fade me');
    await _pumpNotes(tester, db);
    expect(find.text('Fade me'), findsOneWidget);

    await repo.trashNote(id);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('Fade me'), findsOneWidget);

    await settle(tester);
    expect(find.text('Fade me'), findsNothing);
    expect(find.text('No notes here'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('reduced motion removes a note row without pending frames', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'notes.viewMode': 'list'});
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(title: 'Instant removal');
    await _pumpNotes(tester, db, reducedMotion: true);
    expect(find.text('Instant removal'), findsOneWidget);

    await tester.runAsync(() => repo.trashNote(id));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 1));

    expect(find.text('Instant removal'), findsNothing);
    expect(find.text('No notes here'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  });

  test(
    'rewriteSingleCharShortcuts rewrites single-character inline shortcuts',
    () {
      expect(rewriteSingleCharShortcuts('*x*'), '**x**');
      expect(rewriteSingleCharShortcuts('_x_'), '*x*');
      expect(rewriteSingleCharShortcuts('~x~'), '~~x~~');
      expect(rewriteSingleCharShortcuts('**x**'), '**x**');
      expect(rewriteSingleCharShortcuts('__x__'), '__x__');
      expect(rewriteSingleCharShortcuts('~~x~~'), '~~x~~');
      expect(rewriteSingleCharShortcuts('***x***'), '***x***');
      expect(rewriteSingleCharShortcuts('___x___'), '___x___');
      expect(rewriteSingleCharShortcuts('`*x*`'), '`*x*`');
      expect(rewriteSingleCharShortcuts('`_x_`'), '`_x_`');
      expect(rewriteSingleCharShortcuts('`~x~`'), '`~x~`');
      expect(rewriteSingleCharShortcuts('[*x*](url)'), '[*x*](url)');
      expect(
        rewriteSingleCharShortcuts('[a](https://example.com/*x*)'),
        '[a](https://example.com/*x*)',
      );
      expect(
        rewriteSingleCharShortcuts('https://example.com/*x*'),
        'https://example.com/*x*',
      );
      expect(rewriteSingleCharShortcuts('[*x*][ref]'), '[*x*][ref]');
      expect(rewriteSingleCharShortcuts('a*b'), 'a*b');
      expect(rewriteSingleCharShortcuts('**'), '**');
    },
  );

  test(
    'rewriteSingleCharShortcuts leaves fenced and indented code verbatim',
    () {
      const fenced = '```\n*x*\n_x_\n~x~\n```';
      expect(rewriteSingleCharShortcuts(fenced), fenced);
      const fencedTilde = '~~~\n*x*\n~~~';
      expect(rewriteSingleCharShortcuts(fencedTilde), fencedTilde);
      const indented = 'before\n\n    *x*\n    _x_\n\nafter';
      expect(rewriteSingleCharShortcuts(indented), indented);
    },
  );

  test('prepareMarkdownForRender rewrites shortcuts and keeps hard breaks', () {
    final out = prepareMarkdownForRender('*x*\n_y_\n~z~\n```\n*c*\n```');
    final lines = out.split('\n');
    expect(lines[0], '**x**  ');
    expect(lines[1], '*y*  ');
    expect(lines[2], '~~z~~  ');
    expect(lines[3], '```');
    expect(lines[4], '*c*');
    expect(lines[5], '```');
  });

  testWidgets('mixed note preview renders single-character shortcuts', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownPreview(
            body: '*bold* _italic_ ~strike~ **alsobold** __underscorebold__ ~~tildestrike~~ `*x*` [a](https://example.com/*x*)',
          ),
        ),
      ),
    );
    final spans = <TextSpan>[];
    for (final r in tester.widgetList<RichText>(
      find.descendant(
        of: find.byType(MarkdownPreview),
        matching: find.byType(RichText),
      ),
    )) {
      spans.addAll(_flatten(r.text as TextSpan));
    }
    bool has(String text, bool Function(TextSpan) pred) =>
        spans.any((s) => s.text == text && pred(s));
    expect(has('bold', (s) => s.style?.fontWeight == FontWeight.bold), isTrue);
    expect(
      has('italic', (s) => s.style?.fontStyle == FontStyle.italic),
      isTrue,
    );
    expect(
      has('strike', (s) => s.style?.decoration == TextDecoration.lineThrough),
      isTrue,
    );
    expect(
      has('alsobold', (s) => s.style?.fontWeight == FontWeight.bold),
      isTrue,
    );
    expect(
      has('underscorebold', (s) => s.style?.fontWeight == FontWeight.bold),
      isTrue,
    );
    expect(
      has(
        'tildestrike',
        (s) => s.style?.decoration == TextDecoration.lineThrough,
      ),
      isTrue,
    );
    expect(
      spans.any(
        (s) => s.text == '*x*' && s.style?.fontWeight != FontWeight.bold,
      ),
      isTrue,
    );
    expect(
      spans.map((s) => s.text).join(),
      contains('https://example.com/*x*'),
    );
  });

  testWidgets('editing the body updates derived hashtags', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final repo = NoteRepository(db, attachmentDir: null);
    final id = await repo.createNote(title: 'Hashtags', body: 'plain');
    expect(await repo.noteTagIds(id), isEmpty);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWith(
            (ref) async => SettingsRepository(prefs),
          ),
        ],
        child: MaterialApp(home: NoteEditorScreen(noteId: id)),
      ),
    );
    await settle(tester);

    await tester.tap(find.byTooltip('Edit'));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('note-body')),
      'plain text #editor #notes-app',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    var tags = await db.select(db.tags).get();
    expect(tags.map((t) => t.name).toSet(), {'editor', 'notes-app'});
    expect((await repo.noteTagIds(id)), hasLength(2));
    // The body keeps the typed hashtags verbatim.
    expect((await repo.getNote(id))!.body, 'plain text #editor #notes-app');

    await tester.enterText(find.byKey(const Key('note-body')), 'plain text');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(await repo.noteTagIds(id), isEmpty);

    await tester.pumpWidget(Container());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  });
}
