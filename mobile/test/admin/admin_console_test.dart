import 'dart:async';
import 'dart:convert';

import 'package:learnlite/admin/admin_app.dart';
import 'package:learnlite/admin/data/admin_store.dart';
import 'package:learnlite/admin/data/session_vault.dart';
import 'package:learnlite/admin/learnlite/config.dart';
import 'package:learnlite/admin/learnlite/learnlite_api.dart';
import 'package:learnlite/admin/learnlite/models.dart';
import 'package:learnlite/admin/platform/file_chooser.dart';
import 'package:learnlite/admin/screens/admin_shell.dart';
import 'package:learnlite/core/auth/firebase_auth_core.dart';
import 'package:learnlite/features/auth/auth_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _config = LearnLiteConfig(apiBaseUrl: 'http://learnlite.test:8000');

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

const _allPermissions = [
  'dashboard.view', 'modules.view', 'modules.edit', 'modules.publish', 'modules.delete',
  'dictionary.view', 'dictionary.edit', 'dictionary.verify', 'dictionary.hide', 'resources.upload',
  'admins.view', 'admins.manage', 'roles.manage', 'sessions.view_all', 'sessions.revoke',
  'audit.view', 'security.view', 'security.configure', 'learners.view',
];

const _contentManager = [
  'dashboard.view', 'modules.view', 'modules.edit', 'modules.publish',
  'dictionary.view', 'dictionary.edit', 'resources.upload',
];

const _sessionSecret = 'session-secret';
const _sessionEnded = 'Your admin session has ended. Sign in again.';

/// The shared Firebase Authentication as the admin interface sees it.
/// Like the firebase_auth plugin in a browser, it keeps the sign-in between
/// app starts; tests start with uid-123 signed in.
class FakeIdentity implements FirebaseIdentity {
  FakeIdentity(this.server);

  final FakeServer server;

  IdentityUser? user = const IdentityUser(
    uid: 'uid-123',
    email: 'admin@learnlite.test',
    emailVerified: true,
  );
  int signIns = 0;
  int signOuts = 0;

  @override
  Future<IdentityUser?> restoredUser() async => user;

  @override
  Future<IdentityUser> signIn(String email, String password) async {
    signIns++;
    if (password != 'secret123') {
      throw AuthFailure(FirebaseAuthErrors.signInMessage('invalid-credential'));
    }
    return user = IdentityUser(
      uid: server.firebaseUid,
      email: email,
      emailVerified: server.emailVerified,
    );
  }

  @override
  Future<String> idToken({bool forceRefresh = false}) async {
    if (user == null) throw const AuthFailure('You are signed out. Sign in again.');
    if (server.refreshTokenRevoked) {
      throw AuthFailure(FirebaseAuthErrors.signInMessage('user-token-expired'));
    }
    if (server.firebaseOffline) {
      throw AuthFailure(FirebaseAuthErrors.signInMessage('network-request-failed'), isOffline: true);
    }
    return 'id-token';
  }

  @override
  Future<void> sendEmailVerification() async =>
      server.oobRequests.add({'requestType': 'VERIFY_EMAIL'});

  @override
  Future<void> sendPasswordReset(String email) async =>
      server.oobRequests.add({'requestType': 'PASSWORD_RESET', 'email': email});

  @override
  Future<void> signOut() async {
    signOuts++;
    user = null;
  }
}

/// Fake shared Firebase Auth + LearnLite backend (admin_security.py
/// behaviour: POST /admin/sessions, then X-Admin-Session on every admin
/// request).
class FakeServer {
  FakeServer({
    this.adminStatus = 200,
    this.adminDetail,
    this.emailVerified = true,
    this.summaryStatus = 200,
    this.adminOffline = false,
    this.roles = const ['SUPER_ADMIN'],
    this.permissions = _allPermissions,
    this.expiresIn = const Duration(hours: 12),
    this.deniedSignIns = 0,
  });

  /// When true, starting the admin session fails with a network error.
  final bool adminOffline;
  final int adminStatus;
  final String? adminDetail;
  final bool emailVerified;
  final int summaryStatus;
  final List<String> roles;
  final List<String> permissions;
  final Duration expiresIn;
  final int deniedSignIns;

  /// The account Firebase signs in (the backend always answers for uid-123).
  String firebaseUid = 'uid-123';

  /// Set to make Firebase unreachable when a token is needed.
  bool firebaseOffline = false;

  late final identity = FakeIdentity(this);

  /// Set to make the server refuse the session (revoked elsewhere).
  bool sessionRevoked = false;

  /// Set to answer admin requests as for a suspended account.
  bool suspended = false;

  /// Set to make every LearnLite /admin request fail with a network error.
  bool backendOffline = false;

  /// Set to make Firebase refuse to issue tokens (account disabled or its
  /// sign-in revoked).
  bool refreshTokenRevoked = false;

  /// When set, POST /admin/sessions waits for it (to observe the UI meanwhile).
  Completer<void>? holdSessionStart;
  final requests = <http.Request>[];
  final uploads = <http.Request>[];

  /// Learner progress reports on the server (D8).
  List<Map<String, dynamic>> learners = [
    {
      'uid': 'ana-uid', 'email': 'ana@learnlite.test', 'display_name': 'Ana Reyes', 'username': 'ana',
      'reported_at': '2026-11-28T08:00:00+00:00', 'xp': 120, 'streak_days': 3, 'lessons_completed': 4,
      'quiz_attempts': 5, 'quiz_average_percent': 80, 'last_active_at': '2026-11-28T07:00:00+00:00',
      'modules_finished': 1, 'modules_total': 2,
    },
  ];

  /// The one dictionary entry the fake server has (pending review).
  Map<String, dynamic> word9 = {
    'id': 9,
    'subanen_word': 'Kumusta',
    'english_translation': 'Hello',
    'bisaya_translation': null,
    'source': null,
    'is_verified': false,
    'is_active': true,
  };
  final oobRequests = <Map>[];

