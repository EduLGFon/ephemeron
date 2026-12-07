import 'dart:convert';
import 'dart:typed_data';

import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  // Exactly the fields MsEvent.fromMap consumes. onlineMeetingUrl feeds
  // meetUrl; onlineMeeting/onlineMeetingProvider are not read by the model.
  const calendarFields = <String>[
    'id',
    'subject',
    'body',
    'bodyPreview',
    'start',
    'end',
    'isAllDay',
    'location',
    'showAs',
    'isCancelled',
    'seriesMasterId',
    'type',
    'recurrence',
    'onlineMeetingUrl',
    'attendees',
    'organizer',
    'lastModifiedDateTime',
    'createdDateTime',
    'categories',
    'attachments',
    'isReminderOn',
    'reminderMinutesBeforeStart',
  ];

  test('calendarView query contains every required field', () async {
    Uri? seen;
    final client = MockClient((req) async {
      seen = req.url;
      return http.Response(
        jsonEncode({'value': <Object>[]}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = HttpMicrosoftGraphClient(
      accessToken: () async => 'tok',
      httpClient: client,
    );
    await api.calendarView(DateTime.utc(2026, 1, 1), DateTime.utc(2026, 1, 2));
    final select = seen!.queryParameters[r'$select']!;
    expect(
      select.split(',').toSet(),
      calendarFields.toSet(),
      reason: 'calendarView selects exactly the consumed event fields',
    );
    expect(seen!.queryParameters[r'$expand'], 'attachments');
  });

  test(r'To Do queries have no $select', () async {
    final seen = <Uri>[];
    final client = MockClient((req) async {
      seen.add(req.url);
      return http.Response(
        jsonEncode({'value': <Object>[]}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = HttpMicrosoftGraphClient(
      accessToken: () async => 'tok',
      httpClient: client,
    );
    await api.listTodoLists();
    await api.listTodoTasks('l1');
    expect(seen, hasLength(2));
    expect(seen[0].path, endsWith('/me/todo/lists'));
    expect(seen[1].path, endsWith('/me/todo/lists/l1/tasks'));
    for (final uri in seen) {
      expect(uri.queryParameters.containsKey(r'$select'), isFalse);
      expect(uri.query, isEmpty);
    }
  });

  test('requestBytes round-trips non-UTF8 bytes', () async {
    final payload = Uint8List.fromList(<int>[
      0x89,
      0x50,
      0x4E,
      0x47,
      0x00,
      0xFF,
    ]);
    final client = MockClient((req) async {
      return http.Response.bytes(
        payload,
        200,
        headers: {'content-type': 'application/octet-stream'},
      );
    });
    final api = HttpMicrosoftGraphClient(
      accessToken: () async => 'tok',
      httpClient: client,
    );
    final out = await api.requestBytes('GET', '/me/foo');
    expect(out, payload);
  });

  test('requestMultipart preserves part metadata and raw bytes', () async {
    final png = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47]);
    http.BaseRequest? seen;
    final client = MockClient((req) async {
      seen = req;
      return http.Response(
        jsonEncode({'ok': true}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = HttpMicrosoftGraphClient(
      accessToken: () async => 'tok',
      httpClient: client,
    );
    final res = await api.requestMultipart(
      'POST',
      '/me/foo',
      parts: <MultipartPart>[
        MultipartPart(
          name: 'file',
          filename: 'x.png',
          contentType: 'image/png',
          bytes: png,
        ),
        MultipartPart(
          name: 'meta',
          bytes: Uint8List.fromList(utf8.encode('{"a":1}')),
        ),
      ],
    );
    expect(res['ok'], true);
    final req = seen! as http.Request;
    expect(req.headers['content-type'], contains('multipart/form-data'));
    final body = req.bodyBytes;
    expect(body, containsAll(png));
    final text = latin1.decode(body);
    expect(text, contains('name="file"'));
    expect(text, contains('filename="x.png"'));
    expect(text, contains('Content-Type: image/png'));
    expect(text, contains('name="meta"'));
  });
}
