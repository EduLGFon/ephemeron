import 'dart:convert';

import 'package:ephemeron/data/remote/google_api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('calendarList follows nextPageToken', () async {
    final client = MockClient((req) async {
      final page = req.url.queryParameters['pageToken'];
      if (page == null) {
        return http.Response(
          jsonEncode({
            'items': [
              {'id': 'c1', 'summary': 'Cal 1'},
            ],
            'nextPageToken': 'p2',
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'items': [
            {'id': 'c2', 'summary': 'Cal 2'},
          ],
        }),
        200,
      );
    });
    final api = HttpGoogleApiClient(
      accessToken: () async => 'tok',
      httpClient: client,
    );
    final items = await api.calendarList();
    expect(items.map((e) => e['id']), ['c1', 'c2']);
  });

  test('taskLists follows nextPageToken', () async {
    final seenTokens = <String?>[];
    final client = MockClient((req) async {
      final page = req.url.queryParameters['pageToken'];
      seenTokens.add(page);
      expect(req.url.queryParameters['maxResults'], '100');
      return http.Response(
        jsonEncode(
          page == null
              ? {
                  'items': [
                    {'id': 'l1'},
                  ],
                  'nextPageToken': 'p2',
                }
              : {
                  'items': [
                    {'id': 'l2'},
                  ],
                },
        ),
        200,
      );
    });
    final api = HttpGoogleApiClient(
      accessToken: () async => 'tok',
      httpClient: client,
    );
    final items = await api.taskLists();
    expect(items.map((e) => e['id']), ['l1', 'l2']);
    expect(seenTokens, [null, 'p2']);
  });

  test(
    'eventsList throws instead of returning a truncated page at cap',
    () async {
      var calls = 0;
      final api = HttpGoogleApiClient(
        accessToken: () async => 'tok',
        httpClient: MockClient((req) async {
          calls++;
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'ev'},
              ],
              'nextPageToken': 'next-$calls',
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.eventsList('cal'),
        throwsA(isA<GoogleApiException>()),
      );
      expect(calls, googleMaxPaginationPages);
    },
  );

  test(
    'tasksList throws instead of advancing cursor on truncated page',
    () async {
      var calls = 0;
      final api = HttpGoogleApiClient(
        accessToken: () async => 'tok',
        httpClient: MockClient((req) async {
          calls++;
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'task'},
              ],
              'nextPageToken': 'next-$calls',
            }),
            200,
          );
        }),
      );
      await expectLater(
        api.tasksList('list'),
        throwsA(isA<GoogleApiException>()),
      );
      expect(calls, googleMaxPaginationPages);
    },
  );

  test('taskLists throws rather than truncating discovery at cap', () async {
    var calls = 0;
    final api = HttpGoogleApiClient(
      accessToken: () async => 'tok',
      httpClient: MockClient((req) async {
        calls++;
        return http.Response(
          jsonEncode({'items': const [], 'nextPageToken': 'next-$calls'}),
          200,
        );
      }),
    );
    await expectLater(api.taskLists(), throwsA(isA<GoogleApiException>()));
    expect(calls, googleMaxPaginationPages);
  });

  test(
    'B14 51-page events and tasks pulls complete without truncation',
    () async {
      var eventCalls = 0;
      final eventsApi = HttpGoogleApiClient(
        accessToken: () async => 'tok',
        httpClient: MockClient((req) async {
          final page = int.parse(req.url.queryParameters['pageToken'] ?? '0');
          eventCalls++;
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'ev-$page'},
              ],
              if (page < 50) 'nextPageToken': '${page + 1}',
              if (page == 50) 'nextSyncToken': 'sync-51',
            }),
            200,
          );
        }),
      );
      final events = await eventsApi.eventsList('cal');
      expect(events.items, hasLength(51));
      expect(events.nextSyncToken, 'sync-51');
      expect(eventCalls, 51);

      var taskCalls = 0;
      final tasksApi = HttpGoogleApiClient(
        accessToken: () async => 'tok',
        httpClient: MockClient((req) async {
          final page = int.parse(req.url.queryParameters['pageToken'] ?? '0');
          taskCalls++;
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'task-$page'},
              ],
              if (page < 50) 'nextPageToken': '${page + 1}',
            }),
            200,
          );
        }),
      );
      final tasks = await tasksApi.tasksList('list');
      expect(tasks.items, hasLength(51));
      expect(taskCalls, 51);
    },
  );

  test('tasksList nextUpdatedMin is captured before fetching pages', () async {
    late DateTime requestStartedAt;
    final api = HttpGoogleApiClient(
      accessToken: () async => 'tok',
      httpClient: MockClient((req) async {
        requestStartedAt = DateTime.now();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return http.Response('{"items":[]}', 200);
      }),
    );
    final page = await api.tasksList('list');
    final cursor = DateTime.parse(page.nextUpdatedMin!).toLocal();
    expect(!cursor.isAfter(requestStartedAt), isTrue);
  });
}
