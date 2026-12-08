import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/html_markdown.dart';
import 'package:ephemeron/features/sync/data/onenote/native_tags.dart';
import 'package:ephemeron/features/sync/data/onenote/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal fake implementing the required request client surface.
class _FakeGraph implements MicrosoftGraphClient, MicrosoftGraphRequestClient {
  @override
  Future<MsIdentity> getMe() async => const MsIdentity(id: 'u');
  @override
  Future<List<MsCalendar>> listCalendars() async => const [];
  @override
  Future<List<MsEvent>> calendarView(
    DateTime startUtc,
    DateTime endUtc, {
    String? calendarId,
  }) async => const [];
  @override
  Future<List<MsTodoList>> listTodoLists() async => const [];
  @override
  Future<List<MsTodoTask>> listTodoTasks(String listId) async => const [];
  @override
  Future<Map<String, dynamic>> requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async => <String, dynamic>{};
  @override
  Future<String> requestText(
    String method,
    String path, {
    String? body,
    String? contentType,
    Map<String, String>? headers,
  }) async => '';
}

void main() {
  late AppDatabase db;
  late OneNoteNativeTagsModule module;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    module = OneNoteNativeTagsModule(db, _FakeGraph(), 'acct@example.com');
  });

  tearDown(() async {
    await db.close();
  });

  test('to-do checked/unchecked round-trip (HTML -> rows -> HTML)', () async {
    const html =
        '<html><body>'
        '<ul>'
        '<li data-tag="toDo:unchecked">buy milk</li>'
        '<li data-tag="toDo:checked">done item</li>'
        '</ul>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p1');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(2));
    expect(todos[0].status, 'unchecked');
    expect(todos[1].status, 'completed');
    expect(todos.every((t) => t.pageId == 'p1'), isTrue);

    final emitted = await module.emit(html, tags);
    expect(emitted, contains('toDo:unchecked'));
    expect(emitted, contains('toDo:checked'));
    // No body text lost.
    expect(emitted, contains('buy milk'));
    expect(emitted, contains('done item'));

    // Re-parse is stable.
    final reparsed = await module.parse(emitted, pageId: 'p1');
    final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
    expect(reparsedTodos.map((t) => t.status).toList(), [
      'unchecked',
      'completed',
    ]);
  });

  test('to-do maps to Markdown checkboxes via converter conventions', () async {
    const html =
        '<ul>'
        '<li data-tag="toDo:unchecked">open</li>'
        '<li data-tag="toDo:checked">closed</li>'
        '</ul>';

    final tags = await module.parse(html, pageId: 'p2');
    final emitted = await module.emit(html, tags);
    final md = htmlToMarkdown(emitted);
    expect(md, contains('- [ ] open'));
    expect(md, contains('- [x] closed'));

    // Markdown -> HTML (converter) produces checkbox form the module parses.
    const md2 = '- [ ] alpha\n- [x] beta';
    final html2 = markdownToHtml(md2);
    expect(html2, contains('toDo:unchecked'));
    expect(html2, contains('toDo:checked'));
    final tags2 = await module.parse(html2, pageId: 'p2');
    final todos2 = tags2.where((t) => t.tag == 'to-do').toList();
    expect(todos2.map((t) => t.status).toList(), ['unchecked', 'completed']);
  });

  test('important/starred/custom parse', () async {
    const html =
        '<html><body>'
        '<p data-tag="important">Watch this</p>'
        '<p data-tag="starred">Star me</p>'
        '<one:Tag index="2" type="custom" name="ProjectX" />'
        '<p>plain</p>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p3');
    expect(tags.any((t) => t.tag == 'important'), isTrue);
    expect(tags.any((t) => t.tag == 'starred'), isTrue);
    final custom = tags.firstWhere(
      (t) => t.tag == 'custom' || t.tag.startsWith('custom:'),
    );
    expect(custom.label, 'ProjectX');
    expect(custom.rawJson, isNotNull);

    final emitted = await module.emit(html, tags);
    expect(emitted, contains('important'));
    expect(emitted, contains('starred'));
    expect(emitted, contains('ProjectX'));
  });

  test('unknown tag preserved in rawJson and re-emitted', () async {
    const unknown =
        '<one:Tag index="99" type="weird-future-tag" completed="maybe" />';
    const html = '<html><body><p>hi</p>$unknown</body></html>';

    final tags = await module.parse(html, pageId: 'p4');
    final unknownTag = tags.firstWhere(
      (t) => t.rawJson != null && t.rawJson!.contains('weird-future-tag'),
    );
    expect(unknownTag.tag, 'unknown');
    expect(unknownTag.rawJson, contains('weird-future-tag'));
    expect(unknownTag.rawJson, contains('maybe'));

    final emitted = await module.emit(html, tags);
    // Verbatim re-emission of the unknown element.
    expect(emitted, contains('weird-future-tag'));
    expect(emitted, contains('index="99"'));
    expect(emitted, contains('completed="maybe"'));
  });

  test(
    'body hashtags untouched (no native-tag rows, body unchanged)',
    () async {
      const html = '<p>Meeting notes #work #urgent not a tag</p>';
      const body = 'Meeting notes #work #urgent not a tag';

      final tags = await module.parse(html, pageId: 'p5');
      expect(tags, isEmpty);

      final emitted = await module.emit(html, tags);
      expect(emitted, html);
      // Ensure we did not invent tags from markdown body text either.
      final tagsFromMd = await module.parse(body, pageId: 'p5');
      expect(tagsFromMd, isEmpty);
    },
  );

  test('ink block with tags passes through unmodified', () async {
    const ink =
        '<one:InkDrawing><one:InkStroke points="0,0 1,1"/></one:InkDrawing>';
    const html =
        '<html><body>'
        '<p data-tag="important">Tagged</p>'
        '$ink'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p6');
    expect(tags.any((t) => t.tag == 'important'), isTrue);

    final emitted = await module.emit(html, tags);
    expect(emitted, contains(ink));
    expect(emitted, contains('Tagged'));
  });

  test('one:Tag to-do completed true/false and attribute casing', () async {
    const html =
        '<html><body>'
        '<one:Tag index="0" TYPE="TO-DO" COMPLETED="true" />'
        '<one:Tag index="1" type="to-do" completed="false" />'
        '<p>text</p>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p7');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(2));
    expect(todos[0].status, 'completed');
    expect(todos[1].status, 'unchecked');

    final emitted = await module.emit(html, tags);
    expect(emitted, contains('completed="true"'));
    expect(emitted, contains('completed="false"'));
    // No orphan closing tags introduced.
    expect(emitted.contains('</one:Tag>'), isFalse);
  });

  test('duplicate identical tags produce separate rows', () async {
    const html =
        '<html><body>'
        '<ul>'
        '<li data-tag="toDo:unchecked">first</li>'
        '<li data-tag="toDo:unchecked">second</li>'
        '</ul>'
        '<one:Tag index="0" type="important" />'
        '<one:Tag index="0" type="important" />'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p8');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    final importants = tags.where((t) => t.tag == 'important').toList();
    expect(todos, hasLength(2));
    expect(importants, hasLength(2));
    // IDs are deterministic per position.
    expect(tags.map((t) => t.id).toSet().length, tags.length);

    final emitted = await module.emit(html, tags);
    final reparsed = await module.parse(emitted, pageId: 'p8');
    expect(reparsed.where((t) => t.tag == 'to-do').length, 2);
    expect(reparsed.where((t) => t.tag == 'important').length, 2);
  });

  test('malformed one:Tag is ignored (no phantom row)', () async {
    const html =
        '<html><body>'
        '<one:Tag index=x'
        '<p data-tag="important">ok</p>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p9');
    expect(tags.any((t) => t.tag == 'unknown'), isFalse);
    expect(tags.where((t) => t.tag == 'important').length, 1);
  });

  test('paired one:Tag preserves inner content and emits no orphan close', () async {
    const html =
        '<html><body>'
        '<one:Tag index="0" type="to-do" completed="false">inner text</one:Tag>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p10');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(1));
    expect(todos.first.status, 'unchecked');

    final emitted = await module.emit(html, tags);
    expect(emitted, contains('inner text'));
    // The paired element must be re-emitted coherently (no orphan </one:Tag>).
    expect(emitted.contains('</one:Tag>'), isTrue);
    // Exactly one closing tag for the one paired element.
    expect('</one:Tag>'.allMatches(emitted).length, 1);
    expect('<one:Tag'.allMatches(emitted).length, 1);
  });

  test('emit does not lose data-tag row when carrier is missing', () async {
    const original =
        '<html><body><p data-tag="important">Watch this</p></body></html>';
    final tags = await module.parse(original, pageId: 'p11');
    expect(tags.any((t) => t.tag == 'important'), isTrue);

    // HTML no longer has the carrier.
    const htmlWithoutCarrier = '<html><body><p>Watch this</p></body></html>';
    final emitted = await module.emit(htmlWithoutCarrier, tags);
    expect(emitted, contains('important'));

    final reparsed = await module.parse(emitted, pageId: 'p11');
    expect(reparsed.any((t) => t.tag == 'important'), isTrue);
  });

  test('checkbox checked input inside element is detected', () async {
    const html =
        '<html><body>'
        '<ul>'
        '<li data-tag="toDo:checked"><input type="checkbox" checked></li>'
        '<li data-tag="toDo:unchecked"><input type="checkbox"></li>'
        '</ul>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p12');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(2));
    expect(todos[0].status, 'completed');
    expect(todos[1].status, 'unchecked');
  });

  test(
    'adjacent carriers do not bleed checkbox state across elements',
    () async {
      const html =
          '<html><body><ul>'
          '<li data-tag="toDo:unchecked">a</li>'
          '<li data-tag="toDo:checked"><input type="checkbox" checked="checked">b</li>'
          '</ul></body></html>';

      final tags = await module.parse(html, pageId: 'p13');
      final todos = tags.where((t) => t.tag == 'to-do').toList();
      expect(todos, hasLength(2));
      expect(todos[0].status, 'unchecked');
      expect(todos[1].status, 'completed');
    },
  );

  test('mixed one:Tag and data-tag carriers keep positional mapping', () async {
    const html =
        '<html><body>'
        '<one:Tag type="to-do" completed="true" />'
        '<li data-tag="toDo:unchecked">open</li>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p14');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos.map((t) => t.status).toList(), ['completed', 'unchecked']);

    final emitted = await module.emit(html, tags);
    expect(emitted, contains('toDo:unchecked'));
    final reparsed = await module.parse(emitted, pageId: 'p14');
    final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
    expect(reparsedTodos.map((t) => t.status).toList(), [
      'completed',
      'unchecked',
    ]);
  });

  test('alias to-do types do not duplicate on emit', () async {
    const html =
        '<html><body>'
        '<one:Tag index="0" type="todo" completed="false" />'
        '<one:Tag index="1" type="task" completed="true" />'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p15');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(2));
    expect(todos[0].status, 'unchecked');
    expect(todos[1].status, 'completed');

    final emitted = await module.emit(html, tags);
    expect('<one:Tag'.allMatches(emitted).length, 2);
    expect('</one:Tag>'.allMatches(emitted).length, 0);
    final reparsed = await module.parse(emitted, pageId: 'p15');
    final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
    expect(reparsedTodos, hasLength(2));
    expect(reparsedTodos.map((t) => t.status).toList(), [
      'unchecked',
      'completed',
    ]);
  });

  test('div data-tag carrier status flip is written', () async {
    const html =
        '<html><body><div data-tag="toDo:unchecked">task</div></body></html>';

    final tags = await module.parse(html, pageId: 'p16');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(1));
    expect(todos.first.status, 'unchecked');

    final flipped = <OneNotePageTagModel>[
      OneNotePageTagModel(
        id: todos.first.id,
        pageId: 'p16',
        tag: 'to-do',
        status: 'completed',
        rawJson: todos.first.rawJson,
      ),
    ];
    final emitted = await module.emit(html, flipped);
    expect(emitted, contains('toDo:checked'));
    final reparsed = await module.parse(emitted, pageId: 'p16');
    final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
    expect(reparsedTodos, hasLength(1));
    expect(reparsedTodos.first.status, 'completed');
  });

  test('entity-encoded attributes round-trip without drift', () async {
    const html =
        '<html><body>'
        '<one:Tag index="0" type="to-do" completed="false" name="A&amp;B&quot;C" />'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p17');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(1));
    expect(todos.first.label, 'A&B"C');

    final emitted1 = await module.emit(html, tags);
    expect(emitted1, contains('A&amp;B&quot;C'));
    expect(emitted1, isNot(contains('&amp;amp;')));
    expect(emitted1, isNot(contains('&amp;quot;')));

    final reparsed = await module.parse(emitted1, pageId: 'p17');
    final emitted2 = await module.emit(emitted1, reparsed);
    expect(emitted2, contains('A&amp;B&quot;C'));
    expect(emitted2, isNot(contains('&amp;amp;')));
  });

  test('nested ul/li carriers keep checkbox ownership per carrier', () async {
    const html =
        '<html><body><ul>'
        '<li data-tag="toDo:unchecked">parent'
        '<ul><li data-tag="toDo:checked"><input type="checkbox" checked="checked">child</li></ul>'
        '</li></ul></body></html>';

    final tags = await module.parse(html, pageId: 'p18');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(2));
    expect(todos.map((t) => t.status).toList(), ['unchecked', 'completed']);

    final emitted = await module.emit(html, tags);
    final reparsed = await module.parse(emitted, pageId: 'p18');
    final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
    expect(reparsedTodos.map((t) => t.status).toList(), [
      'unchecked',
      'completed',
    ]);
    expect(emitted, contains('checked="checked"'));
  });

  test('nested div/span carriers do not bleed checkbox state', () async {
    const html =
        '<html><body>'
        '<div data-tag="toDo:unchecked">outer '
        '<span data-tag="toDo:checked"><input type="checkbox" checked>inner</span>'
        '</div></body></html>';

    final tags = await module.parse(html, pageId: 'p19');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos.map((t) => t.status).toList(), ['unchecked', 'completed']);

    final emitted = await module.emit(html, tags);
    final reparsed = await module.parse(emitted, pageId: 'p19');
    expect(
      reparsed.where((t) => t.tag == 'to-do').map((t) => t.status).toList(),
      ['unchecked', 'completed'],
    );
  });

  test(
    'nested one:Tag inside data-tag carrier does not claim outer input',
    () async {
      const html =
          '<html><body>'
          '<li data-tag="toDo:unchecked">'
          '<one:Tag index="0" type="to-do" completed="true" />'
          'text<input type="checkbox">'
          '</li>'
          '</body></html>';

      final tags = await module.parse(html, pageId: 'p20');
      final todos = tags.where((t) => t.tag == 'to-do').toList();
      expect(todos, hasLength(2));
      expect(todos.map((t) => t.status).toList(), ['unchecked', 'completed']);

      final emitted = await module.emit(html, tags);
      final reparsed = await module.parse(emitted, pageId: 'p20');
      final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
      expect(reparsedTodos.map((t) => t.status).toList(), [
        'unchecked',
        'completed',
      ]);
    },
  );

  test('partial carriers inject fallback markers for remaining rows', () async {
    const html =
        '<html><body><li data-tag="toDo:unchecked">one</li></body></html>';
    final tags = await module.parse(html, pageId: 'p21');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(1));

    final three = <OneNotePageTagModel>[
      OneNotePageTagModel(
        id: 'a',
        pageId: 'p21',
        tag: 'to-do',
        status: 'unchecked',
        rawJson: todos.first.rawJson,
      ),
      OneNotePageTagModel(
        id: 'b',
        pageId: 'p21',
        tag: 'to-do',
        status: 'completed',
        rawJson: todos.first.rawJson,
      ),
      OneNotePageTagModel(
        id: 'c',
        pageId: 'p21',
        tag: 'to-do',
        status: 'unchecked',
        rawJson: todos.first.rawJson,
      ),
    ];

    final emitted = await module.emit(html, three);
    final reparsed = await module.parse(emitted, pageId: 'p21');
    final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
    expect(reparsedTodos, hasLength(3));
    expect(reparsedTodos.map((t) => t.status).toList(), [
      'unchecked',
      'completed',
      'unchecked',
    ]);
  });

  test('numeric and hex entities round-trip without drift', () async {
    const html =
        '<html><body>'
        '<one:Tag index="0" type="to-do" completed="false" name="O&#39;Brien &#x27;ok&#x27;" />'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p22');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(1));
    expect(todos.first.label, "O'Brien 'ok'");

    final emitted1 = await module.emit(html, tags);
    expect(emitted1, isNot(contains('&amp;#39;')));
    expect(emitted1, isNot(contains('&amp;#x27;')));
    expect(emitted1, contains("O'Brien"));

    final reparsed = await module.parse(emitted1, pageId: 'p22');
    expect(reparsed.first.label, "O'Brien 'ok'");
    final emitted2 = await module.emit(emitted1, reparsed);
    expect(emitted2, isNot(contains('&amp;#39;')));
    expect(emitted2, isNot(contains('&amp;#x27;')));
  });

  test('task alias data-tag carrier round-trips', () async {
    const html =
        '<html><body><li data-tag="task:checked">done</li></body></html>';

    final tags = await module.parse(html, pageId: 'p23');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(1));
    expect(todos.first.status, 'completed');

    final emitted = await module.emit(html, tags);
    final reparsed = await module.parse(emitted, pageId: 'p23');
    final reparsedTodos = reparsed.where((t) => t.tag == 'to-do').toList();
    expect(reparsedTodos, hasLength(1));
    expect(reparsedTodos.first.status, 'completed');
  });

  test('commented/script/style tag markup is ignored', () async {
    const html =
        '<html><body>'
        '<!-- <li data-tag="toDo:unchecked">hidden</li> -->'
        '<!-- <one:Tag index="0" type="to-do" completed="true" /> -->'
        '<script>var x = "<li data-tag="toDo:unchecked">x</li>";</script>'
        '<style>.x{content:"<one:Tag type=to-do completed=true />"}</style>'
        '<p>real</p>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p24');
    expect(tags, isEmpty);

    final emitted = await module.emit(html, tags);
    expect(emitted, html);
  });

  test('quote-aware tokenization handles > and < in attributes', () async {
    const html =
        '<html><body><ul>'
        '<li title="a>b" data-tag="toDo:checked">x</li>'
        "<li title='c>d' data-tag='toDo:unchecked'>y</li>"
        '<li data-note="a < b" data-tag="toDo:unchecked">z</li>'
        '</ul></body></html>';

    final tags = await module.parse(html, pageId: 'p25');
    final todos = tags.where((t) => t.tag == 'to-do').toList();
    expect(todos, hasLength(3));
    expect(todos.map((t) => t.status).toList(), [
      'completed',
      'unchecked',
      'unchecked',
    ]);

    final emitted = await module.emit(html, tags);
    expect(emitted, contains('title="a>b"'));
    expect(emitted, contains("title='c>d'"));
    expect(emitted, contains('data-note="a < b"'));
    final reparsed = await module.parse(emitted, pageId: 'p25');
    expect(
      reparsed.where((t) => t.tag == 'to-do').map((t) => t.status).toList(),
      ['completed', 'unchecked', 'unchecked'],
    );
  });

  test('quote-aware attribute parsing keeps entity-valued data-tag', () async {
    const html =
        '<html><body>'
        '<p data-tag="important" title="A &amp; B &gt; C">ok</p>'
        '</body></html>';

    final tags = await module.parse(html, pageId: 'p26');
    expect(tags.where((t) => t.tag == 'important'), hasLength(1));

    final emitted = await module.emit(html, tags);
    final reparsed = await module.parse(emitted, pageId: 'p26');
    expect(reparsed.where((t) => t.tag == 'important'), hasLength(1));
  });

  test('unterminated non-content regions are masked without phantom rows', () async {
    const unclosedComment =
        '<html><body><!-- <li data-tag="toDo:unchecked">hidden</li>';
    final commentTags = await module.parse(unclosedComment, pageId: 'p27');
    expect(commentTags, isEmpty);

    const unclosedScript =
        '<html><body><script>var x=1; <li data-tag="toDo:unchecked">x</li>';
    final scriptTags = await module.parse(unclosedScript, pageId: 'p28');
    expect(scriptTags, isEmpty);

    const unclosedStyle =
        '<html><body><style>.x{color:red} <li data-tag="toDo:unchecked">x</li>';
    final styleTags = await module.parse(unclosedStyle, pageId: 'p29');
    expect(styleTags, isEmpty);

    const cdata =
        '<html><body><![CDATA[<li data-tag="toDo:unchecked">x</li>]]><p>ok</p></body></html>';
    final cdataTags = await module.parse(cdata, pageId: 'p30');
    expect(cdataTags, isEmpty);

    const unclosedCommentEof =
        '<html><body><!-- unclosed\n'
        '<li data-tag="toDo:unchecked">after</li>\n'
        '</body></html>';
    final eofTags = await module.parse(unclosedCommentEof, pageId: 'p31');
    expect(eofTags, isEmpty);

    final emitted = await module.emit(unclosedCommentEof, eofTags);
    expect(emitted, unclosedCommentEof);
  });
}
