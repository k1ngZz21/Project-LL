import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/admin/data/admin_store.dart';
import 'package:learnlite/admin/learnlite/config.dart';
import 'package:learnlite/admin/screens/admin_shell.dart';
import 'package:learnlite/core/auth/account_role.dart';
import 'package:learnlite/core/auth/firebase_auth_core.dart';
import 'package:learnlite/core/startup/startup_progress.dart';
import 'package:learnlite/features/auth/role_router.dart';

import 'admin_console_test.dart' show FakeServer;
import 'package:shared_preferences/shared_preferences.dart';

const _config = LearnLiteConfig(apiBaseUrl: 'http://learnlite.test:8000');

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

AccountRoleClient _roleClient(http.Response Function() answer) => AccountRoleClient(
      apiBaseUrl: 'http://learnlite.test:8000/',
      idToken: () async => 'id-token',
      client: MockClient((req) async {
        // The router also records the sign-in (best effort) once the role
        // is confirmed; that request is answered, not checked here.
        if (req.url.path == '/auth/sign-in-events') return _json({'recorded': true});
        expect(req.url.path, '/auth/role');
        expect(req.headers['authorization'], 'Bearer id-token');
        return answer();
      }),
    );

Map<String, Object> _role(List<String> roles, List<String> permissions, {String status = 'active'}) => {
      'uid': 'uid-123',
      'is_admin': roles.isNotEmpty,
      'status': roles.isEmpty ? status : 'active',
      'roles': roles,
      'permissions': permissions,
    };

const _learnerView = Scaffold(body: Text('Learner dashboard'));

