import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/learning_snapshot.dart';
import 'package:learnlite/core/server_content_sync.dart';
import 'package:learnlite/core/server_notifications.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/dashboard/dashboard_screen.dart';

/// In-app announcements (IT311 PIT stage 5): fetched from the classroom
/// server when it can be reached, kept on the phone for offline reading,
/// read marks sent later when offline. No push messages.
void main() {
  const uid = 'ana-uid';
  final future = DateTime.now().toUtc().add(const Duration(days: 7));

  Map<String, Object?> announcement(int id, {String? readAt, DateTime? expires}) => {
    'id': id,
    'title': 'Class moved $id',
    'body': 'Tomorrow the class starts at 9:00 in room $id.',
    'created_at': '2026-12-01T08:00:00+00:00',
    'expires_at': (expires ?? future).toIso8601String(),
    'read_at': readAt,
  };

  late List<http.Request> requests;
  late http.Response Function(http.Request) answer;
  late bool offline;

  ServerNotifications service({String baseUrl = 'http://10.0.0.2:8000', String? token = 'id-token'}) {
    final sync = ServerContentSync(
      database: LearningDatabase.instance,
      idTokenProvider: () async => token,
      apiBaseUrl: baseUrl,
      releaseMode: false,
    );
    return ServerNotifications(
      server: sync,
      client: MockClient((request) async {
        requests.add(request);
        if (offline) throw http.ClientException('Connection refused', request.url);
        return answer(request);
      }),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests = [];
    offline = false;
    answer = (_) => http.Response(jsonEncode([announcement(1), announcement(2)]), 200);
  });

  test('fetches with the sign-in, stores, and serves the copy offline', () async {
    final s = service();
    final fresh = await s.refresh(uid);
    expect(fresh!.map((n) => n.id), [1, 2]);
    expect(requests.single.url.toString(), 'http://10.0.0.2:8000/notifications');
    expect(requests.single.headers['Authorization'], 'Bearer id-token');

    offline = true;
    expect(await s.refresh(uid), isNull);
    expect((await s.cached(uid)).map((n) => n.title), ['Class moved 1', 'Class moved 2']);
    // Another account on the same phone sees nothing of Ana's.
    expect(await s.cached('ben-uid'), isEmpty);
  });

  test('a refusal or a bad answer leaves the stored copy unchanged', () async {
    final s = service();
    await s.refresh(uid);
    for (final response in [
      http.Response('{"detail":"This account has been deactivated."}', 403),
      http.Response('{"detail":"Your sign-in has ended."}', 401),
      http.Response('not json', 200),
    ]) {
      answer = (_) => response;
      expect(await s.refresh(uid), isNull);
      expect((await s.cached(uid)).length, 2);
    }
  });

  test('withdrawn announcements disappear at the next fetch; expired ones are hidden', () async {
    final s = service();
    await s.refresh(uid);
    answer = (_) => http.Response(
      jsonEncode([
        announcement(2),
        announcement(3, expires: DateTime.now().toUtc().subtract(const Duration(minutes: 1))),
      ]),
      200,
    );
    await s.refresh(uid);
    expect((await s.cached(uid)).map((n) => n.id), [2]);
  });

  test('a read mark made offline is kept and sent at the next fetch, once', () async {
    final s = service();
    await s.refresh(uid);
    offline = true;
    await s.markRead(uid, 1);
    expect((await s.cached(uid)).firstWhere((n) => n.id == 1).read, isTrue);

    offline = false;
    requests.clear();
    answer = (request) => request.method == 'POST'
        ? http.Response('{"read":true,"changed":true}', 200)
        : http.Response(jsonEncode([announcement(1), announcement(2)]), 200);
    final fresh = await s.refresh(uid);
    expect(fresh!.firstWhere((n) => n.id == 1).read, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(requests.where((r) => r.method == 'POST').map((r) => r.url.path), ['/notifications/1/read']);

    // The server now knows: nothing is sent again.
    requests.clear();
    answer = (request) => http.Response(
      jsonEncode([announcement(1, readAt: '2026-12-02T08:00:00+00:00'), announcement(2)]),
      200,
    );
    await s.refresh(uid);
    await Future<void>.delayed(Duration.zero);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
  });

  test('no server, an invalid address or no sign-in: nothing is requested', () async {
    for (final s in [service(baseUrl: ''), service(baseUrl: 'ftp://x'), service(token: null)]) {
      expect(await s.refresh(uid), isNull);
    }
    expect(requests, isEmpty);
  });

  test('release builds refuse plain HTTP to a public address', () async {
    final sync = ServerContentSync(
      database: LearningDatabase.instance,
      idTokenProvider: () async => 'id-token',
      apiBaseUrl: 'http://example.com',
      releaseMode: true,
      allowLanHttp: true,
    );
    expect(sync.endpoint('notifications'), isNull);
  });

  group('Home', () {
    Future<void> pumpHome(WidgetTester tester, _NotifyingGateway gateway) async {
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DashboardScreen(
              snapshot: const LearningSnapshot(fullName: 'Ana'),
              gateway: gateway,
              onOpenModules: () {},
              onContinueLearning: (_) async {},
              onOpenRewards: () {},
              onOpenVocabulary: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows announcements, opens one and marks it read', (tester) async {
      final gateway = _NotifyingGateway(service());
      await pumpHome(tester, gateway);
      expect(find.text('Announcements'), findsOneWidget);
      expect(find.text('2 new'), findsOneWidget);
      await tester.tap(find.text('Class moved 1'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Tomorrow the class starts at 9:00 in room 1.'), findsWidgets);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('1 new'), findsOneWidget);
      expect(requests.where((r) => r.method == 'POST').single.url.path, '/notifications/1/read');
    });

    testWidgets('nothing to show takes no space', (tester) async {
      answer = (_) => http.Response('[]', 200);
      await pumpHome(tester, _NotifyingGateway(service()));
      expect(find.text('Announcements'), findsNothing);
    });

    testWidgets('offline Home shows the stored copy', (tester) async {
      final s = service();
      await tester.runAsync(() => s.refresh(uid));
      offline = true;
      await pumpHome(tester, _NotifyingGateway(s));
      expect(find.text('Class moved 2'), findsOneWidget);
    });
  });
}

/// Home with nothing else to show, and announcements for Ana.
class _NotifyingGateway implements AuthGateway, NotificationsProvider {
  _NotifyingGateway(this.notifications);

  @override
  final ServerNotifications notifications;

  @override
  String? get notificationsUid => 'ana-uid';

  @override
  Future<List<LearningModule>> fetchModules({String search = ''}) async => const [];

  @override
  Future<RewardsOverview> fetchRewards() => Future.error(StateError('no rewards in this test'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
