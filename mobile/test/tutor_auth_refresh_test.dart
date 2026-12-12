import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';

const _messages = [
  TutorMessage(role: TutorMessageRole.user, content: 'What is "water"?'),
];

/// A Firebase ID token whose payload says the email is verified (the app
/// only reads the claim; the server verifies the token).
String _token(String name) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'email_verified': true, 'n': name})}.sig';
}

class _FakeUser extends Fake implements User {
  final refreshes = <bool>[];

  @override
  bool get emailVerified => true;

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    refreshes.add(forceRefresh);
    return _token(forceRefresh ? 'fresh' : 'cached');
  }
}

class _FakeAuth extends Fake implements FirebaseAuth {
  _FakeAuth(this.user);

  final _FakeUser user;

  @override
  User? get currentUser => user;
}

/// Records the Tutor requests and answers them from [statuses] in order
/// (the last status repeats).
class _Bridge {
  _Bridge(this.statuses, {this.stream = false});

  final List<int> statuses;
  final bool stream;
  final requests = <http.BaseRequest>[];

  List<http.BaseRequest> get questions => [
    for (final r in requests)
      if (r.url.path.startsWith('/ai/chat')) r,
  ];

  int _next() => statuses[(questions.length - 1).clamp(0, statuses.length - 1)];

  late final client = MockClient.streaming((request, body) async {
    requests.add(request);
    final status = _next();
    if (status == 200 && stream) {
      final events = [
        {'type': 'start', 'model': 'qwen2.5:3b'},
        {'type': 'done', 'response': 'Tubig.'},
      ].map((e) => '${jsonEncode(e)}\n').join();
      return http.StreamedResponse(
        Stream.value(utf8.encode(events)),
        200,
        headers: {'content-type': 'application/x-ndjson'},
      );
    }
    final body = status == 200
        ? {'response': 'Tubig.'}
        : {
            'detail': switch (status) {
              401 => 'The Firebase ID token is invalid.',
              403 => 'Verify your email before continuing.',
              _ => 'The Tutor service had a problem.',
            },
          };
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      headers: {'content-type': 'application/json'},
    );
  });
}

