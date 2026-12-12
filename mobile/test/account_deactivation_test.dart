// Deactivated accounts and sign-in records (IT311 PIT step 2).
//
// The server is the authority: it refuses a deactivated account on every
// request. These tests check the app's side: it recognises the server's
// deactivated answer and shows only a plain notice with Sign out, it tells
// the deactivated answer apart from other 403s, and it records sign-ins and
// sign-outs without ever failing or delaying them.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/auth/account_role.dart';
import 'package:learnlite/features/auth/role_router.dart';

const _base = 'http://learnlite.test:8000';

http.Response _deactivated() => http.Response(
  jsonEncode({'detail': accountDeactivatedMessage}),
  403,
  headers: {
    'content-type': 'application/json',
    accountStatusHeader: 'deactivated',
  },
);

http.Response _learner() => http.Response(
  jsonEncode({
    'uid': 'uid-123',
    'is_admin': false,
    'status': 'learner',
    'roles': <String>[],
    'permissions': <String>[],
  }),
  200,
  headers: {'content-type': 'application/json'},
);

/// A role client whose server answers `/auth/role` with [role] and records
/// every sign-in event body it receives in [events].
AccountRoleClient _client(
  http.Response Function() role, {
  List<Map<String, dynamic>>? events,
  http.Response Function()? eventAnswer,
}) => AccountRoleClient(
  apiBaseUrl: _base,
  idToken: () async => 'id-token',
  client: MockClient((request) async {
    expect(request.headers['authorization'], 'Bearer id-token');
    if (request.url.path == '/auth/role') return role();
    if (request.url.path == '/auth/sign-in-events') {
      expect(request.method, 'POST');
      events?.add(jsonDecode(request.body) as Map<String, dynamic>);
      return eventAnswer?.call() ?? http.Response('{"recorded": true}', 200);
    }
    fail('Unexpected request to ${request.url}');
  }),
);

Future<void> _pumpRouter(
  WidgetTester tester,
  AccountRoleClient client, {
  Future<void> Function()? onSignOut,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: RoleRouter(
        uid: 'uid-123',
        roleClient: client,
        adminStoreFactory: () => throw StateError('No admin dashboard here.'),
        learnerView: const Scaffold(body: Text('Learner dashboard')),
        onSignOut: onSignOut,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('AccountRoleClient', () {
    test('recognises the server deactivated answer', () async {
      final failure = await _client(_deactivated)
          .fetch()
          .then<AccountRoleFailure?>((_) => null)
          .catchError((Object error) => error as AccountRoleFailure);
      expect(failure, isNotNull);
      expect(failure!.isDeactivated, isTrue);
      expect(failure.message, accountDeactivatedMessage);
    });

    test('another 403 is not treated as deactivated', () async {
      final failure = await _client(
        () => http.Response('{"detail": "Verify your email before continuing."}', 403),
      ).fetch().then<AccountRoleFailure?>((_) => null).catchError(
        (Object error) => error as AccountRoleFailure,
      );
      expect(failure!.isDeactivated, isFalse);
      expect(failure.message, 'Verify your email before continuing.');
    });

    test('records sign-ins and sign-outs with the token only', () async {
      final events = <Map<String, dynamic>>[];
      final client = _client(_learner, events: events);
      expect(await client.recordSignInEvent('sign_in'), isTrue);
      expect(await client.recordSignInEvent('sign_out'), isTrue);
      // The body names only the kind: the server takes the account and the
      // time from the verified token.
      expect(events, [
        {'kind': 'sign_in'},
        {'kind': 'sign_out'},
      ]);
    });

    test('recording never throws and reports failure as false', () async {
      final events = <Map<String, dynamic>>[];
      expect(
        await _client(
          _learner,
          events: events,
          eventAnswer: () => http.Response('{"detail": "x"}', 500),
        ).recordSignInEvent('sign_in'),
        isFalse,
      );
      final offline = AccountRoleClient(
        apiBaseUrl: _base,
        idToken: () async => 'id-token',
        client: MockClient((_) async => throw const SocketLikeException()),
      );
      expect(await offline.recordSignInEvent('sign_in'), isFalse);
      final noToken = AccountRoleClient(
        apiBaseUrl: _base,
        idToken: () async => null,
        client: MockClient((_) async => fail('No request without a token')),
      );
      expect(await noToken.recordSignInEvent('sign_in'), isFalse);
      final unconfigured = AccountRoleClient(
        apiBaseUrl: '',
        idToken: () async => 'id-token',
        client: MockClient((_) async => fail('No request without a server')),
      );
      expect(await unconfigured.recordSignInEvent('sign_in'), isFalse);
      // Only the two known kinds are sent.
      final unknownKind = <Map<String, dynamic>>[];
      expect(
        await _client(_learner, events: unknownKind).recordSignInEvent('failed'),
        isFalse,
      );
      expect(unknownKind, isEmpty);
    });
  });

  group('RoleRouter', () {
    testWidgets('a deactivated account sees only the notice and Sign out', (tester) async {
      var signedOut = 0;
      final events = <Map<String, dynamic>>[];
      await _pumpRouter(
        tester,
        _client(_deactivated, events: events),
        onSignOut: () async => signedOut++,
      );
      expect(find.byKey(const ValueKey('account-deactivated')), findsOneWidget);
      expect(find.text(accountDeactivatedMessage), findsOneWidget);
      expect(find.text('Learner dashboard'), findsNothing);
      // No sign-in is recorded for a refused account.
      expect(events, isEmpty);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(signedOut, 1);
    });

    testWidgets('an active learner opens the dashboard and the sign-in is recorded', (tester) async {
      final events = <Map<String, dynamic>>[];
      await _pumpRouter(tester, _client(_learner, events: events));
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byKey(const ValueKey('account-deactivated')), findsNothing);
      expect(events, [
        {'kind': 'sign_in'},
      ]);
    });

    testWidgets('a failed sign-in record does not block the dashboard', (tester) async {
      await _pumpRouter(
        tester,
        _client(_learner, eventAnswer: () => http.Response('', 503)),
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
    });
  });
}

class SocketLikeException implements Exception {
  const SocketLikeException();
}