Future<void> _pumpRouter(
  WidgetTester tester, {
  required AccountRoleClient? client,
  required FakeServer server,
  StartupProgress? startup,
  String? roleUnavailableReason,
  Duration recheckAfter = const Duration(seconds: 60),
  String uid = 'uid-123',
  Key? key,
}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: RoleRouter(
      key: key,
      uid: uid,
      recheckAfter: recheckAfter,
      roleClient: client,
      adminStoreFactory: () => AdminStore(
        config: _config,
        httpClient: server.client,
        identity: server.identity,
      ),
      learnerView: _learnerView,
      startup: startup,
      roleUnavailableReason: roleUnavailableReason,
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

/// The app goes to the background and comes back.
Future<void> _resume(WidgetTester tester) async {
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
  // The re-check answers asynchronously; its notice needs one more frame.
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pumpAndSettle();
}

/// A role client whose answer can change between checks; counts the checks.
class _ChangingRole {
  _ChangingRole(this.answer);
  http.Response Function() answer;
  int checks = 0;

  late final client = AccountRoleClient(
    apiBaseUrl: 'http://learnlite.test:8000',
    idToken: () async => 'id-token',
    client: MockClient((req) async {
      if (req.url.path == '/auth/sign-in-events') return _json({'recorded': true});
      if (req.url.path != '/auth/role') return _json({'detail': 'Not Found'}, 404);
      checks++;
      try {
        return answer();
      } catch (error) {
        debugPrint('answer threw $error');
        rethrow;
      }
    }),
  );
}

const _adminPermissions = ['dashboard.view', 'modules.view'];

http.Response _deactivatedAnswer() => http.Response(
      jsonEncode({'detail': accountDeactivatedMessage}),
      403,
      headers: {'content-type': 'application/json', accountStatusHeader: 'deactivated'},
    );

void main() {
  // AdminStore remembers its last session id (SharedPreferences on
  // Android); without a mock the plugin call never returns in a test.
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(AdminAccess.clear);

  group('role check again when the app resumes', () {
    testWidgets('within 60 seconds of the last check nothing is asked', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
      final role = _ChangingRole(() => _json(_role(['ADMIN'], _adminPermissions)));
      await _pumpRouter(tester, client: role.client, server: server);
      expect(role.checks, 1);
      role.answer = () => _json(_role([], []));
      await _resume(tester);
      expect(role.checks, 1);
      expect(find.byType(AdminShell), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('an administrator whose role was removed leaves the dashboard and is told why', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
      final role = _ChangingRole(() => _json(_role(['ADMIN'], _adminPermissions)));
      await _pumpRouter(tester, client: role.client, server: server, recheckAfter: Duration.zero);
      expect(find.byType(AdminShell), findsOneWidget);

      role.answer = () => _json(_role([], []));
      await _resume(tester);
      expect(role.checks, 2);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.textContaining(RoleRouter.roleRemovedMessage), findsOneWidget);
      // The admin session on the server was ended, the Firebase sign-in kept.
      expect(server.to('DELETE', '/admin/sessions/current'), hasLength(1));
      expect(server.identity.signOuts, 0);
      expect(AdminAccess.openDashboard, isNull);
      expect(AdminAccess.role.value?.isAdmin, isFalse);
      await _unmount(tester);
    });

    testWidgets('a suspended administrator leaves the dashboard with the reason', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
      final role = _ChangingRole(() => _json(_role(['ADMIN'], _adminPermissions)));
      await _pumpRouter(tester, client: role.client, server: server, recheckAfter: Duration.zero);

      role.answer = () => _json(_role([], [], status: 'suspended'));
      await _resume(tester);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining(RoleRouter.suspendedMessage), findsOneWidget);
      expect(AdminAccess.adminAccessProblem.value?.message, RoleRouter.suspendedMessage);
      expect(AdminAccess.openDashboard, isNull);
      await _unmount(tester);
    });

    testWidgets('a deactivated account gets only the notice, from the dashboard or the learner view', (tester) async {
      for (final admin in [true, false]) {
        final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
        final role = _ChangingRole(
          () => _json(admin ? _role(['ADMIN'], _adminPermissions) : _role([], [])),
        );
        await _pumpRouter(tester, client: role.client, server: server, recheckAfter: Duration.zero);
        expect(find.byType(AdminShell), admin ? findsOneWidget : findsNothing);

        role.answer = _deactivatedAnswer;
        await _resume(tester);
        expect(find.byKey(const ValueKey('account-deactivated')), findsOneWidget, reason: 'admin: $admin');
        expect(find.byType(AdminShell), findsNothing);
        expect(find.text('Learner dashboard'), findsNothing);
        expect(AdminAccess.role.value, isNull);
        expect(AdminAccess.openDashboard, isNull);
        if (admin) expect(server.to('DELETE', '/admin/sessions/current'), hasLength(1));
        await _unmount(tester);
      }
    });

    testWidgets('an unreachable server grants nothing and takes nothing away', (tester) async {
      for (final admin in [true, false]) {
        final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
        final role = _ChangingRole(
          () => _json(admin ? _role(['ADMIN'], _adminPermissions) : _role([], [])),
        );
        await _pumpRouter(tester, client: role.client, server: server, recheckAfter: Duration.zero);
        final sessions = server.to('POST', '/admin/sessions').length;

        role.answer = () => throw http.ClientException('XMLHttpRequest error.');
        await _resume(tester);
        expect(role.checks, 2);
        if (admin) {
          expect(find.byType(AdminShell), findsOneWidget);
          expect(server.to('DELETE', '/admin/sessions/current'), isEmpty);
        } else {
          expect(find.text('Learner dashboard'), findsOneWidget);
          expect(find.byType(AdminShell), findsNothing);
        }
        expect(server.to('POST', '/admin/sessions'), hasLength(sessions));
        await _unmount(tester);
      }
    });

    testWidgets('a learner who became an administrator gets the dashboard through the session start', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
      final role = _ChangingRole(() => _json(_role([], [])));
      await _pumpRouter(tester, client: role.client, server: server, recheckAfter: Duration.zero);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), isEmpty);

      role.answer = () => _json(_role(['ADMIN'], _adminPermissions));
      await _resume(tester);
      // The server started the session; the client granted nothing itself.
      expect(server.to('POST', '/admin/sessions'), hasLength(1));
      expect(find.byType(AdminShell), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('an administrator who chose the learner view is not sent back to the dashboard', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
      final role = _ChangingRole(() => _json(_role(['ADMIN'], _adminPermissions)));
      await _pumpRouter(tester, client: role.client, server: server, recheckAfter: Duration.zero);
      await tester.tap(find.text('Learner view'));
      await tester.pumpAndSettle();

      await _resume(tester);
      expect(role.checks, 2);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), hasLength(1));
      expect(AdminAccess.openDashboard, isNotNull);
      await _unmount(tester);
    });

    testWidgets('still an administrator: a session the server ended is left with its reason', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
      final role = _ChangingRole(() => _json(_role(['ADMIN'], _adminPermissions)));
      await _pumpRouter(tester, client: role.client, server: server, recheckAfter: Duration.zero);
      final whoAmI = server.to('GET', '/admin/session').length;

      server.sessionRevoked = true;
      await _resume(tester);
      expect(server.to('GET', '/admin/session').length, greaterThan(whoAmI));
      expect(find.byType(AdminShell), findsNothing);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.textContaining('may have been revoked'), findsOneWidget);
      await _unmount(tester);
    });
  });

  group('roles the app cannot be talked into', () {
    testWidgets('an unknown role or a missing or non-boolean is_admin is a learner', (tester) async {
      for (final body in <Map<String, Object>>[
        {'uid': 'uid-123', 'status': 'active', 'roles': ['OWNER'], 'permissions': ['dashboard.view']},
        {'uid': 'uid-123', 'is_admin': 'true', 'status': 'active', 'roles': ['ADMIN'], 'permissions': []},
        {'uid': 'uid-123', 'is_admin': 1, 'status': 'active', 'roles': ['ADMIN'], 'permissions': []},
        {'uid': 'uid-123', 'role': 'admin', 'isAdmin': true},
      ]) {
        final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
        await _pumpRouter(tester, client: _roleClient(() => _json(body)), server: server);
        expect(find.text('Learner dashboard'), findsOneWidget, reason: '$body');
        expect(find.byType(AdminShell), findsNothing, reason: '$body');
        expect(server.to('POST', '/admin/sessions'), isEmpty, reason: '$body');
        expect(AdminAccess.openDashboard, isNull, reason: '$body');
        await _unmount(tester);
      }
    });

    testWidgets('switching accounts drops the previous administrator', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: _adminPermissions);
      await _pumpRouter(
        tester,
        key: const ValueKey('role:uid-123'),
        client: _roleClient(() => _json(_role(['ADMIN'], _adminPermissions))),
        server: server,
      );
      expect(find.byType(AdminShell), findsOneWidget);
      expect(AdminAccess.openDashboard, isNotNull);

      // AuthGate keys the router by uid, so another account gets a new one.
      await _pumpRouter(
        tester,
        key: const ValueKey('role:uid-456'),
        uid: 'uid-456',
        client: _roleClient(() => _json({..._role([], []), 'uid': 'uid-456'})),
        server: server,
      );
      expect(find.byType(AdminShell), findsNothing);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(AdminAccess.role.value?.uid, 'uid-456');
      expect(AdminAccess.role.value?.isAdmin, isFalse);
      expect(AdminAccess.openDashboard, isNull);
      await _unmount(tester);
    });
  });

  group('role routing after the shared sign-in', () {
    testWidgets('a learner goes to the learner dashboard', (tester) async {
      final server = FakeServer();
      await _pumpRouter(tester, client: _roleClient(() => _json(_role([], []))), server: server);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
      expect(AdminAccess.role.value?.isAdmin, isFalse);
      expect(AdminAccess.openDashboard, isNull);
    });

    testWidgets('without a classroom server the learner dashboard opens at once', (tester) async {
      final server = FakeServer();
      await _pumpRouter(tester, client: null, server: server);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.requests, isEmpty);
      // No configuration problem was reported, so Settings shows no notice.
      expect(AdminAccess.roleCheckUnavailable.value, isNull);
    });

    testWidgets('a build without a server address opens the learner view and reports why', (tester) async {
      final server = FakeServer();
      const reason = 'The classroom server is not configured in this build (LEARNLITE_API_BASE_URL).';
      await _pumpRouter(tester, client: null, server: server, roleUnavailableReason: reason);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(server.requests, isEmpty);
      expect(AdminAccess.roleCheckUnavailable.value, reason);
      expect(AdminAccess.role.value, isNull);
    });

    testWidgets('a role client without an address is reported too', (tester) async {
      final server = FakeServer();
      await _pumpRouter(
        tester,
        client: AccountRoleClient(apiBaseUrl: '', idToken: () async => 'id-token'),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.requests, isEmpty);
      expect(AdminAccess.roleCheckUnavailable.value, contains('not configured'));
    });

    testWidgets('a role check that times out falls back to the learner dashboard', (tester) async {
      final server = FakeServer();
      final client = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        timeout: const Duration(milliseconds: 20),
        client: MockClient((req) => Completer<http.Response>().future),
      );
      await _pumpRouter(tester, client: client, server: server);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
      // A reachable-but-slow server is not a build configuration problem.
      expect(AdminAccess.roleCheckUnavailable.value, isNull);
      // But the unchecked role is recorded for Settings, with a retry.
      final problem = AdminAccess.adminAccessProblem.value!;
      expect(problem.isNetwork, isTrue);
      expect(problem.message, contains('in time'));
      expect(AdminAccess.retryAdminAccess, isNotNull);
      expect(AdminAccess.openDashboard, isNull);
    });

    testWidgets('an admin whose session route is blocked (404) stays in the learner view with the reason', (tester) async {
      final server = FakeServer(adminStatus: 404, adminDetail: 'Not Found');
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['SUPER_ADMIN'], ['roles.manage']))),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining('could not be opened: Admin routes are off'), findsOneWidget);
      expect(AdminAccess.adminAccessProblem.value?.openingDashboard, isTrue);
      // No dashboard entry without a server session; retry is offered instead.
      expect(AdminAccess.openDashboard, isNull);
      expect(AdminAccess.retryAdminAccess, isNotNull);
      expect(server.identity.signOuts, 0);
    });

    testWidgets('an unreachable server (or a request blocked by CORS) keeps the learner view and records why', (tester) async {
      final server = FakeServer();
      final client = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        client: MockClient((req) async => throw http.ClientException('XMLHttpRequest error.', req.url)),
      );
      await _pumpRouter(tester, client: client, server: server);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
      // Not announced on every start (a learner offline is normal)...
      expect(find.byKey(const ValueKey('admin-access-problem')), findsNothing);
      // ...but never dropped: Settings shows it with "Check again".
      final problem = AdminAccess.adminAccessProblem.value!;
      expect(problem.isNetwork, isTrue);
      expect(problem.message, 'The classroom server could not be reached.');
      expect(AdminAccess.retryAdminAccess, isNotNull);
      expect(AdminAccess.role.value, isNull);
      expect(AdminAccess.openDashboard, isNull);
    });

    testWidgets('"Check again" after a failed role check opens the admin dashboard once the server answers', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: const ['dashboard.view']);
      var reachable = false;
      final client = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        client: MockClient((req) async {
          if (!reachable) throw http.ClientException('XMLHttpRequest error.', req.url);
          return _json(_role(['ADMIN'], ['dashboard.view']));
        }),
      );
      await _pumpRouter(tester, client: client, server: server);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), isEmpty);

      reachable = true;
      await AdminAccess.retryAdminAccess!();
      await tester.pumpAndSettle();
      expect(find.byType(AdminShell), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), hasLength(1));
      expect(AdminAccess.adminAccessProblem.value, isNull);
      expect(AdminAccess.retryAdminAccess, isNull);
      expect(AdminAccess.openDashboard, isNotNull);
      await _unmount(tester);
    });

    testWidgets('"Check again" for a learner keeps the learner view and clears the problem', (tester) async {
      final server = FakeServer();
      var reachable = false;
      final client = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        client: MockClient((req) async {
          if (!reachable) throw http.ClientException('Connection refused', req.url);
          return _json(_role([], []));
        }),
      );
      await _pumpRouter(tester, client: client, server: server);
      expect(AdminAccess.adminAccessProblem.value, isNotNull);

      reachable = true;
      await AdminAccess.retryAdminAccess!();
      await tester.pumpAndSettle();
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(AdminAccess.adminAccessProblem.value, isNull);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
    });

    testWidgets('a refused role check (401) is shown at once, never as admin', (tester) async {
      final server = FakeServer();
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json({'detail': 'The Firebase ID token is invalid.'}, 401)),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining('could not confirm your sign-in'), findsOneWidget);
      expect(AdminAccess.adminAccessProblem.value?.isNetwork, isFalse);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
    });

    testWidgets('a server that cannot check sign-ins (503) shows its reason', (tester) async {
      final server = FakeServer();
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json({'detail': 'The LearnLite server cannot check your sign-in right now.'}, 503)),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.textContaining('cannot check your sign-in right now'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
    });

    testWidgets('a suspended administrator is told so and gets no admin access', (tester) async {
      final server = FakeServer();
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role([], [], status: 'suspended'))),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining('administrator account is suspended'), findsOneWidget);
      expect(AdminAccess.role.value?.isAdmin, isFalse);
      expect(AdminAccess.openDashboard, isNull);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
    });

    testWidgets('a learner sees no admin message and no admin entry', (tester) async {
      final server = FakeServer();
      await _pumpRouter(tester, client: _roleClient(() => _json(_role([], []))), server: server);
      expect(find.byKey(const ValueKey('admin-access-problem')), findsNothing);
      expect(AdminAccess.adminAccessProblem.value, isNull);
      expect(AdminAccess.retryAdminAccess, isNull);
      expect(AdminAccess.openDashboard, isNull);
    });

    testWidgets('an Admin goes to the admin dashboard and can switch to the learner view', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: const ['dashboard.view', 'modules.view', 'learners.view']);
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['ADMIN'], ['dashboard.view', 'modules.view', 'learners.view']))),
        server: server,
      );
      expect(find.byType(AdminShell), findsOneWidget);
      expect(find.text('Admin dashboard · Admin'), findsOneWidget);
      // The session was started by the server, with the same Firebase sign-in.
      expect(server.to('POST', '/admin/sessions'), hasLength(1));
      expect(server.identity.signIns, 0);

      await tester.tap(find.text('Learner view'));
      await tester.pumpAndSettle();
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('DELETE', '/admin/sessions/current'), hasLength(1));
      // Still signed in to Firebase as the learner.
      expect(server.identity.signOuts, 0);
      expect(AdminAccess.openDashboard, isNotNull);

      // Settings' "Open admin dashboard" uses this entry.
      AdminAccess.openDashboard!();
      await tester.pumpAndSettle();
      expect(find.byType(AdminShell), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('the role check is the last startup stage; an Admin opens the admin dashboard at 100%', (tester) async {
      final startup = StartupProgress.student();
      for (final s in startup.stages.take(startup.total - 1)) {
        startup.complete(s.id);
      }
      final server = FakeServer(roles: const ['ADMIN'], permissions: const ['dashboard.view']);
      final role = Completer<http.Response>();
      final client = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        client: MockClient((_) => role.future),
      );
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: RoleRouter(
          uid: 'uid-123',
          roleClient: client,
          adminStoreFactory: () => AdminStore(
            config: _config, httpClient: server.client, identity: server.identity),
          learnerView: _learnerView,
          startup: startup,
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Checking your account'), findsOneWidget);
      expect(find.text('93%'), findsOneWidget);
      role.complete(_json(_role(['ADMIN'], ['dashboard.view'])));
      await tester.pumpAndSettle();
      expect(startup.finished, isTrue);
      expect(find.byType(AdminShell), findsOneWidget);
      await _unmount(tester);
      startup.dispose();
    });
    testWidgets('a Super Admin and an Analyst see their role', (tester) async {
      final analyst = FakeServer(roles: const ['ANALYST'], permissions: const ['dashboard.view', 'learners.view']);
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['ANALYST'], ['dashboard.view', 'learners.view']))),
        server: analyst,
      );
      expect(find.text('Admin dashboard · Analyst'), findsOneWidget);
      await _unmount(tester);

      final superAdmin = FakeServer();
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['SUPER_ADMIN'], ['roles.manage']))),
        server: superAdmin,
      );
      expect(find.text('Admin dashboard · Super Admin'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('an old sign-in asks for the password before the admin dashboard opens', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: const ['dashboard.view'])
        ..signInIsOld = true;
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['ADMIN'], ['dashboard.view']))),
        server: server,
      );
      expect(find.byKey(const ValueKey('confirm-admin-password')), findsOneWidget);
      expect(find.textContaining('admin@learnlite.test'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);

      // A wrong password is refused inside the dialog; nothing opens.
      await tester.enterText(find.byKey(const ValueKey('confirm-admin-password-field')), 'wrong');
      await tester.tap(find.byKey(const ValueKey('confirm-admin-password-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('confirm-admin-password')), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(server.identity.reauths, 0);

      await tester.enterText(find.byKey(const ValueKey('confirm-admin-password-field')), 'secret123');
      await tester.tap(find.byKey(const ValueKey('confirm-admin-password-submit')));
      await tester.pumpAndSettle();
      expect(find.byType(AdminShell), findsOneWidget);
      expect(server.identity.reauths, 1);
      // Refused once (old sign-in), then started after the confirmation.
      expect(server.to('POST', '/admin/sessions'), hasLength(2));
      // The same Firebase account throughout: no new sign-in, no sign-out.
      expect(server.identity.signIns, 0);
      expect(server.identity.signOuts, 0);
      await _unmount(tester);
    });

    testWidgets('cancelling the password prompt keeps the learner view and offers a retry', (tester) async {
      final server = FakeServer(roles: const ['ADMIN'], permissions: const ['dashboard.view'])
        ..signInIsOld = true;
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['ADMIN'], ['dashboard.view']))),
        server: server,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining('Confirm your password to open the admin dashboard'), findsOneWidget);
      expect(AdminAccess.retryAdminAccess, isNotNull);
      expect(server.identity.signOuts, 0);
    });

    testWidgets('when the server refuses the admin session the learner view stays signed in', (tester) async {
      final server = FakeServer(adminStatus: 403, adminDetail: 'Administrator access is required.');
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['ADMIN'], ['dashboard.view']))),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining('could not be opened: This account is not a LearnLite administrator'), findsOneWidget);
      // The role answer said admin, but the server refused the session:
      // no admin entry is offered.
      expect(AdminAccess.openDashboard, isNull);
      expect(server.identity.signOuts, 0);
    });

    testWidgets('an unverified account never reaches the admin dashboard', (tester) async {
      final server = FakeServer();
      server.identity.user = const IdentityUser(
        uid: 'uid-123',
        email: 'admin@learnlite.test',
        emailVerified: false,
      );
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['ADMIN'], ['dashboard.view']))),
        server: server,
      );
      expect(find.byType(AdminShell), findsNothing);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
    });

    testWidgets('a role answer for another account is ignored', (tester) async {
      final server = FakeServer();
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json({..._role(['SUPER_ADMIN'], ['roles.manage']), 'uid': 'someone-else'})),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
      expect(AdminAccess.adminAccessProblem.value?.message, contains('another account'));
      expect(AdminAccess.openDashboard, isNull);
    });
  });

  group('AccountRoleClient', () {
    test('tells a missing connection apart from a refusal', () async {
      final offline = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        client: MockClient((req) async => throw http.ClientException('XMLHttpRequest error.', req.url)),
      );
      await expectLater(
        offline.fetch(),
        throwsA(isA<AccountRoleFailure>().having((f) => f.isNetwork, 'isNetwork', isTrue)),
      );
      for (final status in [401, 403, 404, 429, 500, 503]) {
        await expectLater(
          _roleClient(() => _json({'detail': 'x'}, status)).fetch(),
          throwsA(isA<AccountRoleFailure>()
              .having((f) => f.isNetwork, 'isNetwork', isFalse)
              .having((f) => f.statusCode, 'statusCode', status)),
        );
      }
    });

    test('shows the server reason only for 503, never raw detail otherwise', () async {
      await expectLater(
        _roleClient(() => _json({'detail': 'Cannot reach Google.'}, 503)).fetch(),
        throwsA(isA<AccountRoleFailure>().having((f) => f.message, 'message', 'Cannot reach Google.')),
      );
      await expectLater(
        _roleClient(() => _json({'detail': 'internal trace'}, 500)).fetch(),
        throwsA(isA<AccountRoleFailure>().having((f) => f.message, 'message', isNot(contains('trace')))),
      );
      await expectLater(
        _roleClient(() => http.Response('<html>bad gateway</html>', 503)).fetch(),
        throwsA(isA<AccountRoleFailure>().having((f) => f.message, 'message', contains('error 503'))),
      );
    });

    test('parses roles and maps refusals', () async {
      final role = await _roleClient(() => _json(_role(['ADMIN'], ['dashboard.view']))).fetch();
      expect(role.isAdmin, isTrue);
      expect(role.label, 'Admin');
      expect(role.isSuperAdmin, isFalse);
      expect(role.permissions, {'dashboard.view'});

      final suspended = await _roleClient(() => _json(_role([], [], status: 'suspended'))).fetch();
      expect(suspended.isAdmin, isFalse);
      expect(suspended.isSuspended, isTrue);

      for (final status in [403, 404, 500]) {
        await expectLater(
          _roleClient(() => _json({'detail': 'x'}, status)).fetch(),
          throwsA(isA<AccountRoleFailure>().having((f) => f.statusCode, 'statusCode', status)),
        );
      }
      await expectLater(_roleClient(() => http.Response('not json', 200)).fetch(), throwsA(isA<AccountRoleFailure>()));
    });

    test('times out with a clear message', () async {
      final client = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        timeout: const Duration(milliseconds: 20),
        client: MockClient((req) => Completer<http.Response>().future),
      );
      await expectLater(
        client.fetch(),
        throwsA(isA<AccountRoleFailure>().having((f) => f.message, 'message', contains('in time'))),
      );
    });

    test('is not configured without an address', () {
      expect(AccountRoleClient(apiBaseUrl: '', idToken: () async => 't').isConfigured, isFalse);
    });
  });

  group('classroom server address rules', () {
    test('a phone release build allows HTTP only to a private address with the LAN opt-in', () {
      LearnLiteConfig config(String url, {bool lan = false}) =>
          LearnLiteConfig(apiBaseUrl: url, allowLanHttp: lan, strictHttp: true);
      expect(config('').configurationError, contains('not configured'));
      expect(config('http://192.168.1.20:8000').configurationError, contains('HTTPS'));
      expect(config('http://192.168.1.20:8000', lan: true).configurationError, isNull);
      expect(config('http://8.8.8.8:8000', lan: true).configurationError, contains('HTTPS'));
      expect(config('http://classroom.local:8000', lan: true).configurationError, contains('HTTPS'));
      expect(config('https://classroom.example.org').configurationError, isNull);
      expect(
        const LearnLiteConfig(apiBaseUrl: 'http://127.0.0.1:8000', strictHttp: false).configurationError,
        isNull,
      );
    });

    test('same-origin makes the web admin call the server it was loaded from', () {
      final page = Uri.parse('https://admin.example.org/?x=1#top');
      String resolve(String defined, {bool web = true}) =>
          LearnLiteConfig.resolveApiBaseUrl(defined, isWeb: web, pageUri: page);
      expect(resolve('same-origin'), 'https://admin.example.org');
      expect(resolve('same-origin', web: false), '');
      expect(resolve('https://classroom.example.org'), 'https://classroom.example.org');
      expect(resolve(''), 'http://127.0.0.1:8000');
      expect(resolve('', web: false), '');
      // The student Tutor and sync stay unconfigured on the web without a define.
      expect(LearnLiteConfig.resolveApiBaseUrl('', isWeb: true, pageUri: page, webDefault: ''), '');
    });
  });
}
