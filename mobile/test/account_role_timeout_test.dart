import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/auth/account_role.dart';

void main() {
  // On a poor connection a Firebase token refresh could wait indefinitely and
  // keep the learner on "Checking your account" (seen on a phone on weak 4G).
  test('a sign-in token that never arrives ends the role check in time', () async {
    var serverCalls = 0;
    final client = AccountRoleClient(
      apiBaseUrl: 'http://10.0.10.5:8000',
      idToken: () => Completer<String?>().future, // never completes
      client: MockClient((_) async {
        serverCalls++;
        return http.Response('{}', 200);
      }),
      timeout: const Duration(milliseconds: 50),
    );

    final stopwatch = Stopwatch()..start();
    await expectLater(client.fetch(), throwsA(isA<AccountRoleFailure>()));
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(serverCalls, 0);
  });
}
