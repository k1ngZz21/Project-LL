import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/tutor/tutor_endpoints.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';

const remote = 'https://tutor.example.org';
const lan = 'http://192.168.1.10:8000';
final _messages = [
  const TutorMessage(role: TutorMessageRole.user, content: 'Hello?'),
];

/// Answers like a LearnLite server for the hosts listed as up; any other host
/// fails like an unreachable address.
class FakeServers {
  FakeServers(this.up);

  final Set<String> up;
  final requests = <http.Request>[];

  int count(String host, String path) => requests
      .where((r) => r.url.host == host && r.url.path == path)
      .length;

  late final client = MockClient((request) async {
    requests.add(request);
    if (!up.contains(request.url.host)) {
      throw http.ClientException('Connection refused', request.url);
    }
    return switch (request.url.path) {
      '/health' => http.Response(jsonEncode({'status': 'ok'}), 200),
      '/ai/prepare' => http.Response(jsonEncode({'state': 'ready'}), 200),
      '/ai/chat' => http.Response(
        jsonEncode({'response': 'Hi from ${request.url.host}.'}),
        200,
      ),
      _ => http.Response(jsonEncode({'detail': 'Not Found'}), 404),
    };
  });
}

void main() {
  group('TutorEndpointSelector', () {
    test('one address is used without a health check', () async {
      final servers = FakeServers({});
      final selector = TutorEndpointSelector([remote], client: servers.client);
      expect(await selector.pick(), remote);
      expect(servers.requests, isEmpty);
    });

    test('the Internet address comes first when it answers', () async {
      final servers = FakeServers({'tutor.example.org', '192.168.1.10'});
      final selector = TutorEndpointSelector([
        remote,
        lan,
      ], client: servers.client);
      expect(await selector.pick(), remote);
      expect(servers.count('192.168.1.10', '/health'), 0);
    });

    test('the classroom Wi-Fi is used when the Internet address is down',
        () async {
      final servers = FakeServers({'192.168.1.10'});
      final selector = TutorEndpointSelector([
        remote,
        lan,
      ], client: servers.client);
      expect(await selector.pick(), lan);
      expect(selector.isFallback(lan), isTrue);
    });

    test('nothing answers: null', () async {
      final servers = FakeServers({});
      final selector = TutorEndpointSelector([
        remote,
        lan,
      ], client: servers.client);
      expect(await selector.pick(), isNull);
    });

    test('results are cached, then checked again when they expire', () async {
      var now = DateTime(2026, 12, 5, 9);
      final servers = FakeServers({'tutor.example.org'});
      final selector = TutorEndpointSelector(
        [remote, lan],
        client: servers.client,
        clock: () => now,
      );
      for (var i = 0; i < 5; i++) {
        expect(await selector.pick(), remote);
      }
      expect(servers.count('tutor.example.org', '/health'), 1);
      now = now.add(const Duration(seconds: 61));
      await selector.pick();
      expect(servers.count('tutor.example.org', '/health'), 2);
    });

    test('a failed address is skipped until its result expires', () async {
      var now = DateTime(2026, 12, 5, 9);
      final servers = FakeServers({'192.168.1.10'});
      final selector = TutorEndpointSelector(
        [remote, lan],
        client: servers.client,
        clock: () => now,
      );
      expect(await selector.pick(), lan);
      expect(await selector.pick(), lan);
      expect(servers.count('tutor.example.org', '/health'), 1);
      servers.up.add('tutor.example.org');
      now = now.add(const Duration(seconds: 16));
      // The Internet address is back; its failure has expired.
      expect(await selector.pick(), remote);
    });

    test('markFailed moves to the next address at once', () async {
      final servers = FakeServers({'tutor.example.org', '192.168.1.10'});
      final selector = TutorEndpointSelector([
        remote,
        lan,
      ], client: servers.client);
      expect(await selector.pick(), remote);
      selector.markFailed(remote);
      expect(await selector.pick(), lan);
      selector.reset();
      expect(await selector.pick(), remote);
    });

    test('checks running at the same time share one probe', () async {
      final gate = Completer<void>();
      var probes = 0;
      final client = MockClient((request) async {
        probes++;
        await gate.future;
        return http.Response('{}', 200);
      });
      final selector = TutorEndpointSelector([remote, lan], client: client);
      final picks = [selector.pick(), selector.pick(), selector.pick()];
      gate.complete();
      expect(await Future.wait(picks), [remote, remote, remote]);
      expect(probes, 1);
    });

    test('a slow address counts as down', () async {
      final client = MockClient((request) async {
        if (request.url.host == 'tutor.example.org') {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return http.Response('{}', 200);
      });
      final selector = TutorEndpointSelector(
        [remote, lan],
        client: client,
        probeTimeout: const Duration(milliseconds: 20),
      );
      expect(await selector.pick(), lan);
    });

    test('blank and repeated addresses are ignored', () {
      final selector = TutorEndpointSelector([remote, ' ', '$remote/', lan]);
      expect(selector.candidates, [remote, lan]);
    });
  });

  group('OllamaTutorGateway with two addresses', () {
    OllamaTutorGateway gatewayFor(FakeServers servers) => OllamaTutorGateway(
      apiBaseUrl: remote,
      lanApiBaseUrl: lan,
      idTokenProvider: () async => 'token',
      client: servers.client,
      releaseMode: true,
      allowLanHttp: true,
    );

    test('questions go through the Internet address when it is up', () async {
      final servers = FakeServers({'tutor.example.org', '192.168.1.10'});
      final reply = await gatewayFor(servers).sendMessages(_messages);
      expect(reply.content, 'Hi from tutor.example.org.');
    });

    test('questions fall back to the classroom Wi-Fi', () async {
      final servers = FakeServers({'192.168.1.10'});
      final gateway = gatewayFor(servers);
      expect(
        (await gateway.prepare()).state,
        TutorServiceState.ready,
      );
      final reply = await gateway.sendMessages(_messages);
      expect(reply.content, 'Hi from 192.168.1.10.');
    });

    test('nothing reachable: the friendly offline message', () async {
      final servers = FakeServers({});
      final gateway = gatewayFor(servers);
      final availability = await gateway.prepare();
      expect(availability.state, TutorServiceState.unavailable);
      expect(availability.message, OllamaTutorGateway.offlineMessage);
      expect(availability.retryable, isTrue);
      await expectLater(
        gateway.sendMessages(_messages),
        throwsA(
          isA<TutorFailure>()
              .having((f) => f.message, 'message', OllamaTutorGateway.offlineMessage)
              .having((f) => f.kind, 'kind', TutorFailureKind.networkUnreachable),
        ),
      );
      expect(
        servers.requests.where((r) => r.url.path.startsWith('/ai/')),
        isEmpty,
        reason: 'no question is sent when no server answered the check',
      );
    });

    test('every question carries a new request ID', () async {
      final servers = FakeServers({'tutor.example.org'});
      final gateway = gatewayFor(servers);
      await gateway.sendMessages(_messages);
      await gateway.sendMessages(_messages);
      final ids = [
        for (final request in servers.requests)
          if (request.url.path == '/ai/chat')
            request.headers[OllamaTutorGateway.requestIdHeader],
      ];
      expect(ids, hasLength(2));
      expect(ids.toSet(), hasLength(2));
      for (final id in ids) {
        expect(id, matches(RegExp(r'^[A-Za-z0-9-]{8,64}$')));
      }
    });

    test('a question that failed to send is not resent by itself', () async {
      var chatPosts = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/health') return http.Response('{}', 200);
        chatPosts++;
        throw http.ClientException('Connection reset by peer', request.url);
      });
      final gateway = OllamaTutorGateway(
        apiBaseUrl: remote,
        lanApiBaseUrl: lan,
        idTokenProvider: () async => 'token',
        client: client,
      );
      await expectLater(
        gateway.sendMessages(_messages),
        throwsA(isA<TutorFailure>()),
      );
      expect(chatPosts, 1);
    });

    test('a failed Internet address is skipped on the next question', () async {
      final servers = FakeServers({'tutor.example.org', '192.168.1.10'});
      final gateway = gatewayFor(servers);
      expect((await gateway.sendMessages(_messages)).content,
          'Hi from tutor.example.org.');
      servers.up.remove('tutor.example.org');
      await expectLater(
        gateway.sendMessages(_messages),
        throwsA(isA<TutorFailure>()),
      );
      // The learner taps Retry: the classroom Wi-Fi answers.
      expect((await gateway.sendMessages(_messages)).content,
          'Hi from 192.168.1.10.');
    });

    test('release builds still refuse plain HTTP to a public address', () {
      final gateway = OllamaTutorGateway(
        apiBaseUrl: remote,
        lanApiBaseUrl: 'http://tutor.example.org:8000',
        idTokenProvider: () async => 'token',
        releaseMode: true,
        allowLanHttp: true,
      );
      expect(gateway.configurationMessage, isNotNull);
    });

    test('release builds refuse a LAN address without the LAN HTTP flag', () {
      final gateway = OllamaTutorGateway(
        apiBaseUrl: remote,
        lanApiBaseUrl: lan,
        idTokenProvider: () async => 'token',
        releaseMode: true,
        allowLanHttp: false,
      );
      expect(gateway.configurationMessage, isNotNull);
    });

    test('a 409 duplicate is explained', () {
      expect(
        OllamaTutorGateway.httpStatusFailure(409).message,
        contains('already sent'),
      );
    });
  });
}
