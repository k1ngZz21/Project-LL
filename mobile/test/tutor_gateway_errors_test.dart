import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';

const _token = 'secret-id-token';
const _hello = [TutorMessage(role: TutorMessageRole.user, content: 'Hello')];

/// Runs one request and returns the failure it produced.
Future<TutorFailure> _failureFrom(
  OllamaTutorGateway gateway,
) async {
  try {
    await gateway.sendMessages(_hello);
  } on TutorFailure catch (failure) {
    return failure;
  }
  fail('Expected a TutorFailure');
}

OllamaTutorGateway _gateway({
  String url = 'http://127.0.0.1:8000',
  http.Client? client,
  Duration timeout = const Duration(seconds: 100),
}) => OllamaTutorGateway(
  apiBaseUrl: url,
  idTokenProvider: () async => _token,
  client: client,
  timeout: timeout,
);

/// Learner-facing text must not leak the token, raw exception text,
/// operating-system codes or the address.
void _expectSafe(TutorFailure failure) {
  final text = failure.message;
  expect(text, isNot(contains(_token)));
  expect(text, isNot(contains('Exception')));
  expect(text, isNot(contains('errno')));
  expect(text, isNot(contains('OS Error')));
  expect(text, isNot(contains('127.0.0.1')));
  expect(text.trim(), isNotEmpty);
}

/// flutter_test replaces HttpClient with a fake that answers 400; these
/// tests need the real one to produce genuine socket and TLS errors.
class _RealHttp extends HttpOverrides {}

Future<T> _withRealSockets<T>(Future<T> Function() body) =>
    HttpOverrides.runWithHttpOverrides(body, _RealHttp());