  Iterable<http.Request> to(String method, String path) =>
      requests.where((r) => r.method == method && r.url.path == path);
  final modules = [
    {
      'id': 1,
      'title': 'Basic Greetings',
      'description': 'Say hello in Subanen',
      'is_published': true,
      'lessons': [
        {
          'index': 0,
          'title': 'Hello',
          'content': 'Greeting words',
          'completed': false,
          'phrase': null,
          'quiz': [
            {'question': 'Q?', 'choices': ['a', 'b'], 'correct_answer_index': 1, 'explanation': null},
          ],
        },
      ],
    },
    {
      'id': 2,
      'title': 'Numbers',
      'description': 'Counting',
      'is_published': false,
      'lessons': [
        {'index': 0, 'title': 'One to ten', 'content': 'Numbers', 'completed': false, 'quiz': []},
      ],
    },
  ];

  late final client = MockClient((req) async {
    requests.add(req);
    final path = req.url.path;
    if (backendOffline && req.url.path.startsWith('/admin')) {
      throw http.ClientException('Connection refused', req.url);
    }
    if (adminOffline && path == '/admin/sessions') {
      throw http.ClientException('Connection refused', req.url);
    }
    if (path != '/health' && req.headers['authorization'] != 'Bearer id-token') {
      return _json({'detail': 'A Firebase ID token is required.'}, 401);
    }
    final admin = {
      'uid': 'uid-123',
      'email': 'admin@learnlite.test',
      'roles': roles,
      'permissions': permissions,
      'bootstrap': roles.contains('SUPER_ADMIN'),
    };
    if (req.method == 'POST' && path == '/admin/sessions') {
      await holdSessionStart?.future;
      return adminStatus == 200
          ? _json({
              'session': _sessionSecret,
              'session_id': 'sess-1',
              'expires_at': DateTime.now().toUtc().add(expiresIn).toIso8601String(),
              'idle_timeout_minutes': 60,
              'admin': admin,
            }, 201)
          : _json({'detail': adminDetail ?? 'Not Found'}, adminStatus);
    }
    if (path.startsWith('/admin')) {
      if (suspended) return _json({'detail': 'This administrator account is suspended.'}, 403);
      if (sessionRevoked || req.headers[LearnLiteApi.sessionHeader] != _sessionSecret) {
        return _json({'detail': _sessionEnded}, 401);
      }
    }
    switch ((req.method, path)) {
      case ('GET', '/health'):
        return _json({'status': 'ok', 'database': 'ok', 'firebase_enabled': true, 'ollama_model': 'qwen2.5:3b'});
      case ('GET', '/admin/session'):
        return _json({...admin, 'is_admin': true, 'session_id': 'sess-1'});
      case ('DELETE', '/admin/sessions/current'):
        return http.Response('', 204);
      case ('POST', '/admin/sessions/sess-1/revoke'):
        return _json({'revoked': true});
      case ('GET', '/admin/sessions'):
        return _json([
          {
            'id': 'sess-1', 'uid': 'uid-123', 'email': 'admin@learnlite.test',
            'created_at': '2026-11-28T08:00:00+00:00', 'last_seen_at': '2026-11-28T08:05:00+00:00',
            'expires_at': '2026-11-28T20:00:00+00:00', 'revoked_at': null, 'revoke_reason': null,
            'ip': '127.0.0.1', 'user_agent': 'Dart/3.13 (dart:io)', 'active': true, 'current': true,
          },
          {
            'id': 'sess-0', 'uid': 'uid-123', 'email': 'admin@learnlite.test',
            'created_at': '2026-11-27T08:00:00+00:00', 'last_seen_at': '2026-11-27T09:00:00+00:00',
            'expires_at': '2026-11-27T20:00:00+00:00', 'revoked_at': '2026-11-27T09:00:00+00:00',
            'revoke_reason': 'logout', 'ip': '127.0.0.1',
            'user_agent': 'Mozilla/5.0 (Windows NT 10.0) Chrome/130.0 Safari/537.36',
            'active': false, 'current': false,
          },
        ]);
      case ('GET', '/admin/admins'):
        return _json([
          {
            'uid': 'uid-123', 'email': 'admin@learnlite.test', 'status': 'active', 'source': 'bootstrap',
            'roles': ['SUPER_ADMIN'], 'version': 1, 'last_login_at': '2026-11-28T08:00:00+00:00',
            'active_sessions': 1, 'is_you': true,
          },
          {
            'uid': 'uid-777', 'email': 'editor@learnlite.test', 'status': 'active', 'source': 'managed',
            'roles': ['CONTENT_MANAGER'], 'version': 3, 'last_login_at': null,
            'active_sessions': 0, 'is_you': false,
          },
        ]);
      case ('PATCH', '/admin/admins/uid-777'):
        return _json({'uid': 'uid-777', 'status': 'suspended', 'roles': ['CONTENT_MANAGER'], 'version': 4});
      case ('GET', '/admin/audit'):
        return _json({
          'items': [
            {
              'seq': 2, 'created_at': '2026-11-28T08:00:00+00:00', 'actor_uid': 'uid-123',
              'actor_roles': ['SUPER_ADMIN'], 'action': 'session.start', 'target_type': 'session',
              'target_id': 'sess-1', 'outcome': 'success', 'detail': {}, 'signed': false,
            },
            {
              'seq': 1, 'created_at': '2026-11-28T07:00:00+00:00', 'actor_uid': 'uid-999',
              'actor_roles': [], 'action': 'session.denied', 'target_type': 'admin',
              'target_id': 'uid-999', 'outcome': 'denied', 'detail': {'reason': 'not_admin'}, 'signed': false,
            },
          ],
          'next_before_seq': null,
        });
      case ('GET', '/admin/audit/verify'):
        return _json({'ok': true, 'checked': 2, 'first_bad_seq': null, 'problem': null,
            'signed_records': 0, 'key_configured': false});
      case ('GET', '/admin/security/overview'):
        return _json({
          'admins': {'bootstrap_super_admins': 1, 'active_managed': 1, 'suspended': 0, 'active_super_admins': 1},
          'sessions': {'active': 1},
          'last_24h': {
            'sign_ins': 3, 'sign_ins_denied': deniedSignIns, 'access_denied': deniedSignIns, 'failures': 0,
          },
          'audit': {'ok': true, 'checked': 2, 'first_bad_seq': null, 'problem': null,
              'signed_records': 0, 'key_configured': false},
          'config': {'session_idle_minutes': 60, 'session_max_hours': 12},
        });
      case ('GET', '/admin/summary'):
        if (summaryStatus != 200) {
          return _json({'detail': 'The Firebase ID token is invalid.'}, summaryStatus);
        }
        return _json({
          'total_modules': 2,
          'published_modules': 1,
          'total_lessons': 2,
          'verified_dictionary_entries': 7,
          'uploaded_resources': 0,
          'quiz_attempts': 3,
          'recent_uploads': [],
          'activity': [
            {'type': 'lesson_completed', 'count': 5},
            {'type': 'quiz_submitted', 'count': 3},
          ],
        });
      case ('GET', '/admin/modules'):
        return _json(modules);
      case ('PATCH', '/admin/modules/2/publication'):
        return _json({'is_published': (jsonDecode(req.body) as Map)['is_published']});
      case ('POST', '/admin/resources'):
        uploads.add(req);
        final name = RegExp(r'filename="([^"]+)"').firstMatch(req.body)?.group(1) ?? 'file';
        return _json({
          'id': 'res-${uploads.length}',
          'name': name,
          'media_type': name.endsWith('.png') ? 'image/png' : 'audio/mpeg',
          'size_bytes': 3,
          'url': '/resources/res-${uploads.length}',
          'created_at': '2026-11-28T08:00:00+00:00',
        }, 201);
      case ('PUT', '/admin/modules/1'):
        return _json({...modules.first, ...(jsonDecode(req.body) as Map<String, dynamic>)});
      case ('PATCH', '/admin/dictionary/9'):
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        word9 = {...word9, ...body};
        // Server rule: any text change (the source too) means pending review.
        final textChanged = body.keys.any((k) => k != 'is_verified' && k != 'is_active');
        if (textChanged) word9['is_verified'] = false;
        return _json(word9);
      case ('GET', '/admin/learners'):
        return _json(learners);
      case ('GET', '/admin/learners/ana-uid'):
        return _json({
          ...learners.first,
          'vocabulary_quizzes': 2,
          'modules': [
            {'title': 'Basic Greetings', 'lessons_total': 4, 'lessons_completed': 4, 'best_quiz_percent': 100},
            {'title': 'Numbers', 'lessons_total': 5, 'lessons_completed': 0, 'best_quiz_percent': null},
          ],
          'missed_words': [
            {'word': 'water', 'answer': 'sawa', 'misses': 3},
          ],
        });
      case ('GET', '/admin/reports/class'):
        return _json({
          'learners': learners.length,
          'active_last_7_days': learners.length,
          'lessons_completed': learners.isEmpty ? 0 : 4,
          'quiz_average_percent': learners.isEmpty ? null : 80,
          'modules': [
            if (learners.isNotEmpty) ...[
              {'title': 'Basic Greetings', 'learners': 1, 'started': 1, 'finished': 1, 'average_completion_percent': 100},
              {'title': 'Numbers', 'learners': 1, 'started': 0, 'finished': 0, 'average_completion_percent': 0},
            ],
          ],
          'missed_words': [
            if (learners.isNotEmpty) {'word': 'water', 'answer': 'sawa', 'misses': 3},
          ],
        });
      case ('POST', '/admin/dictionary'):
        return _json({'id': 10, ...(jsonDecode(req.body) as Map<String, dynamic>)}, 201);
      case ('GET', '/admin/dictionary'):
        return _json([word9]);
    }
    return _json({'detail': 'Not Found'}, 404);
  });
}

