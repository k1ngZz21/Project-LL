import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/admin/data/admin_store.dart';
import 'package:learnlite/admin/learnlite/config.dart';
import 'package:learnlite/admin/screens/admin_shell.dart';
import 'package:learnlite/core/auth/account_role.dart';
import 'package:learnlite/core/learning_experience/learning_experience.dart';
import 'package:learnlite/features/auth/role_router.dart';

import 'admin_console_test.dart' show FakeServer;
import 'package:shared_preferences/shared_preferences.dart';

/// Easy Mode is an interface preference. It must never make a learner an
/// administrator, and it is never sent with the role check.
void main() {
  // AdminStore remembers its last session id (SharedPreferences on
  // Android); without a mock the plugin call never returns in a test.
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('a learner in Easy Mode is still routed as a learner', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final client = AccountRoleClient(
      apiBaseUrl: 'http://learnlite.test:8000/',
      idToken: () async => 'id-token',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            'uid': 'uid-123',
            'is_admin': false,
            'status': 'active',
            'roles': <String>[],
            'permissions': <String>[],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final server = FakeServer();
    final controller = LearningExperienceController(
      store: MemoryExperienceStore(),
    );
    await controller.bindAccount('uid-123');
    await controller.setExperience(LearningExperience.easy);

    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      LearningExperienceScope(
        controller: controller,
        child: MaterialApp(
          home: RoleRouter(
            uid: 'uid-123',
            roleClient: client,
            adminStoreFactory: () => AdminStore(
              config: const LearnLiteConfig(
                apiBaseUrl: 'http://learnlite.test:8000',
              ),
              httpClient: server.client,
              identity: server.identity,
            ),
            learnerView: const Scaffold(body: Text('Learner dashboard')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Learner dashboard'), findsOneWidget);
    expect(find.byType(AdminShell), findsNothing);
    expect(server.to('POST', '/admin/sessions'), isEmpty);
    // The role check, then the best-effort sign-in record. Neither sends
    // the learning experience.
    expect(
      requests.map((r) => r.url.path),
      ['/auth/role', '/auth/sign-in-events'],
    );
    for (final request in requests) {
      expect(request.url.toString(), isNot(contains('experience')));
      expect(request.body, isNot(contains('experience')));
      expect(
        request.headers.keys.where((k) => k.contains('experience')),
        isEmpty,
      );
    }
    expect(controller.experience, LearningExperience.easy);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
