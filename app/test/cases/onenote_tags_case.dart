import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/domain/microsoft/microsoft_graph_models.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:ephemeron/features/sync/data/onenote/html_markdown.dart';
import 'package:ephemeron/features/sync/data/onenote/native_tags.dart';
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
}
