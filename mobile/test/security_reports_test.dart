import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/privacy_notice.dart';
import 'package:learnlite/core/server_content_sync.dart';
import 'package:learnlite/core/server_security_reports.dart';
import 'package:learnlite/features/privacy/privacy_notice_screen.dart';
import 'package:learnlite/features/settings/security_report_screen.dart';

/// Security reports (IT311 PIT stage 6, requirement 18) and the privacy
/// and security notice (stage 8, requirement 19).
void main() {
  const uid = 'ana-uid';

  late List<http.Request> requests;
  late http.Response Function(http.Request) answer;
  late bool offline;

  ServerSecurityReports service({String? token = 'id-token'}) {
    final sync = ServerContentSync(
      database: LearningDatabase.instance,
      idTokenProvider: () async => token,
      apiBaseUrl: 'http://10.0.0.2:8000',
      releaseMode: false,
    );
    return ServerSecurityReports(
      server: sync,
      random: Random(1),
      client: MockClient((request) async {
        requests.add(request);
        if (offline) {
          throw http.ClientException('Connection refused', request.url);
        }
        return answer(request);
      }),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests = [];
    offline = false;
    answer = (request) => request.method == 'GET'
        ? http.Response(
            jsonEncode([
              {
                'category': 'lost_device',
                'status': 'reviewing',
                'created_at': '2026-12-01T08:00:00+00:00',
              },
            ]),
            200,
          )
        : http.Response('{"id": 1, "duplicate": false}', 201);
  });

  group('server security reports', () {
    test('a report is sent with the sign-in and leaves the queue', () async {
      final s = service();
      final outcome = await s.submit(
        uid,
        category: 'lost_device',
        description: '  I left my phone on the bus today.  ',
      );
      expect(outcome, SecurityReportOutcome.sent);
      final sent = requests.single;
      expect(sent.url.toString(), 'http://10.0.0.2:8000/security-reports');
      expect(sent.headers['Authorization'], 'Bearer id-token');
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(body['category'], 'lost_device');
      expect(body['description'], 'I left my phone on the bus today.');
      expect(body.keys, isNot(contains('reporter_uid')));
      expect(body['client_report_id'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(await s.pending(uid), isEmpty);
    });

    test(
      'offline, the report is queued and later sent once with the same ID',
      () async {
        final s = service();
        offline = true;
        final outcome = await s.submit(
          uid,
          category: 'other',
          description: 'Something odd happened.',
        );
        expect(outcome, SecurityReportOutcome.queued);
        final queued = await s.pending(uid);
        expect(queued, hasLength(1));
        // Another account on the same phone has its own queue.
        expect(await s.pending('ben-uid'), isEmpty);

        offline = false;
        requests.clear();
        final done = await s.flush(uid);
        expect(done, {queued.single.clientReportId});
        expect(
          (jsonDecode(requests.single.body) as Map)['client_report_id'],
          queued.single.clientReportId,
        );
        expect(await s.pending(uid), isEmpty);
      },
    );

    test(
      'a server problem keeps the report; an invalid report is dropped',
      () async {
        final s = service();
        answer = (_) => http.Response('{"detail":"Too many requests"}', 429);
        await s.submit(
          uid,
          category: 'other',
          description: 'Something odd happened.',
        );
        expect(await s.pending(uid), hasLength(1));

        answer = (_) => http.Response('{"detail":"invalid"}', 422);
        await s.flush(uid);
        expect(await s.pending(uid), isEmpty);
      },
    );

    test('without a sign-in nothing is sent', () async {
      final s = service(token: null);
      final outcome = await s.submit(
        uid,
        category: 'other',
        description: 'Something odd happened.',
      );
      expect(outcome, SecurityReportOutcome.queued);
      expect(requests, isEmpty);
    });

    test('the learner sees the status of earlier reports', () async {
      final list = await service().sent();
      expect(list!.single.status, 'reviewing');
      offline = true;
      expect(await service().sent(), isNull);
    });
  });

  group('report screen', () {
    testWidgets('refuses a short description and sends a valid one', (
      tester,
    ) async {
      final s = service();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecurityReportScreen(reports: s, uid: uid),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('report-send')));
      await tester.pumpAndSettle();
      expect(find.text('Write at least 10 characters.'), findsOneWidget);
      expect(requests.where((r) => r.method == 'POST'), isEmpty);

      await tester.tap(
        find.byKey(const ValueKey('report-category-account_access')),
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('report-description')),
          matching: find.byType(TextField),
        ),
        'Someone changed my nickname yesterday.',
      );
      await tester.tap(find.byKey(const ValueKey('report-send')));
      await tester.pumpAndSettle();
      final post = requests.where((r) => r.method == 'POST').single;
      expect((jsonDecode(post.body) as Map)['category'], 'account_access');
      expect(find.byKey(const ValueKey('report-result')), findsOneWidget);
    });
  });

  group('privacy notice', () {
    testWidgets(
      'is shown until accepted, then remembered per account and version',
      (tester) async {
        const store = PrivacyNoticeStore();
        Widget gate(String account) => MaterialApp(
          home: PrivacyNoticeGate(
            key: ValueKey(account),
            uid: account,
            store: store,
            child: const Text('learner home'),
          ),
        );
        await tester.pumpWidget(gate(uid));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('privacy-notice-gate')),
          findsOneWidget,
        );
        expect(find.text('learner home'), findsNothing);

        await tester.ensureVisible(
          find.byKey(const ValueKey('privacy-notice-accept')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('privacy-notice-accept')));
        await tester.pumpAndSettle();
        expect(find.text('learner home'), findsOneWidget);
        expect(await store.acceptedAt(uid), isNotNull);

        // Another account on the same phone is asked again.
        await tester.pumpWidget(gate('ben-uid'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('privacy-notice-gate')),
          findsOneWidget,
        );
      },
    );

    test('an acceptance of an older version does not count', () async {
      SharedPreferences.setMockInitialValues({
        'privacy_notice_accepted:$uid': jsonEncode({
          'version': '2020-01-01',
          'at': '2020-01-01T00:00:00Z',
        }),
      });
      expect(await const PrivacyNoticeStore().acceptedAt(uid), isNull);
    });
  });
}