Future<void> _signIn(WidgetTester tester, {String password = 'secret123'}) async {
  await tester.enterText(find.byType(TextFormField).at(0), 'admin@learnlite.test');
  await tester.enterText(find.byType(TextFormField).at(1), password);
  await tester.tap(find.text('Sign in'));
  await tester.pumpAndSettle();
}

/// Starts the app and waits for the start-up session check to finish.
Future<void> _launch(WidgetTester tester, AdminStore store) async {
  await tester.pumpWidget(AdminApp(store: store));
  await tester.pumpAndSettle();
}

/// A stored session as the app saves it after signing in.
MemorySessionVault _storedVault({
  String secret = _sessionSecret,
  Duration expiresIn = const Duration(hours: 11),
  Duration idleFor = const Duration(minutes: 5),
}) {
  final now = DateTime.now();
  return MemorySessionVault(StoredAdminSession(
    uid: 'uid-123',
    email: 'admin@learnlite.test',
    sessionSecret: secret,
    sessionId: 'sess-1',
    startedAt: now.subtract(const Duration(hours: 1)),
    expiresAt: now.add(expiresIn),
    idleTimeout: const Duration(minutes: 60),
    lastActivity: now.subtract(idleFor),
  ).encode());
}

/// Texts that only the admin interface shows.
final _dashboard = find.text('Verified words');

