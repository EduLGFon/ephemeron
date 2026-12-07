import 'dart:convert';
import 'dart:typed_data';

import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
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
    'onlineMeeting',
    'onlineMeetingProvider',
    'attendees',
    'organizer',
    'lastModifiedDateTime',
    'createdDateTime',
    'categories',
    'attachments',
    'isReminderOn',
    'reminderMinutesBeforeStart',
  ];

  const todoFields = <String>[
    'checklistItems',
    'linkedResources',
    'categories',
    'recurrence',
    'reminderDateTime',
    'isReminderOn',
    'startDateTime',
    'body',
    'importance',
    'status',
    'dueDateTime',
    'completedDateTime',
    'order',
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
    await api.calendarView(
      DateTime.utc(2026, 1, 1),
      DateTime.utc(2026, 1, 2),
    );
    final select = seen!.queryParameters[r'$select']!;
    for (final field in calendarFields) {
      expect(select, contains(field), reason: field);
    }
    expect(seen!.queryParameters[r'$expand'], 'attachments');
  });

  test('listTodoTasks query contains every required field', () async {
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
    await api.listTodoTasks('l1');
    final select = seen!.queryParameters[r'$select']!;
    for (final field in todoFields) {
      expect(select, contains(field), reason: field);
    }
  });

  test('requestBytes round-trips non-UTF8 bytes', () async {
    final payload = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF]);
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
