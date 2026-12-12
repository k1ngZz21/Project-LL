import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/connectivity/connectivity_monitor.dart';
import 'package:learnlite/core/connectivity/feature_availability.dart';
import 'package:learnlite/features/connectivity/connectivity_status.dart';

class _FakeLink implements NetworkLinkSource {
  bool linked = true;
  final _controller = StreamController<bool>.broadcast();

  void change(bool value) {
    linked = value;
    _controller.add(value);
  }

  @override
  Future<bool> hasLink() async => linked;

  @override
  Stream<bool> get changes => _controller.stream;
}

class _Probe {
  _Probe(this.answer);

  bool answer;
  int calls = 0;

  Future<bool> call() async {
    calls++;
    return answer;
  }
}

ConnectivityMonitor _monitor(
  _FakeLink link, {
  required _Probe internet,
  _Probe? server,
  _Probe? firebase,
  List<Duration> retryDelays = const [],
}) => ConnectivityMonitor(
  link: link,
  internetProbe: internet.call,
  classroomServerProbe: server?.call,
  firebaseProbe: firebase?.call,
  settleDelay: const Duration(milliseconds: 10),
  retryDelays: retryDelays,
  listenToLifecycle: false,
);

void main() {
  group('ConnectivityMonitor', () {
    test('is checking until the first check finishes', () async {
      final monitor = _monitor(_FakeLink(), internet: _Probe(true));
      expect(monitor.mode, ConnectionMode.checking);
      await monitor.recheck();
      expect(monitor.mode, ConnectionMode.online);
      monitor.dispose();
    });

    test('a link without Internet access is offline', () async {
      final monitor = _monitor(
        _FakeLink(),
        internet: _Probe(false),
        server: _Probe(false),
      );
      await monitor.recheck();
      expect(monitor.snapshot.hasNetwork, isTrue);
      expect(monitor.mode, ConnectionMode.offline);
      monitor.dispose();
    });

    test('Internet with the classroom server down is limited', () async {
      final monitor = _monitor(
        _FakeLink(),
        internet: _Probe(true),
        server: _Probe(false),
        firebase: _Probe(true),
      );
      await monitor.recheck();
      expect(monitor.mode, ConnectionMode.limited);
      expect(monitor.snapshot.firebase, Reachability.reachable);
      monitor.dispose();
    });

    test('no classroom server configured is online, not limited', () async {
      final monitor = _monitor(_FakeLink(), internet: _Probe(true));
      await monitor.recheck();
      expect(monitor.snapshot.classroomServer, Reachability.notConfigured);
      expect(monitor.mode, ConnectionMode.online);
      monitor.dispose();
    });

    test('no link sends no requests', () async {
      final internet = _Probe(true);
      final server = _Probe(true);
      final link = _FakeLink()..linked = false;
      final monitor = _monitor(link, internet: internet, server: server);
      await monitor.recheck();
      expect(monitor.mode, ConnectionMode.offline);
      expect(internet.calls, 0);
      expect(server.calls, 0);
      monitor.dispose();
    });

    test('classroom Wi-Fi server answers without Internet', () async {
      final monitor = _monitor(
        _FakeLink(),
        internet: _Probe(false),
        server: _Probe(true),
        firebase: _Probe(true),
      );
      await monitor.recheck();
      expect(monitor.mode, ConnectionMode.offline);
      expect(monitor.snapshot.classroomServer, Reachability.reachable);
      // Firebase needs the Internet, whatever its probe said.
      expect(monitor.snapshot.firebase, Reachability.unreachable);
      monitor.dispose();
    });

    test('a link change rechecks after the settle delay', () async {
      final link = _FakeLink();
      final internet = _Probe(true);
      final monitor = _monitor(link, internet: internet)..start();
      await pumpEventQueue();
      expect(monitor.mode, ConnectionMode.online);
      link.change(false);
      link.change(false);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();
      expect(monitor.mode, ConnectionMode.offline);
      monitor.dispose();
    });

    test('a throwing probe counts as unreachable', () async {
      final monitor = ConnectivityMonitor(
        link: _FakeLink(),
        internetProbe: () async => true,
        classroomServerProbe: () => Future.error(StateError('boom')),
        listenToLifecycle: false,
      );
      await monitor.recheck();
      expect(monitor.snapshot.classroomServer, Reachability.unreachable);
      expect(monitor.isChecking, isFalse);
      monitor.dispose();
    });

    test('retries are bounded', () async {
      final internet = _Probe(false);
      final monitor = _monitor(
        _FakeLink(),
        internet: internet,
        retryDelays: const [
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
        ],
      );
      await monitor.recheck();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(internet.calls, 3);
      monitor.dispose();
    });
  });

  group('HttpReachabilityProbes', () {
    test('Internet check needs a 204 or 200 page', () async {
      final ok = HttpReachabilityProbes(
        client: MockClient((_) async => http.Response('', 204)),
      );
      final portal = HttpReachabilityProbes(
        client: MockClient((_) async => http.Response('login', 302)),
      );
      expect(await ok.internet(), isTrue);
      expect(await portal.internet(), isFalse);
    });

    test('classroom server needs /health 200 on any address', () async {
      final asked = <String>[];
      final probes = HttpReachabilityProbes(
        client: MockClient((request) async {
          asked.add(request.url.toString());
          return http.Response(
            'ok',
            request.url.host == '192.168.1.10' ? 200 : 502,
          );
        }),
      );
      final probe = probes.classroomServer([
        'https://tunnel.example/',
        'http://192.168.1.10:8000',
      ]);
      expect(await probe(), isTrue);
      expect(asked, contains('https://tunnel.example/health'));
      expect(asked, contains('http://192.168.1.10:8000/health'));
    });

    test('Firebase counts any non-5xx answer as reachable', () async {
      final probes = HttpReachabilityProbes(
        client: MockClient((_) async => http.Response('', 404)),
      );
      expect(await probes.firebase(), isTrue);
      final failing = HttpReachabilityProbes(
        client: MockClient((_) async => throw http.ClientException('x')),
      );
      expect(await failing.firebase(), isFalse);
    });
  });

  group('FeatureAvailability', () {
    test('local features stay available offline', () {
      const offline = ConnectivitySnapshot(
        internet: Reachability.unreachable,
        classroomServer: Reachability.unreachable,
        firebase: Reachability.unreachable,
        checkedAt: null,
      );
      for (final feature in LearnLiteFeature.values.where((f) => f.isLocal)) {
        expect(FeatureAvailability.of(feature, offline).isAvailable, isTrue);
      }
      expect(
        FeatureAvailability.of(LearnLiteFeature.aiTutor, offline).isAvailable,
        isFalse,
      );
      expect(
        FeatureAvailability.of(
          LearnLiteFeature.cloudBackup,
          offline,
        ).isAvailable,
        isFalse,
      );
    });

    test('Internet alone does not make server features available', () {
      final limited = ConnectivitySnapshot(
        hasNetwork: true,
        internet: Reachability.reachable,
        classroomServer: Reachability.unreachable,
        firebase: Reachability.unreachable,
        checkedAt: DateTime(2026),
      );
      expect(limited.mode, ConnectionMode.limited);
      final all = FeatureAvailability.all(limited);
      expect(all[LearnLiteFeature.aiTutor]!.isAvailable, isFalse);
      expect(all[LearnLiteFeature.lessonUpdates]!.isAvailable, isFalse);
      expect(all[LearnLiteFeature.signIn]!.isAvailable, isFalse);
      expect(all[LearnLiteFeature.lessons]!.isAvailable, isTrue);
    });
  });

  group('UI', () {
    Future<(ConnectivityMonitor, _Probe, GlobalKey<ScaffoldMessengerState>)>
    pumpApp(WidgetTester tester, {required bool internet}) async {
      final probe = _Probe(internet);
      final monitor = _monitor(_FakeLink(), internet: probe);
      final key = GlobalKey<ScaffoldMessengerState>();
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: key,
          builder: (context, child) => ConnectivityScope(
            monitor: monitor,
            child: ConnectivityAnnouncer(
              monitor: monitor,
              messengerKey: key,
              settle: const Duration(milliseconds: 100),
              minGap: Duration.zero,
              child: child!,
            ),
          ),
          home: Scaffold(
            appBar: AppBar(actions: const [ConnectionStatusChip()]),
          ),
        ),
      );
      unawaited(monitor.recheck());
      await tester.pump();
      await tester.pump();
      return (monitor, probe, key);
    }

    testWidgets('offline shows the chip and one message', (tester) async {
      final (monitor, _, _) = await pumpApp(tester, internet: false);
      expect(find.text('Offline'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.text("You're currently offline"), findsOneWidget);
      monitor.dispose();
    });

    testWidgets('online at start shows no message', (tester) async {
      final (monitor, _, _) = await pumpApp(tester, internet: true);
      expect(find.text('Online'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('connectivity-announcement')),
        findsNothing,
      );
      monitor.dispose();
    });

    testWidgets('back online is announced after offline', (tester) async {
      final (monitor, probe, key) = await pumpApp(tester, internet: false);
      await tester.pump(const Duration(milliseconds: 150));
      key.currentState!.removeCurrentSnackBar();
      probe.answer = true;
      unawaited(monitor.recheck());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.text("You're back online!"), findsOneWidget);
      monitor.dispose();
    });

    testWidgets('chip opens the feature list', (tester) async {
      final (monitor, _, _) = await pumpApp(tester, internet: false);
      await tester.tap(find.byKey(const ValueKey('connection-status-chip')));
      await tester.pumpAndSettle();
      expect(find.text('Lessons'), findsOneWidget);
      expect(find.text('Check again'), findsOneWidget);
      monitor.dispose();
    });
  });
}