void _bigScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('signs in with Firebase and shows LearnLite data', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    expect(find.text('LearnLite Admin'), findsOneWidget);

    await _signIn(tester);

    expect(find.text('Verified words'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('1 of 2 published'), findsOneWidget);
    expect(find.text('Server online'), findsOneWidget);

    await tester.tap(find.text('Modules').first);
    await tester.pumpAndSettle();
    expect(find.text('Basic Greetings'), findsOneWidget);
    expect(find.text('Draft'), findsOneWidget);

    // Publish the draft module.
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    final patch = server.requests.where((r) => r.method == 'PATCH').single;
    expect(jsonDecode(patch.body), {'is_published': true});
    expect(find.text('Draft'), findsNothing);

    await tester.tap(find.text('Dictionary').first);
    await tester.pumpAndSettle();
    expect(find.text('Kumusta'), findsOneWidget);
    expect(find.text('Pending review'), findsWidgets);
  });

  testWidgets('every page fits on a phone screen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.text('Verified words'), findsOneWidget);
    for (final page in ['Modules', 'Dictionary', 'Learners', 'Security', 'Settings']) {
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(page).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: page);
    }
    expect(find.text('uid-123'), findsOneWidget);
  });

  testWidgets('dictionary and module editors open without errors', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);

    await tester.tap(find.text('Dictionary').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();
    // The 2-line "Example sentence" field once crashed (minLines > maxLines).
    expect(tester.takeException(), isNull);
    expect(find.text('Example sentence'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Modules').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Lesson 1'), findsOneWidget);
  });

  testWidgets('notifies that the signed-in account is an administrator', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.text('Signed in as administrator: admin@learnlite.test'), findsOneWidget);

    // The real role assigned by the server stays visible in the account menu.
    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Super Admin'), findsWidgets);
    expect(find.text('Super Admin set on the server (FIREBASE_ADMIN_UIDS)'), findsOneWidget);
    expect(find.textContaining('Session ends in'), findsOneWidget);
  });

  testWidgets('starts a server session and sends it with every admin request', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(server.to('POST', '/admin/sessions'), hasLength(1));
    final adminCalls = server.requests.where(
      (r) => r.url.path.startsWith('/admin') && r.url.path != '/admin/sessions',
    );
    expect(adminCalls, isNotEmpty);
    for (final r in adminCalls) {
      expect(r.headers[LearnLiteApi.sessionHeader], _sessionSecret, reason: r.url.path);
    }
  });

  testWidgets('signing out also ends the session on the server', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();
    final end = server.to('DELETE', '/admin/sessions/current').single;
    expect(end.headers[LearnLiteApi.sessionHeader], _sessionSecret);
    expect(find.text('LearnLite Admin'), findsOneWidget);
  });

  testWidgets('a session revoked elsewhere signs out with an explanation', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    server.sessionRevoked = true;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('LearnLite Admin'), findsOneWidget);
    expect(find.textContaining('may have been revoked by an administrator'), findsOneWidget);
  });

  testWidgets('a suspended account is signed out with the reason', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    server.suspended = true;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This administrator account is suspended'), findsOneWidget);
  });

  testWidgets('warns before the session time limit', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(expiresIn: const Duration(minutes: 5));
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.textContaining('reaches its time limit in'), findsOneWidget);
    expect(find.text('Sign in again'), findsOneWidget);
  });

  testWidgets('signs out when the session time limit passes', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(expiresIn: const Duration(milliseconds: 300));
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    // Real time must pass (DateTime.now), then the shell's clock ticks.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.textContaining('reached the time limit'), findsOneWidget);
  });

  testWidgets('settings shows the session and what the role allows', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(roles: const ['CONTENT_MANAGER'], permissions: _contentManager);
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    expect(find.text('Your session and access'), findsOneWidget);
    expect(find.text('sess-1'), findsOneWidget);
    expect(find.textContaining('60 min without activity'), findsOneWidget);
    expect(find.bySemanticsLabel('Publish modules: allowed'), findsOneWidget);
    expect(find.bySemanticsLabel('Delete modules: not allowed'), findsOneWidget);
  });

  testWidgets('a content manager sees only what the role allows', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(roles: const ['CONTENT_MANAGER'], permissions: _contentManager);
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.text('You are signed in as Content Manager'), findsOneWidget);
    // No security overview for this role: neither loaded nor shown.
    expect(server.to('GET', '/admin/security/overview'), isEmpty);

    await tester.tap(find.text('Modules').first);
    await tester.pumpAndSettle();
    expect(find.text('New module'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsNothing);

    await tester.tap(find.text('Dictionary').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mark verified'), findsNothing);
    expect(find.byTooltip('Hide'), findsNothing);

    await tester.tap(find.text('Security').first);
    await tester.pumpAndSettle();
    expect(find.text('Administrators'), findsNothing);
    expect(find.text('Audit log'), findsNothing);
    expect(find.text('LearnLite Admin app'), findsOneWidget); // own session listed
  });

  testWidgets('an analyst has read-only access', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(
      roles: const ['ANALYST'],
      permissions: const ['dashboard.view', 'modules.view', 'dictionary.view', 'audit.view'],
    );
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.textContaining('Your access is read-only'), findsOneWidget);
    await tester.tap(find.text('Modules').first);
    await tester.pumpAndSettle();
    expect(find.text('New module'), findsNothing);
    expect(find.byTooltip('Edit'), findsNothing);
    expect(find.byTooltip('Your role cannot publish modules'), findsWidgets);
  });

  testWidgets('security alerts are announced after sign-in', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(deniedSignIns: 2);
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.text('2 refused admin sign-ins in the last 24 hours'), findsOneWidget); // dashboard card
    // The alert notice follows the welcome notice.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.textContaining('Security: 2 refused admin sign-ins'), findsOneWidget);
  });

  testWidgets('security center lists sessions, administrators and the audit log', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.tap(find.text('Security').first);
    await tester.pumpAndSettle();
    expect(find.text('No security alerts. The audit log checks out.'), findsOneWidget);

    await tester.tap(find.text('Sessions'));
    await tester.pumpAndSettle();
    expect(find.text('This session'), findsOneWidget);
    expect(find.text('Chrome on Windows'), findsOneWidget);
    expect(find.text('Signed out'), findsOneWidget);

    await tester.tap(find.text('Administrators'));
    await tester.pumpAndSettle();
    expect(find.text('editor@learnlite.test'), findsOneWidget);
    expect(find.text('Content Manager'), findsOneWidget);
    // Suspend the managed administrator, sending the version it was read at.
    await tester.tap(find.byTooltip('Suspend'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Suspend').last);
    await tester.pumpAndSettle();
    final patch = server.to('PATCH', '/admin/admins/uid-777').single;
    expect(jsonDecode(patch.body), {'expected_version': 3, 'status': 'suspended'});

    await tester.tap(find.text('Audit log'));
    await tester.pumpAndSettle();
    expect(find.text('Sign-in refused'), findsOneWidget);
    expect(find.textContaining('reason: not_admin'), findsOneWidget);
    await tester.tap(find.text('Check integrity'));
    await tester.pumpAndSettle();
    expect(find.textContaining('All 2 records check out'), findsOneWidget);
  });

  testWidgets('ending the current session from the security center signs out', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.tap(find.text('Security').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sessions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('End this session'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End session'));
    await tester.pumpAndSettle();
    expect(server.to('POST', '/admin/sessions/sess-1/revoke'), hasLength(1));
    expect(find.text('You ended this session from the Security Center.'), findsOneWidget);
  });

  testWidgets('a refused account gets no administrator notice', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(adminStatus: 403, adminDetail: 'Administrator access is required.');
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.textContaining('Signed in as administrator'), findsNothing);
  });

  // ---- Every authorized role enters the admin interface ----

  final adminPermissions = [
    for (final p in _allPermissions)
      if (p != 'roles.manage' && p != 'security.configure') p,
  ];
  for (final (role, label, perms) in [
    ('SUPER_ADMIN', 'Super Admin', _allPermissions),
    ('ADMIN', 'Admin', adminPermissions),
    ('CONTENT_MANAGER', 'Content Manager', _contentManager),
    ('MODERATOR', 'Moderator', [
      'dashboard.view', 'modules.view', 'dictionary.view', 'dictionary.verify', 'dictionary.hide',
    ]),
    ('ANALYST', 'Analyst', ['dashboard.view', 'modules.view', 'dictionary.view', 'audit.view']),
  ]) {
    testWidgets('$role signs in to the admin dashboard', (tester) async {
      _bigScreen(tester);
      final server = FakeServer(roles: [role], permissions: perms);
      await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
      await _signIn(tester);
      expect(find.byType(AdminShell), findsOneWidget);
      expect(_dashboard, findsOneWidget);
      expect(find.text('You are signed in as $label'), findsOneWidget);
      expect(find.text('Signed in as administrator: admin@learnlite.test'), findsOneWidget);
    });
  }

  testWidgets('an administrator without content permissions still enters the admin interface',
      (tester) async {
    _bigScreen(tester);
    final server = FakeServer(roles: const ['MODERATOR'], permissions: const []);
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.byType(AdminShell), findsOneWidget);
    // Lands on the first page the role allows; no extra permission granted.
    expect(find.text('Sessions, administrators and the audit log'), findsOneWidget);
    expect(find.text('Dashboard'), findsNothing);
    expect(server.to('GET', '/admin/summary'), isEmpty);
  });

  testWidgets('the administrator never reaches student navigation', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    for (final admin in ['Dashboard', 'Modules', 'Dictionary', 'Security', 'Settings']) {
      expect(find.text(admin), findsWidgets, reason: admin);
    }
    for (final student in ['Classroom', 'Tutor', 'Downloads', 'Leaderboard', 'My progress']) {
      expect(find.text(student), findsNothing, reason: student);
    }
    // Only admin endpoints were called (Firebase is the shared plugin).
    expect(
      server.requests.every((r) => r.url.path == '/health' || r.url.path.startsWith('/admin')),
      isTrue,
    );
  });

  testWidgets('the dashboard does not appear before the backend authorizes', (tester) async {
    _bigScreen(tester);
    final server = FakeServer()..holdSessionStart = Completer<void>();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await tester.enterText(find.byType(TextFormField).at(0), 'admin@learnlite.test');
    await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
    await tester.tap(find.text('Sign in'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AdminShell), findsNothing);
      expect(_dashboard, findsNothing);
      expect(find.textContaining('Signed in as administrator'), findsNothing);
    }
    expect(find.text('Checking administrator access…'), findsOneWidget);
    server.holdSessionStart!.complete();
    await tester.pumpAndSettle();
    expect(_dashboard, findsOneWidget);
  });

  // ---- Restoring the session after a restart ----

  testWidgets('a valid stored session reopens the dashboard without signing in', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(roles: const ['ADMIN'], permissions: adminPermissions);
    final vault = _storedVault();
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsOneWidget);
    expect(find.text('You are signed in as Admin'), findsOneWidget); // role from the server
    expect(find.text('Session resumed. Signed in as administrator: admin@learnlite.test'), findsOneWidget);
    // Resumed, not re-created: checked with GET /admin/session using the stored secret.
    expect(server.to('POST', '/admin/sessions'), isEmpty);
    expect(server.to('GET', '/admin/session').first.headers[LearnLiteApi.sessionHeader], _sessionSecret);
    expect(server.identity.signIns, 0);
  });

  testWidgets('signing in, then restarting the app, restores the dashboard', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final vault = MemorySessionVault();
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(_dashboard, findsOneWidget);
    expect(vault.raw, isNotNull);
    expect(vault.raw, isNot(contains('id-token'))); // the ID token itself is never stored
    expect(vault.raw, isNot(contains('SUPER_ADMIN'))); // nor roles: they come from the server

    // Restart: a new app process with the same device storage.
    await tester.pumpWidget(const SizedBox());
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsOneWidget);
    expect(server.to('POST', '/admin/sessions'), hasLength(1));
  });

  testWidgets('"keep me signed in" off: nothing is kept for the next start', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final vault = MemorySessionVault();
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    await tester.tap(find.byType(Checkbox));
    await _signIn(tester);
    expect(_dashboard, findsOneWidget);
    expect(vault.raw, isNull);
  });

  testWidgets('an invalid stored session is refused and forgotten', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final vault = _storedVault(secret: 'forged-secret');
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.byType(AdminShell), findsNothing);
    expect(find.textContaining('no longer valid'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(vault.raw, isNull);
  });

  testWidgets('a revoked stored session returns to login', (tester) async {
    _bigScreen(tester);
    final server = FakeServer()..sessionRevoked = true;
    final vault = _storedVault();
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.textContaining('may have expired or been revoked'), findsOneWidget);
    expect(vault.raw, isNull);
  });

  testWidgets('a stored session past its time limit is not resumed', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final vault = _storedVault(expiresIn: const Duration(minutes: -1));
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.textContaining('reached the time limit'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.startsWith('/admin')), isEmpty);
    expect(vault.raw, isNull);
  });

  testWidgets('a stored session idle past the server limit is not resumed', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final vault = _storedVault(idleFor: const Duration(minutes: 61));
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.textContaining('60 minutes without activity'), findsOneWidget);
  });

  testWidgets('a revoked Firebase sign-in is not resumed', (tester) async {
    _bigScreen(tester);
    final server = FakeServer()..refreshTokenRevoked = true;
    final vault = _storedVault();
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.text('Your session expired. Sign in again.'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.startsWith('/admin')), isEmpty);
    expect(vault.raw, isNull);
  });

  testWidgets('a suspended account is not resumed', (tester) async {
    _bigScreen(tester);
    final server = FakeServer()..suspended = true;
    await _launch(tester, AdminStore(vault: _storedVault(), config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.textContaining('This administrator account is suspended'), findsOneWidget);
  });

  testWidgets('server unavailable on start: no access, and the session can be retried', (tester) async {
    _bigScreen(tester);
    final server = FakeServer()..backendOffline = true;
    final vault = _storedVault();
    final store = AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity);
    await _launch(tester, store);
    expect(store.authState, AdminAuthState.error);
    expect(_dashboard, findsNothing);
    expect(find.textContaining('Cannot reach the LearnLite server'), findsOneWidget);
    expect(vault.raw, isNotNull); // kept for the retry

    server.backendOffline = false;
    await tester.tap(find.text('Try to resume the saved session'));
    await tester.pumpAndSettle();
    expect(_dashboard, findsOneWidget);
  });

  testWidgets('logout forgets the session: the next start shows the login screen', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final vault = _storedVault();
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsOneWidget);
    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsOneWidget);
    expect(vault.raw, isNull);
    expect(server.to('DELETE', '/admin/sessions/current'), hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('wrong password shows a clear error', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester, password: 'nope');
    expect(find.text('Email or password is incorrect.'), findsOneWidget);
  });

  testWidgets('non-admin account is refused', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(adminStatus: 403, adminDetail: 'Administrator access is required.');
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.textContaining('not a LearnLite administrator'), findsOneWidget);
    expect(find.text('Verified words'), findsNothing);
  });

  testWidgets('fails closed when the admin check cannot reach the server', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(adminOffline: true);
    final store = AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity);
    await _launch(tester, store);
    await _signIn(tester);
    // Firebase accepted the password, but authorization was not confirmed.
    expect(store.signedIn, isFalse);
    expect(find.text('Verified words'), findsNothing);
    expect(find.text('LearnLite Admin'), findsOneWidget);
  });

  test('uses the LearnLite Firebase project by default', () {
    expect(LearnLiteConfig.fromEnvironment().firebaseProjectId, 'learnlite-f1dd5');
    expect(
      const LearnLiteConfig(
        apiBaseUrl: 'http://127.0.0.1:8000',
        firebaseProjectId: 'other-project',
      ).configurationError,
      isNotNull,
    );
  });

  testWidgets('explains when the server runs without admin routes', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(adminStatus: 404);
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.textContaining('LEARNLITE_LEGACY_ROUTES=true'), findsOneWidget);
  });

  testWidgets('Firebase that failed to start disables sign-in', (tester) async {
    _bigScreen(tester);
    await _launch(
      tester,
      AdminStore(
        vault: MemorySessionVault(),
        config: _config,
        identityError: 'Firebase initialization failed (no-app).',
      ),
    );
    expect(find.textContaining('Firebase initialization failed'), findsOneWidget);
  });

  testWidgets('unverified email is refused and can resend verification', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(emailVerified: false);
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.textContaining('Verify your email'), findsOneWidget);
    expect(find.text('Verified words'), findsNothing);
    // The backend is never asked: the session was not kept.
    expect(server.requests.where((r) => r.url.path.startsWith('/admin')), isEmpty);

    await tester.tap(find.text('Resend verification email'));
    await tester.pumpAndSettle();
    expect(server.oobRequests.single['requestType'], 'VERIFY_EMAIL');
    expect(find.textContaining('Verification email sent'), findsOneWidget);
  });

  testWidgets('forgot password sends a Firebase reset email', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter your account email'), findsOneWidget);
    expect(server.oobRequests, isEmpty);

    await tester.enterText(find.byType(TextFormField).at(0), 'admin@learnlite.test');
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(server.oobRequests.single, {'requestType': 'PASSWORD_RESET', 'email': 'admin@learnlite.test'});
    expect(find.textContaining('password reset link'), findsOneWidget);
  });

  testWidgets('password can be shown and hidden', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    EditableText password() => tester.widget<EditableText>(
          find.descendant(of: find.byType(TextFormField).at(1), matching: find.byType(EditableText)),
        );
    expect(password().obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(password().obscureText, isFalse);
  });

  testWidgets('a rejected token ends the session with a reason', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(summaryStatus: 401);
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.text('Verified words'), findsNothing);
    expect(find.textContaining('Your session was ended on the server'), findsOneWidget);
  });

  testWidgets('sign out from the sidebar returns to login', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final store = AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity);
    await _launch(tester, store);
    await _signIn(tester);
    expect(store.signedIn, isTrue);
    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();
    expect(store.signedIn, isFalse);
    expect(find.text('LearnLite Admin'), findsOneWidget);
  });

  testWidgets('modules can be sorted by title', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.tap(find.text('Modules').first);
    await tester.pumpAndSettle();
    expect(find.text('All 2'), findsOneWidget);
    expect(find.text('Drafts 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Sort modules'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title A–Z').last);
    await tester.pumpAndSettle();
    expect(find.text('Title A–Z'), findsOneWidget); // menu closed, choice shown
    final basic = tester.getTopLeft(find.text('Basic Greetings')).dy;
    final numbers = tester.getTopLeft(find.text('Numbers')).dy;
    expect(basic, lessThan(numbers));

    // Drafts filter leaves only the unpublished module.
    await tester.tap(find.text('Drafts 1'));
    await tester.pumpAndSettle();
    expect(find.text('Basic Greetings'), findsNothing);
    expect(find.text('Numbers'), findsOneWidget);
  });

  test('saving a lesson keeps its quiz and drops read-only fields', () {
    final lesson = LessonDraft.fromJson({
      'index': 0,
      'completed': true,
      'title': 'Hello',
      'content': 'Body',
      'phrase': null,
      'quiz': [
        {'question': 'Q?', 'choices': ['a', 'b'], 'correct_answer_index': 0},
      ],
    })
      ..title = '  New title ';
    expect(lesson.toInput(), {
      'quiz': [
        {'question': 'Q?', 'choices': ['a', 'b'], 'correct_answer_index': 0},
      ],
      'title': 'New title',
      'content': 'Body',
    });
  });

  // ---- Shared Firebase sign-in (regressions for the merged app) ----

  testWidgets('signing out also ends the Firebase sign-in in this browser', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();
    expect(server.identity.user, isNull);
    // The server session was ended with a token read before Firebase signed out.
    expect(server.to('DELETE', '/admin/sessions/current').single.headers['authorization'], 'Bearer id-token');
  });

  testWidgets('an account the server refuses is signed out of Firebase', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(adminStatus: 403, adminDetail: 'Administrator access is required.');
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    expect(find.textContaining('not a LearnLite administrator'), findsOneWidget);
    expect(server.identity.user, isNull);
  });

  testWidgets('an unverified account stays signed in to Firebase only to resend the email', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(emailVerified: false);
    final store = AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity);
    await _launch(tester, store);
    await _signIn(tester);
    expect(store.signedIn, isFalse);
    expect(server.identity.user, isNotNull);
    expect(server.identity.signOuts, 0);
  });

  testWidgets('a stored session of another Firebase account is not resumed', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    server.identity.user = const IdentityUser(uid: 'someone-else', email: 'x@learnlite.test', emailVerified: true);
    final vault = _storedVault();
    await _launch(tester, AdminStore(vault: vault, config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.textContaining('saved sign-in is not valid'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.startsWith('/admin')), isEmpty);
    expect(vault.raw, isNull);
  });

  testWidgets('a stored session with no Firebase sign-in left is not resumed', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    server.identity.user = null;
    await _launch(tester, AdminStore(vault: _storedVault(), config: _config, httpClient: server.client, identity: server.identity));
    expect(_dashboard, findsNothing);
    expect(find.text('Sign in'), findsOneWidget);
  });

  test('a record from the separate admin app (with a refresh token) is ignored', () {
    final now = DateTime.now().toUtc();
    final v1 = jsonEncode({
      'v': 1, 'uid': 'uid-123', 'email': 'admin@learnlite.test', 'refresh_token': 'r',
      'session_secret': 's', 'session_id': 'sess-1', 'started_at': now.toIso8601String(),
      'expires_at': now.add(const Duration(hours: 1)).toIso8601String(), 'idle_minutes': 60,
      'last_activity': now.toIso8601String(),
    });
    expect(StoredAdminSession.decode(v1), isNull);
    final v2 = _storedVault().raw!;
    expect(v2, isNot(contains('refresh')));
    expect(StoredAdminSession.decode(v2)?.uid, 'uid-123');
  });

  testWidgets('Firebase unreachable while signed in keeps the session', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    final store = AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity);
    await _launch(tester, store);
    await _signIn(tester);
    server.firebaseOffline = true;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(store.signedIn, isTrue);
    expect(find.byType(AdminShell), findsOneWidget);

    server.firebaseOffline = false;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(_dashboard, findsOneWidget);
  });

  // ---- Media for lessons and dictionary entries (Phase 11) ----

  group('media uploads', () {
    tearDown(() => chooseFile = (_) async => null);

    Future<void> openLessonEditor(WidgetTester tester, FakeServer server) async {
      await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
      await _signIn(tester);
      await tester.tap(find.text('Modules').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit').first);
      await tester.pumpAndSettle();
    }

    Future<void> tapTooltip(WidgetTester tester, String tooltip) async {
      await tester.ensureVisible(find.byTooltip(tooltip).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(tooltip).first);
      await tester.pumpAndSettle();
    }

    testWidgets('a lesson recording is uploaded, linked to its lesson and saved', (tester) async {
      _bigScreen(tester);
      final server = FakeServer();
      chooseFile = (ext) async {
        expect(ext, contains('mp3'));
        return ChosenFile(name: 'kumusta.mp3', bytes: Uint8List.fromList([1, 2, 3]));
      };
      await openLessonEditor(tester, server);
      await tapTooltip(tester, 'Upload audio');

      final upload = server.uploads.single;
      expect(upload.url.queryParameters, {'module_id': '1', 'lesson_index': '0'});
      expect(upload.headers[LearnLiteApi.sessionHeader], _sessionSecret);
      expect(upload.body, contains('filename="kumusta.mp3"'));
      expect(find.text('kumusta.mp3'), findsOneWidget);

      await tester.ensureVisible(find.text('Save module'));
      await tester.tap(find.text('Save module'));
      await tester.pumpAndSettle();
      final put = server.to('PUT', '/admin/modules/1').single;
      final lesson = ((jsonDecode(put.body) as Map)['lessons'] as List).first as Map;
      expect(lesson['audio_url'], '/resources/res-1');
      expect(lesson['quiz'], isNotEmpty, reason: 'the quiz is kept');
    });

    testWidgets('removing a lesson picture drops it on save', (tester) async {
      _bigScreen(tester);
      final server = FakeServer();
      (server.modules.first['lessons'] as List).first['image_url'] = '/resources/old-pic';
      await openLessonEditor(tester, server);
      await tapTooltip(tester, 'Remove picture');
      expect(find.text('No picture'), findsWidgets);
      await tester.ensureVisible(find.text('Save module'));
      await tester.tap(find.text('Save module'));
      await tester.pumpAndSettle();
      final lesson = ((jsonDecode(server.to('PUT', '/admin/modules/1').single.body) as Map)['lessons'] as List).first as Map;
      expect(lesson.containsKey('image_url'), isFalse);
    });

    testWidgets('a file of the wrong type is refused before uploading', (tester) async {
      _bigScreen(tester);
      final server = FakeServer();
      chooseFile = (_) async => ChosenFile(name: 'notes.pdf', bytes: Uint8List.fromList([1]));
      await openLessonEditor(tester, server);
      await tapTooltip(tester, 'Upload picture');
      expect(server.uploads, isEmpty);
      expect(find.textContaining('Choose a png, jpg, jpeg, webp file'), findsOneWidget);
    });

    testWidgets('a new dictionary entry is saved with its recording', (tester) async {
      _bigScreen(tester);
      final server = FakeServer();
      chooseFile = (_) async => ChosenFile(name: 'salamat.m4a', bytes: Uint8List.fromList([9, 9]));
      await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
      await _signIn(tester);
      await tester.tap(find.text('Dictionary').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add entry'));
      await tester.pumpAndSettle();
      Finder field(String label) =>
          find.ancestor(of: find.text(label), matching: find.byType(TextFormField)).first;
      await tester.enterText(field('Subanen word *'), 'Salamat');
      await tester.enterText(field('English translation *'), 'Thank you');
      await tapTooltip(tester, 'Upload audio');
      expect(server.uploads.single.url.queryParameters, isEmpty, reason: 'a new entry has no id yet');
      await tester.ensureVisible(find.text('Save entry'));
      await tester.tap(find.text('Save entry'));
      await tester.pumpAndSettle();
      final post = server.to('POST', '/admin/dictionary').single;
      expect((jsonDecode(post.body) as Map)['audio_url'], '/resources/res-1');
    });

    testWidgets('a role without upload permission sees no upload buttons', (tester) async {
      _bigScreen(tester);
      final server = FakeServer(
        roles: const ['MODERATOR'],
        permissions: const ['dashboard.view', 'modules.view', 'modules.edit', 'dictionary.view'],
      );
      await openLessonEditor(tester, server);
      expect(find.byTooltip('Upload audio'), findsNothing);
      expect(find.text('No audio'), findsWidgets);
    });
  });

  // ---- Dictionary review queue (Phase 11) ----

  group('review queue', () {
    Future<FakeServer> openDictionary(WidgetTester tester, {List<String>? permissions}) async {
      _bigScreen(tester);
      final server = permissions == null
          ? FakeServer()
          : FakeServer(roles: const ['MODERATOR'], permissions: permissions);
      await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
      await _signIn(tester);
      await tester.tap(find.text('Dictionary').first);
      await tester.pumpAndSettle();
      return server;
    }

    Finder sourceField() => find
        .ancestor(of: find.text('Source (speaker or document that confirms it)'), matching: find.byType(TextFormField))
        .first;

    testWidgets('records the source, then verifies the word', (tester) async {
      final server = await openDictionary(tester);
      await tester.tap(find.text('Review 1 pending'));
      await tester.pumpAndSettle();
      expect(find.text('Word 1 of 1'), findsOneWidget);
      await tester.enterText(sourceField(), 'Elder Maria, Dumingag');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();

      final patches = server.to('PATCH', '/admin/dictionary/9').map((r) => jsonDecode(r.body)).toList();
      expect(patches, [
        {'source': 'Elder Maria, Dumingag'},
        {'is_verified': true},
      ]);
      expect(server.word9['is_verified'], isTrue);
      expect(find.text('Review finished'), findsOneWidget);
      expect(find.textContaining('1 verified · 0 skipped'), findsOneWidget);
    });

    testWidgets('does not verify without a source', (tester) async {
      final server = await openDictionary(tester);
      await tester.tap(find.text('Review 1 pending'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(server.to('PATCH', '/admin/dictionary/9'), isEmpty);
      expect(find.textContaining('Enter who or what confirms this word'), findsOneWidget);
    });

    testWidgets('skipping changes nothing on the server', (tester) async {
      final server = await openDictionary(tester);
      await tester.tap(find.text('Review 1 pending'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(server.to('PATCH', '/admin/dictionary/9'), isEmpty);
      expect(find.textContaining('0 verified · 1 skipped'), findsOneWidget);
    });

    testWidgets('a role that cannot verify gets no review queue', (tester) async {
      await openDictionary(tester, permissions: _contentManager);
      expect(find.textContaining('Pending review'), findsWidgets); // the filter chip
      expect(find.text('Review 1 pending'), findsNothing);
    });
  });

  testWidgets('lesson preview shows the lesson and marks the correct quiz answer', (tester) async {
    _bigScreen(tester);
    final server = FakeServer(
      roles: const ['ANALYST'],
      permissions: const ['dashboard.view', 'modules.view', 'dictionary.view', 'audit.view'],
    );
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.tap(find.text('Modules').first);
    await tester.pumpAndSettle();
    // Read-only roles can preview too.
    await tester.tap(find.byTooltip('Preview').first);
    await tester.pumpAndSettle();
    expect(find.text('Lesson 1 of 1'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('1. Q?'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Correct answer: b')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('1. Q?'), findsNothing);
  });

  // ---- Learners and class report (Phase 12, D8) ----

  group('learners', () {
    testWidgets('shows the class report and each learner, with details', (tester) async {
      _bigScreen(tester);
      final server = FakeServer();
      await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
      await _signIn(tester);
      await tester.tap(find.text('Learners').first);
      await tester.pumpAndSettle();
      expect(find.text('Active this week'), findsOneWidget);
      expect(find.text('80%'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Basic Greetings: 100%')), findsOneWidget);
      expect(find.text('Ana Reyes'), findsOneWidget);

      await tester.tap(find.text('Ana Reyes'));
      await tester.pumpAndSettle();
      expect(find.text('ana@learnlite.test · @ana'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Numbers: 0/5')), findsOneWidget);
      expect(find.text('water → sawa (3×)'), findsOneWidget);
    });

    testWidgets('explains an empty list', (tester) async {
      _bigScreen(tester);
      final server = FakeServer()..learners = [];
      await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
      await _signIn(tester);
      await tester.tap(find.text('Learners').first);
      await tester.pumpAndSettle();
      expect(find.text('No learners have reported yet'), findsOneWidget);
    });

    testWidgets('roles without learners.view do not see or load the page', (tester) async {
      _bigScreen(tester);
      final server = FakeServer(roles: const ['CONTENT_MANAGER'], permissions: _contentManager);
      await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
      await _signIn(tester);
      expect(find.text('Learners'), findsNothing);
      expect(server.to('GET', '/admin/learners'), isEmpty);
    });
  });

  testWidgets('Ctrl+K opens the command palette and jumps to a page', (tester) async {
    _bigScreen(tester);
    final server = FakeServer();
    await _launch(tester, AdminStore(vault: MemorySessionVault(), config: _config, httpClient: server.client, identity: server.identity));
    await _signIn(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Go to Learners'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'dictio');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Go to Learners'), findsNothing);
    expect(find.text('Kumusta'), findsOneWidget); // the Dictionary page
  });
}
