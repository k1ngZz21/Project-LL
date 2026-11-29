import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';

/// The Tutor gateway's Learning Room fields, cut-off replies and stopping.
void main() {
  const user = [TutorMessage(role: TutorMessageRole.user, content: 'Teach me')];

  OllamaTutorGateway gatewayWith(http.Client client) => OllamaTutorGateway(
    apiBaseUrl: 'http://127.0.0.1:8000',
    idTokenProvider: () async => 'token',
    client: client,
  );

  test('lesson and level are sent only when given', () async {
    final bodies = <Map<String, dynamic>>[];
    final gateway = gatewayWith(
      MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({'response': 'Hi'}), 200);
      }),
    );
    addTearDown(gateway.close);

    await gateway.sendMessages(user);
    expect(bodies.last.containsKey('lesson'), isFalse);
    expect(bodies.last.containsKey('level'), isFalse);

    await gateway.sendMessages(
      user,
      level: 'advanced',
      lesson: const TutorLesson(title: 'Greetings', step: 'summary'),
    );
    expect(bodies.last['level'], 'advanced');
    expect(bodies.last['lesson'], {'title': 'Greetings', 'step': 'summary'});
  });

  test('invalid lesson fields are refused before any request', () async {
    var requests = 0;
    final gateway = gatewayWith(
      MockClient((request) async {
        requests++;
        return http.Response('{}', 200);
      }),
    );
    addTearDown(gateway.close);
    for (final call in [
      () => gateway.sendMessages(user, level: 'expert'),
      () => gateway.sendMessages(
        user,
        lesson: const TutorLesson(title: 'Greetings', step: 'dance'),
      ),
      () => gateway.sendMessages(user, lesson: const TutorLesson(title: ' ')),
    ]) {
      await expectLater(call(), throwsA(isA<TutorFailure>()));
    }
    expect(requests, 0);
  });

  test('truncated is read from plain and streamed replies', () async {
    final plain = gatewayWith(
      MockClient(
        (request) async => http.Response(
          jsonEncode({'response': 'Part one.', 'truncated': true}),
          200,
        ),
      ),
    );
    addTearDown(plain.close);
    expect((await plain.sendMessages(user)).truncated, isTrue);

    final streamed = gatewayWith(
      MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          Stream.value(
            utf8.encode(
              '${jsonEncode({'type': 'delta', 'text': 'Part'})}\n'
              '${jsonEncode({'type': 'done', 'response': 'Part one.', 'truncated': true})}\n',
            ),
          ),
          200,
          headers: {'content-type': 'application/x-ndjson'},
        ),
      ),
    );
    addTearDown(streamed.close);
    final reply = await streamed.sendMessages(user, onPartial: (_) {});
    expect(reply.content, 'Part one.');
    expect(reply.truncated, isTrue);
  });

  test('a stopped stream ends with a cancelled failure and no reply', () async {
    final events = StreamController<List<int>>();
    addTearDown(events.close);
    final gateway = gatewayWith(
      MockClient.streaming(
        (request, body) async => http.StreamedResponse(
          events.stream,
          200,
          headers: {'content-type': 'application/x-ndjson'},
        ),
      ),
    );
    addTearDown(gateway.close);
    final cancellation = TutorCancellation();
    final partials = <String>[];
    final reply = gateway.sendMessages(
      user,
      cancellation: cancellation,
      onPartial: partials.add,
    );
    events.add(utf8.encode('${jsonEncode({'type': 'delta', 'text': 'Hel'})}\n'));
    await Future<void>.delayed(Duration.zero);
    cancellation.cancel();
    await expectLater(
      reply,
      throwsA(
        isA<TutorFailure>().having(
          (f) => f.kind,
          'kind',
          TutorFailureKind.cancelled,
        ),
      ),
    );
    expect(partials, ['Hel']);
  });

  test('a request stopped before it is answered is cancelled', () async {
    final answer = Completer<http.Response>();
    final gateway = gatewayWith(MockClient((request) => answer.future));
    addTearDown(gateway.close);
    final cancellation = TutorCancellation();
    final reply = gateway.sendMessages(user, cancellation: cancellation);
    await Future<void>.delayed(Duration.zero);
    cancellation.cancel();
    await expectLater(
      reply,
      throwsA(
        isA<TutorFailure>().having(
          (f) => f.kind,
          'kind',
          TutorFailureKind.cancelled,
        ),
      ),
    );
    answer.complete(http.Response(jsonEncode({'response': 'late'}), 200));
  });
}