void main() {
  group('Gap A: one retry with a fresh token after 401', () {
    late List<String> refreshCalls;

    OllamaTutorGateway gatewayFor(
      _Bridge bridge, {
      Future<String?> Function()? refresh,
      bool noRefresh = false,
    }) {
      refreshCalls = [];
      return OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'old-token',
        refreshIdTokenProvider: noRefresh
            ? null
            : refresh ??
                  () async {
                    refreshCalls.add('refresh');
                    return 'new-token';
                  },
        client: bridge.client,
      );
    }

    test(
      'plain reply: 401 then success, same request ID, fresh token',
      () async {
        final bridge = _Bridge([401, 200]);
        final reply = await gatewayFor(bridge).sendMessages(_messages);
        expect(reply.content, 'Tubig.');
        expect(bridge.questions, hasLength(2));
        expect(refreshCalls, ['refresh']);
        final first = bridge.questions[0].headers;
        final second = bridge.questions[1].headers;
        expect(first['Authorization'], 'Bearer old-token');
        expect(second['Authorization'], 'Bearer new-token');
        expect(
          second[OllamaTutorGateway.requestIdHeader],
          first[OllamaTutorGateway.requestIdHeader],
        );
        expect(first[OllamaTutorGateway.requestIdHeader], isNotEmpty);
      },
    );

    test('streamed reply: 401 before the stream, then the stream', () async {
      final bridge = _Bridge([401, 200], stream: true);
      final partials = <String>[];
      final reply = await gatewayFor(bridge)
          .sendMessages(_messages, onPartial: partials.add);
      expect(reply.content, 'Tubig.');
      expect(bridge.questions.map((r) => r.url.path), [
        '/ai/chat/stream',
        '/ai/chat/stream',
      ]);
      expect(
        bridge.questions[1].headers[OllamaTutorGateway.requestIdHeader],
        bridge.questions[0].headers[OllamaTutorGateway.requestIdHeader],
      );
      expect(bridge.questions[1].headers['Authorization'], 'Bearer new-token');
    });

    test('a second 401 is shown, not retried again', () async {
      final bridge = _Bridge([401, 401, 401]);
      await expectLater(
        gatewayFor(bridge).sendMessages(_messages),
        throwsA(
          isA<TutorFailure>().having(
            (f) => f.message,
            'message',
            'The Firebase ID token is invalid.',
          ),
        ),
      );
      expect(bridge.questions, hasLength(2));
      expect(refreshCalls, hasLength(1));
    });

    for (final status in [403, 429, 500, 503]) {
      test('HTTP $status is never retried', () async {
        final bridge = _Bridge([status, 200]);
        await expectLater(
          gatewayFor(bridge).sendMessages(_messages),
          throwsA(isA<TutorFailure>()),
        );
        expect(bridge.questions, hasLength(1));
        expect(refreshCalls, isEmpty);
      });
    }

    test('no refresh provider: the 401 is shown', () async {
      final bridge = _Bridge([401, 200]);
      await expectLater(
        gatewayFor(bridge, noRefresh: true).sendMessages(_messages),
        throwsA(isA<TutorFailure>()),
      );
      expect(bridge.questions, hasLength(1));
    });

    test('no fresh token: the 401 is shown, nothing resent', () async {
      final bridge = _Bridge([401, 200]);
      await expectLater(
        gatewayFor(bridge, refresh: () async => null).sendMessages(_messages),
        throwsA(
          isA<TutorFailure>().having(
            (f) => f.message,
            'message',
            'The Firebase ID token is invalid.',
          ),
        ),
      );
      expect(bridge.questions, hasLength(1));
    });

    test('a refresh that fails reports the sign-in problem', () async {
      final bridge = _Bridge([401, 200]);
      await expectLater(
        gatewayFor(
          bridge,
          refresh: () async => throw const AuthFailure(
            'Check your internet connection.',
            isOffline: true,
          ),
        ).sendMessages(_messages),
        throwsA(isA<AuthFailure>()),
      );
      expect(bridge.questions, hasLength(1));
    });

    test('an error after the stream started is not retried', () async {
      var questions = 0;
      final client = MockClient.streaming((request, body) async {
        questions++;
        final events = [
          {'type': 'start', 'model': 'qwen2.5:3b'},
          {'type': 'delta', 'text': 'Tu'},
          {'type': 'error', 'detail': 'The local AI tutor stopped responding.'},
        ].map((e) => '${jsonEncode(e)}\n').join();
        return http.StreamedResponse(
          Stream.value(utf8.encode(events)),
          200,
          headers: {'content-type': 'application/x-ndjson'},
        );
      });
      var refreshed = 0;
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'old-token',
        refreshIdTokenProvider: () async {
          refreshed++;
          return 'new-token';
        },
        client: client,
      );
      await expectLater(
        gateway.sendMessages(_messages, onPartial: (_) {}),
        throwsA(isA<TutorFailure>()),
      );
      expect(questions, 1);
      expect(refreshed, 0);
    });
  });

  group('Gap A: FirebaseAuthGateway.tutorIdToken(forceRefresh)', () {
    test(
      'uses the cached token by default and a new one when forced',
      () async {
        final user = _FakeUser();
        final gateway = FirebaseAuthGateway(firebaseAuth: _FakeAuth(user));
        expect(await gateway.tutorIdToken(), _token('cached'));
        expect(await gateway.tutorIdToken(forceRefresh: true), _token('fresh'));
        expect(user.refreshes, [false, true]);
      },
    );
  });

  group('Gap B: prepare() keeps the sign-in problem', () {
    OllamaTutorGateway gatewayWith(
      Future<String?> Function() tokens,
      List<http.Request> sent,
    ) => OllamaTutorGateway(
      apiBaseUrl: 'http://127.0.0.1:8000',
      idTokenProvider: tokens,
      client: MockClient((request) async {
        sent.add(request);
        return http.Response(jsonEncode({'state': 'ready'}), 200);
      }),
    );

    test('offline: its message, and it may clear by itself', () async {
      final sent = <http.Request>[];
      final availability = await gatewayWith(
        () async => throw const AuthFailure(
          'Check your internet connection.',
          isOffline: true,
        ),
        sent,
      ).prepare();
      expect(availability.state, TutorServiceState.unavailable);
      expect(availability.message, 'Check your internet connection.');
      expect(availability.retryable, isTrue);
      expect(sent, isEmpty);
    });

    test('unverified email: its message, not retried by itself', () async {
      final sent = <http.Request>[];
      final availability = await gatewayWith(
        () async => throw const AuthFailure(
          'Verify your email before using the AI Tutor.',
        ),
        sent,
      ).prepare();
      expect(
        availability.message,
        'Verify your email before using the AI Tutor.',
      );
      expect(availability.retryable, isFalse);
      expect(sent, isEmpty);
    });

    test('no token at all still asks the learner to sign in', () async {
      final sent = <http.Request>[];
      final availability = await gatewayWith(() async => null, sent).prepare();
      expect(
        availability.message,
        'Sign in with a verified LearnLite account to use the AI Tutor.',
      );
      expect(sent, isEmpty);
    });

    test('a working token still reaches the server', () async {
      final sent = <http.Request>[];
      final availability = await gatewayWith(
        () async => 'token',
        sent,
      ).prepare();
      expect(availability.state, TutorServiceState.ready);
      expect(sent.single.headers['Authorization'], 'Bearer token');
    });
  });
}
