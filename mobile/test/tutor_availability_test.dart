import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/tutor/tutor_availability.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';

http.Response _state(String state, [String? message]) => http.Response(
  jsonEncode({'state': state, 'model': 'qwen2.5:3b', 'message': ?message}),
  200,
);

OllamaTutorGateway _gateway(
  Future<http.Response> Function(http.Request request) handler, {
  String apiBaseUrl = 'http://127.0.0.1:8000',
  String? token = 'token',
}) => OllamaTutorGateway(
  apiBaseUrl: apiBaseUrl,
  idTokenProvider: () async => token,
  client: MockClient(handler),
);

String _title(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('tutor-service-title'))).data!;

void main() {
  group('OllamaTutorGateway.prepare', () {
    test('reads each state from the classroom computer', () async {
      for (final (wire, state) in [
        ('ready', TutorServiceState.ready),
        ('starting', TutorServiceState.starting),
        ('loading_model', TutorServiceState.loadingModel),
        ('model_missing', TutorServiceState.modelMissing),
        ('unavailable', TutorServiceState.unavailable),
      ]) {
        final requests = <http.Request>[];
        final gateway = _gateway((request) async {
          requests.add(request);
          return _state(wire, 'note');
        });
        final result = await gateway.prepare();
        expect(result.state, state, reason: wire);
        expect(result.message, 'note');
        expect(result.model, 'qwen2.5:3b');
        expect(requests.single.method, 'POST');
        expect(requests.single.url.path, '/ai/prepare');
        expect(requests.single.headers['Authorization'], 'Bearer token');
        gateway.close();
      }
    });

    test('an older classroom server without the route is "unknown"', () async {
      final gateway = _gateway(
        (_) async => http.Response(jsonEncode({'detail': 'Not Found'}), 404),
      );
      expect((await gateway.prepare()).state, TutorServiceState.unknown);
    });

    test('a network failure is unavailable and may be retried', () async {
      final gateway = _gateway(
        (request) async =>
            throw http.ClientException('Connection refused', request.url),
      );
      final result = await gateway.prepare();
      expect(result.state, TutorServiceState.unavailable);
      expect(result.retryable, isTrue);
      expect(result.message, contains('refused'));
    });

    test('sign-in problems are not retried by themselves', () async {
      final expired = _gateway(
        (_) async => http.Response(jsonEncode({'detail': 'Sign in again.'}), 401),
      );
      final result = await expired.prepare();
      expect(result.state, TutorServiceState.unavailable);
      expect(result.retryable, isFalse);

      var requests = 0;
      final guest = _gateway((_) async {
        requests++;
        return _state('ready');
      }, token: null);
      expect((await guest.prepare()).state, TutorServiceState.unavailable);
      expect(requests, 0);
    });

    test('an unconfigured Tutor sends nothing', () async {
      var requests = 0;
      final gateway = _gateway((_) async {
        requests++;
        return _state('ready');
      }, apiBaseUrl: '');
      final result = await gateway.prepare();
      expect(result.state, TutorServiceState.unavailable);
      expect(result.message, contains('not configured'));
      expect(requests, 0);
    });
  });

  group('Tutor screen connection states', () {
    Future<void> open(WidgetTester tester, OllamaTutorGateway gateway) async {
      await tester.pumpWidget(
        MaterialApp(home: TutorScreen(gateway: gateway)),
      );
      await tester.pump();
    }

    testWidgets('checking, starting, loading the model, then ready', (
      tester,
    ) async {
      final answers = [
        _state('starting'),
        _state('loading_model'),
        _state('loading_model'),
        _state('ready'),
      ];
      final check = Completer<void>();
      var requests = 0;
      final gateway = _gateway((request) async {
        if (requests == 0) await check.future;
        return answers[requests++];
      });
      addTearDown(gateway.close);
      await open(tester, gateway);

      expect(_title(tester), 'Checking AI availability...');
      check.complete();
      await tester.pump();
      expect(_title(tester), 'Starting local AI service...');
      // Only the open Tutor polls, and with growing waits.
      await tester.pump(tutorPreparePollDelays[0]);
      expect(_title(tester), 'Loading Qwen model...');
      await tester.pump(tutorPreparePollDelays[1]);
      expect(_title(tester), 'Loading Qwen model...');
      await tester.pump(tutorPreparePollDelays[2]);
      expect(_title(tester), 'AI Tutor ready.');
      expect(requests, 4);
      // Ready: no more checks.
      await tester.pump(const Duration(minutes: 5));
      expect(requests, 4);
      expect(find.byKey(const ValueKey('tutor-service-retry')), findsNothing);
    });

    testWidgets('an unreachable computer is retried a few times, then Retry', (
      tester,
    ) async {
      var requests = 0;
      var online = false;
      final gateway = _gateway((request) async {
        requests++;
        if (!online) {
          throw http.ClientException('Connection refused', request.url);
        }
        return _state('ready');
      });
      addTearDown(gateway.close);
      await open(tester, gateway);

      expect(_title(tester), 'AI service unavailable.');
      expect(find.textContaining('Trying again shortly'), findsOneWidget);
      // Offline features are named, so the learner knows what still works.
      expect(find.textContaining('still work offline'), findsOneWidget);
      for (final delay in tutorReconnectDelays) {
        await tester.pump(delay);
      }
      expect(requests, 1 + tutorReconnectDelays.length);
      // Bounded: no more automatic checks.
      await tester.pump(const Duration(minutes: 10));
      expect(requests, 1 + tutorReconnectDelays.length);
      expect(find.textContaining('Trying again shortly'), findsNothing);

      // The computer comes back; Retry reconnects.
      online = true;
      await tester.tap(find.byKey(const ValueKey('tutor-service-retry')));
      await tester.pump();
      await tester.pump();
      expect(_title(tester), 'AI Tutor ready.');
    });

    testWidgets('a missing model explains the fix and is not polled', (
      tester,
    ) async {
      var requests = 0;
      final gateway = _gateway((_) async {
        requests++;
        return _state(
          'model_missing',
          'The Tutor model is not installed on the classroom computer. '
              'Run: ollama pull qwen2.5:3b',
        );
      });
      addTearDown(gateway.close);
      await open(tester, gateway);

      expect(_title(tester), 'AI service unavailable.');
      expect(find.textContaining('ollama pull qwen2.5:3b'), findsOneWidget);
      await tester.pump(const Duration(minutes: 5));
      expect(requests, 1);
      // The learner can still type and send; the server answers clearly.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('tutor-message-input')),
          matching: find.byType(TextField),
        ),
        'Hi',
      );
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('tutor-send')))
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('waiting too long ends with a clear message', (tester) async {
      final gateway = _gateway((_) async => _state('starting'));
      addTearDown(gateway.close);
      await open(tester, gateway);

      var waited = Duration.zero;
      while (waited <= tutorPrepareGiveUpAfter + const Duration(seconds: 10)) {
        await tester.pump(const Duration(seconds: 1));
        waited += const Duration(seconds: 1);
      }
      expect(_title(tester), 'AI service unavailable.');
      expect(find.textContaining('taking too long'), findsOneWidget);
      expect(find.byKey(const ValueKey('tutor-service-retry')), findsOneWidget);
    });

    testWidgets('closing the Tutor stops pending checks', (tester) async {
      var requests = 0;
      final gateway = _gateway((_) async {
        requests++;
        return _state('starting');
      });
      addTearDown(gateway.close);
      await open(tester, gateway);
      expect(requests, 1);

      await tester.pumpWidget(const MaterialApp(home: Text('Lessons')));
      await tester.pump(const Duration(minutes: 5));
      expect(requests, 1);
    });

    testWidgets('a reply marks the Tutor ready again', (tester) async {
      var chats = 0;
      final gateway = _gateway((request) async {
        if (request.url.path == '/ai/prepare') {
          return _state('unavailable', 'Ollama could not be started.');
        }
        chats++;
        return http.Response(jsonEncode({'response': 'Hello!'}), 200);
      });
      addTearDown(gateway.close);
      await open(tester, gateway);
      expect(_title(tester), 'AI service unavailable.');

      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('tutor-message-input')),
          matching: find.byType(TextField),
        ),
        'Hi',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tutor-send')));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(chats, 1);
      expect(find.text('Hello!'), findsOneWidget);
      expect(_title(tester), 'AI Tutor ready.');
    });
  });

  group('TutorAvailabilityController', () {
    testWidgets('screens sharing a gateway share one check', (tester) async {
      var requests = 0;
      final answer = Completer<http.Response>();
      final gateway = _gateway((_) {
        requests++;
        return answer.future;
      });
      addTearDown(gateway.close);
      final controller = TutorAvailabilityController.of(gateway);
      expect(TutorAvailabilityController.of(gateway), same(controller));

      controller
        ..attach()
        ..attach()
        ..ensureChecked();
      await tester.pump();
      expect(requests, 1);
      answer.complete(_state('ready'));
      await tester.pump();
      expect(controller.availability.state, TutorServiceState.ready);

      // A fresh "ready" is trusted when another screen opens.
      controller.attach();
      expect(requests, 1);
      controller
        ..detach()
        ..detach()
        ..detach();
    });

    testWidgets('a "ready" answer is checked again after a while', (
      tester,
    ) async {
      var now = DateTime(2026, 12, 1, 8);
      var requests = 0;
      final gateway = _gateway((_) async {
        requests++;
        return _state('ready');
      });
      addTearDown(gateway.close);
      final controller = TutorAvailabilityController(gateway, now: () => now)
        ..attach();
      await tester.pump();
      expect(requests, 1);

      now = now.add(tutorReadyFreshFor + const Duration(seconds: 1));
      controller.ensureChecked();
      await tester.pump();
      expect(requests, 2);
      controller.detach();
    });
  });
}
