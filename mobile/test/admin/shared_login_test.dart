import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/admin/admin_app.dart';
import 'package:learnlite/admin/data/admin_store.dart';
import 'package:learnlite/admin/data/session_vault.dart';
import 'package:learnlite/admin/learnlite/config.dart';
import 'package:learnlite/admin/learnlite/learnlite_api.dart';
import 'package:learnlite/admin/screens/admin_shell.dart';
import 'package:learnlite/core/auth/account_role.dart';
import 'package:learnlite/core/auth/firebase_auth_core.dart';
import 'package:learnlite/core/startup/startup_progress.dart';
import 'package:learnlite/features/auth/role_router.dart';
import 'package:learnlite/widgets/startup_screen.dart';

import 'admin_console_test.dart' show FakeServer;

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
}) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: RoleRouter(
      uid: 'uid-123',
      roleClient: client,
      adminStoreFactory: () => AdminStore(
        vault: MemorySessionVault(),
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

void main() {
  tearDown(AdminAccess.clear);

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
    });

    testWidgets('an admin whose session route is blocked (404) stays in the learner view with a message', (tester) async {
      final server = FakeServer(adminStatus: 404, adminDetail: 'Not Found');
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['SUPER_ADMIN'], ['roles.manage']))),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining('could not be opened'), findsOneWidget);
      expect(server.identity.signOuts, 0);
    });

    testWidgets('an unreachable server falls back to the learner dashboard', (tester) async {
      final server = FakeServer();
      final client = AccountRoleClient(
        apiBaseUrl: 'http://learnlite.test:8000',
        idToken: () async => 'id-token',
        client: MockClient((req) async => throw http.ClientException('Connection refused', req.url)),
      );
      await _pumpRouter(tester, client: client, server: server);
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(server.to('POST', '/admin/sessions'), isEmpty);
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
            vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity),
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

    testWidgets('when the server refuses the admin session the learner view stays signed in', (tester) async {
      final server = FakeServer(adminStatus: 403, adminDetail: 'Administrator access is required.');
      await _pumpRouter(
        tester,
        client: _roleClient(() => _json(_role(['ADMIN'], ['dashboard.view']))),
        server: server,
      );
      expect(find.text('Learner dashboard'), findsOneWidget);
      expect(find.byType(AdminShell), findsNothing);
      expect(find.textContaining('could not be opened'), findsOneWidget);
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
    });
  });

  group('AccountRoleClient', () {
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
      final page = Uri.parse('https://project-ll-kappa.vercel.app/?x=1#top');
      String resolve(String defined, {bool web = true}) =>
          LearnLiteConfig.resolveApiBaseUrl(defined, isWeb: web, pageUri: page);
      expect(resolve('same-origin'), 'https://project-ll-kappa.vercel.app');
      expect(resolve('same-origin', web: false), '');
      expect(resolve('https://classroom.example.org'), 'https://classroom.example.org');
      expect(resolve(''), 'http://127.0.0.1:8000');
      expect(resolve('', web: false), '');
      // The student Tutor and sync stay unconfigured on the web without a define.
      expect(LearnLiteConfig.resolveApiBaseUrl('', isWeb: true, pageUri: page, webDefault: ''), '');
    });
  });

  group('web admin startup', () {
    testWidgets('the saved-session check completes startup and the login screen opens', (tester) async {
      final startup = StartupProgress.admin()..complete(StartupProgress.firebase);
      final server = FakeServer();
      final store = AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity);
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(AdminApp(store: store, startup: startup));
      await tester.pumpAndSettle();
      expect(startup.finished, isTrue);
      expect(startup.percent, 100);
      expect(find.byType(StartupScreen), findsNothing);
      expect(store.authState, AdminAuthState.unauthenticated);
      startup.dispose();
    });
  });

  group('web admin sign-in with a learner account', () {    test('explains that learners use the Android app and grants nothing', () async {
      final server = FakeServer(adminStatus: 403, adminDetail: 'Administrator access is required.');
      final store = AdminStore(
        vault: MemorySessionVault(),
        config: _config,
        httpClient: server.client,
        identity: server.identity,
      );
      await expectLater(
        store.signIn('learner@learnlite.test', 'secret123'),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', AdminStore.learnerAccountMessage)),
      );
      expect(store.signedIn, isFalse);
      expect(store.authState, AdminAuthState.accessDenied);
      await Future<void>.delayed(Duration.zero);
      expect(server.identity.signOuts, 1);
    });
  });
}
