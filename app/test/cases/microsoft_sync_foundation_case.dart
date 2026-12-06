import 'dart:convert';

import 'package:drift/native.dart';
import 'package:ephemeron/data/drift/app_database.dart';
import 'package:ephemeron/features/sync/data/microsoft_graph_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('MicrosoftGraphClient.requestJson', () {
    test('GET returns decoded map', () async {
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.url.path, contains('/me/todo/lists'));
        return http.Response(
          jsonEncode({'value': [], 'ok': true}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final result = await api.requestJson('GET', '/me/todo/lists');
      expect(result['ok'], true);
    });

    test('POST sends JSON body and returns decoded map', () async {
      final client = MockClient((req) async {
        expect(req.method, 'POST');
        expect(jsonDecode(req.body), {'title': 'hello'});
        expect(req.headers['content-type'], 'application/json');
        return http.Response(
          jsonEncode({'id': '1'}),
          201,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final result = await api.requestJson(
        'POST',
        '/me/todo/lists/l1/tasks',
        body: {'title': 'hello'},
      );
      expect(result['id'], '1');
    });

    test('PATCH returns decoded map', () async {
      final client = MockClient((req) async {
        expect(req.method, 'PATCH');
        return http.Response(
          jsonEncode({'updated': true}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final result = await api.requestJson(
        'PATCH',
        '/me/todo/lists/l1/tasks/t1',
        body: {'title': 'x'},
      );
      expect(result['updated'], true);
    });

    test('DELETE works', () async {
      final client = MockClient((req) async {
        expect(req.method, 'DELETE');
        return http.Response('', 204);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final result = await api.requestJson(
        'DELETE',
        '/me/todo/lists/l1/tasks/t1',
      );
      expect(result, isEmpty);
    });

    test('204 empty body returns empty map', () async {
      final client = MockClient((req) async => http.Response('', 204));
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final result = await api.requestJson('GET', '/me');
      expect(result, isEmpty);
    });

    test('401 throws typed failure', () async {
      final client = MockClient((req) async => http.Response('unauth', 401));
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      expect(
        () => api.requestJson('GET', '/me'),
        throwsA(
          isA<MicrosoftGraphException>().having((e) => e.status, 'status', 401),
        ),
      );
    });

    test('malformed JSON throws status 0', () async {
      final client = MockClient((req) async => http.Response('not json', 200));
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      expect(
        () => api.requestJson('GET', '/me'),
        throwsA(
          isA<MicrosoftGraphException>().having((e) => e.status, 'status', 0),
        ),
      );
    });

    test('transient failure retries once', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (calls == 1) return http.Response('boom', 500);
        return http.Response(jsonEncode({'ok': true}), 200);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
        retryDelay: (_) async {},
      );
      final result = await api.requestJson('GET', '/me');
      expect(calls, 2);
      expect(result['ok'], true);
    });

    test('extra headers are forwarded (If-Match)', () async {
      final client = MockClient((req) async {
        expect(req.headers['if-match'], '"etag1"');
        return http.Response(jsonEncode({}), 200);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      await api.requestJson(
        'PATCH',
        '/me/notes/pages/1',
        headers: {'If-Match': '"etag1"'},
      );
    });

    test('absolute Graph URL is used as-is', () async {
      Uri? seen;
      final client = MockClient((req) async {
        seen = req.url;
        return http.Response(jsonEncode({}), 200);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      await api.requestJson('GET', 'https://graph.microsoft.com/v1.0/me');
      expect(seen!.host, 'graph.microsoft.com');
    });

    test('http absolute URL is rejected without a request', () async {
      var called = false;
      final client = MockClient((req) async {
        called = true;
        return http.Response('{}', 200);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      expect(
        () => api.requestJson('GET', 'http://example.com/v1.0/me'),
        throwsA(
          isA<MicrosoftGraphException>().having((e) => e.status, 'status', 0),
        ),
      );
      expect(called, isFalse);
    });
  });

  group('MicrosoftGraphClient.requestText', () {
    test('GET returns raw HTML', () async {
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        return http.Response(
          '<html>hi</html>',
          200,
          headers: {'content-type': 'text/html'},
        );
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final body = await api.requestText('GET', '/me/onenote/pages/p1/content');
      expect(body, '<html>hi</html>');
    });

    test('POST sends text/html content type', () async {
      final client = MockClient((req) async {
        expect(req.method, 'POST');
        expect(req.headers['content-type'], 'text/html');
        expect(req.body, '<h1>hi</h1>');
        return http.Response('created', 201);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final body = await api.requestText(
        'POST',
        '/me/onenote/pages',
        body: '<h1>hi</h1>',
        contentType: 'text/html',
      );
      expect(body, 'created');
    });

    test('PATCH supports text/html content type', () async {
      final client = MockClient((req) async {
        expect(req.method, 'PATCH');
        expect(req.headers['content-type'], 'text/html');
        return http.Response('', 204);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async => 'tok',
        httpClient: client,
      );
      final body = await api.requestText(
        'PATCH',
        '/me/onenote/pages/p1/content',
        body: '<p>x</p>',
        contentType: 'text/html',
      );
      expect(body, '');
    });

    test('http absolute URL is rejected without request or token', () async {
      var called = false;
      var tokenCalled = false;
      final client = MockClient((req) async {
        called = true;
        return http.Response('ok', 200);
      });
      final api = HttpMicrosoftGraphClient(
        accessToken: () async {
          tokenCalled = true;
          return 'tok';
        },
        httpClient: client,
      );
      expect(
        () => api.requestText('GET', 'http://example.com/v1.0/me'),
        throwsA(
          isA<MicrosoftGraphException>().having((e) => e.status, 'status', 0),
        ),
      );
      expect(called, isFalse);
      expect(tokenCalled, isFalse);
    });
  });

  group('Drift schema v18', () {
    test('schema version is current', () {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      expect(db.schemaVersion, 20);
    });

    test('calendars has shared column', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final cols = await db.customSelect('PRAGMA table_info(calendars)').get();
      final names = cols.map((r) => r.read<String>('name')).toList();
      expect(names, contains('shared'));
    });

    test('notes has onenote columns', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final cols = await db.customSelect('PRAGMA table_info(notes)').get();
      final names = cols.map((r) => r.read<String>('name')).toList();
      expect(names, contains('microsoft_account'));
      expect(names, contains('onenote_notebook_id'));
      expect(names, contains('onenote_section_id'));
    });

    test('folders has onenote/remote columns', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final cols = await db.customSelect('PRAGMA table_info(folders)').get();
      final names = cols.map((r) => r.read<String>('name')).toList();
      for (final n in const [
        'microsoft_account',
        'remote_id',
        'remote_etag',
        'onenote_notebook_id',
        'onenote_section_id',
      ]) {
        expect(names, contains(n));
      }
    });
  });
}