void main() {
  group('real sockets', () {
    test('connection refused', () async {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final failure = await _withRealSockets(() async {
        final gateway = _gateway(url: 'http://127.0.0.1:$port');
        addTearDown(gateway.close);
        return _failureFrom(gateway);
      });
      expect(failure.kind, TutorFailureKind.connectionRefused);
      expect(failure.message, contains('bridge is running'));
      _expectSafe(failure);
    });

    test('DNS failure', () async {
      final failure = await _withRealSockets(() async {
        final gateway = _gateway(url: 'http://learnlite-tutor.invalid:8000');
        addTearDown(gateway.close);
        return _failureFrom(gateway);
      });
      expect(failure.kind, TutorFailureKind.hostLookup);
      _expectSafe(failure);
    });

    test('TLS handshake failure', () async {
      // A plain HTTP server answering an https:// request.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => request.response.close());
      addTearDown(() => server.close(force: true));
      final failure = await _withRealSockets(() async {
        final gateway = _gateway(url: 'https://127.0.0.1:${server.port}');
        addTearDown(gateway.close);
        return _failureFrom(gateway);
      });
      expect(failure.kind, TutorFailureKind.secureConnection);
      _expectSafe(failure);
    });
  });

  group('operating-system errors', () {
    Future<TutorFailure> throwing(Object error) {
      final gateway = _gateway(client: MockClient((_) async => throw error));
      addTearDown(gateway.close);
      return _failureFrom(gateway);
    }

    test('host unreachable (Android wording)', () async {
      final failure = await throwing(
        const SocketException(
          'Connection failed',
          osError: OSError('No route to host', 113),
        ),
      );
      expect(failure.kind, TutorFailureKind.networkUnreachable);
      expect(failure.message, contains('same Wi-Fi'));
      _expectSafe(failure);
    });

    test('network unreachable', () async {
      final failure = await throwing(
        const SocketException(
          'Connection failed',
          osError: OSError('Network is unreachable', 101),
        ),
      );
      expect(failure.kind, TutorFailureKind.networkUnreachable);
    });

    test('connection timeout', () async {
      final failure = await throwing(
        const SocketException(
          'Connection timed out',
          osError: OSError('Connection timed out', 110),
        ),
      );
      expect(failure.kind, TutorFailureKind.connectionTimeout);
      _expectSafe(failure);
    });

    test('refused on Windows wording', () async {
      final failure = await throwing(
        http.ClientException(
          'No connection could be made because the target machine '
          'actively refused it.',
        ),
      );
      expect(failure.kind, TutorFailureKind.connectionRefused);
    });

    test('any other transport error is still reported, not swallowed',
        () async {
      final failure = await throwing(http.ClientException('Connection reset'));
      expect(failure.kind, TutorFailureKind.serviceUnavailable);
      _expectSafe(failure);
    });
  });

  test('receive timeout keeps the existing message', () async {
    final gateway = _gateway(
      timeout: const Duration(milliseconds: 50),
      client: MockClient((_) async {
        await Future<void>.delayed(const Duration(seconds: 2));
        return http.Response('{}', 200);
      }),
    );
    addTearDown(gateway.close);

    final failure = await _failureFrom(gateway);
    expect(failure.kind, TutorFailureKind.responseTimeout);
    expect(failure.message, contains('timed out'));
  });

  test('the default timeout is still 100 seconds', () {
    final gateway = OllamaTutorGateway(idTokenProvider: () async => _token);
    addTearDown(gateway.close);
    expect(gateway.timeout, const Duration(seconds: 100));
  });

  group('HTTP responses', () {
    Future<TutorFailure> responding(String body, int status) {
      final gateway = _gateway(
        client: MockClient((_) async => http.Response(body, status)),
      );
      addTearDown(gateway.close);
      return _failureFrom(gateway);
    }

    test('an HTML error page gets a status-based message', () async {
      final failure = await responding('<html>Bad gateway</html>', 502);
      expect(failure.kind, TutorFailureKind.httpError);
      expect(failure.message, contains('HTTP 502'));
      expect(failure.message, isNot(contains('<html>')));
    });

    test('413 without detail explains the message is too long', () async {
      final failure = await responding('', 413);
      expect(failure.message, contains('too long'));
    });

    test('429 without detail asks the learner to wait', () async {
      final failure = await responding('', 429);
      expect(failure.kind, TutorFailureKind.httpError);
      expect(failure.message, contains('Wait a minute'));
    });

    test('401 without detail asks to sign in again', () async {
      final failure = await responding('', 401);
      expect(failure.message, contains('sign in again'));
    });

    test('a non-text detail falls back to the status message', () async {
      final failure = await responding(
        jsonEncode({
          'detail': [
            {'msg': 'raw validation'},
          ],
        }),
        422,
      );
      expect(failure.message, isNot(contains('raw validation')));
      expect(failure.message, contains('rephrasing'));
    });

    test('the bridge detail text is still shown', () async {
      final failure = await responding(
        jsonEncode({'detail': 'The request is too large.'}),
        413,
      );
      expect(failure.message, 'The request is too large.');
    });

    test('invalid JSON on success is an invalid response', () async {
      final failure = await responding('not json', 200);
      expect(failure.kind, TutorFailureKind.invalidResponse);
    });

    test('a JSON list on success is an invalid response', () async {
      final failure = await responding('[]', 200);
      expect(failure.kind, TutorFailureKind.invalidResponse);
    });

    test('an empty reply is reported', () async {
      final failure = await responding(jsonEncode({'response': '  '}), 200);
      expect(failure.kind, TutorFailureKind.invalidResponse);
      expect(failure.message, contains('empty'));
    });
  });

  testWidgets('the Tutor screen shows the friendly error with Try again', (
    tester,
  ) async {
    // Widget tests answer every HTTP request with an empty 400 response.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TutorScreen(
            isGuest: false,
            apiBaseUrl: 'http://127.0.0.1:8000',
            idTokenProvider: () async => _token,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'What is a flashcard?');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tutor-send')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();

    expect(find.text('The Tutor request failed (HTTP 400).'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.textContaining(_token), findsNothing);
  });
}
