import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:learnlite/app/app_navigation.dart';
import 'package:learnlite/core/dashboard_message.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/learning_snapshot.dart';
import 'package:learnlite/core/server_content_sync.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/dashboard/dashboard_screen.dart';

/// Home greets the learner once: `Welcome, <name>` and then a message that
/// does not greet again, and the fallback never flashes before it.
void main() {
  const name = 'Test Learner';
  const snapshot = LearningSnapshot(fullName: name);
  final now = DateTime.now();

  Future<void> pumpDashboard(WidgetTester tester, AuthGateway gateway) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DashboardScreen(
            snapshot: snapshot,
            gateway: gateway,
            onOpenModules: () {},
            onContinueLearning: (_) async {},
            onOpenRewards: () {},
            onOpenVocabulary: () {},
          ),
        ),
      ),
    );
  }

  bool messageVisible(WidgetTester tester) => tester
      .widget<Visibility>(find.byKey(const ValueKey('dashboard-message')))
      .visible;

  /// Texts on Home that greet the learner.
  Finder greetings() => find.byWidgetPredicate((widget) {
    if (widget is! Text) return false;
    final text = (widget.data ?? '').trim().toLowerCase();
    return text.startsWith('welcome') || text.startsWith('good to see you');
  });

  testWidgets('the fallback is not shown while activity loads', (
    tester,
  ) async {
    final gateway = _ActivityGateway();
    await pumpDashboard(tester, gateway);
    await tester.pump();

    expect(messageVisible(tester), isFalse);
    expect(
      find.text(DashboardMessage.fallback.headline).hitTestable(),
      findsNothing,
    );

    gateway.activity.complete(
      LearnerActivity(
        completedLessons: 3,
        startedLessons: 3,
        previousActiveAt: now.subtract(const Duration(days: 1)),
        lastLessonCompletedAt: now.subtract(const Duration(days: 5)),
        sessionMessageId: 'returning.2',
      ),
    );
    await tester.pump();
    expect(messageVisible(tester), isTrue);
    expect(find.text('Let’s keep learning'), findsOneWidget);
  });

  final cases = <String, (LearnerActivity, String)>{
    'new learner': (const LearnerActivity(), 'Welcome to LearnLite!'),
    'returning learner': (
      LearnerActivity(
        completedLessons: 3,
        startedLessons: 3,
        previousActiveAt: now.subtract(const Duration(days: 1)),
        lastLessonCompletedAt: now.subtract(const Duration(days: 5)),
        sessionMessageId: 'returning.0',
      ),
      'Welcome back!',
    ),
    'inactive learner': (
      LearnerActivity(
        completedLessons: 3,
        startedLessons: 3,
        previousActiveAt: now.subtract(const Duration(days: 10)),
        lastLessonCompletedAt: now.subtract(const Duration(days: 10)),
        sessionMessageId: 'inactive.1',
      ),
      'Good to see you again',
    ),
  };
  for (final MapEntry(key: label, value: (activity, headline))
      in cases.entries) {
    testWidgets('a $label is greeted once', (tester) async {
      final message = selectDashboardMessage(activity, now: now);
      expect(message.headline, headline, reason: 'test setup');

      final gateway = _ActivityGateway();
      await pumpDashboard(tester, gateway);
      gateway.activity.complete(activity);
      await tester.pump();

      expect(messageVisible(tester), isTrue);
      expect(find.text('Welcome, $name'), findsOneWidget);
      expect(find.text(headline), findsNothing);
      expect(find.text(message.body), findsOneWidget);
      expect(greetings(), findsOneWidget);
      expect(gateway.remembered, [message.id]);
    });
  }

  testWidgets('a message that is not a greeting keeps its headline', (
    tester,
  ) async {
    final gateway = _ActivityGateway();
    await pumpDashboard(tester, gateway);
    gateway.activity.complete(
      LearnerActivity(
        completedLessons: 3,
        startedLessons: 3,
        lessonsCompletedToday: 1,
        previousActiveAt: now.subtract(const Duration(days: 1)),
        lastLessonCompletedAt: now,
        sessionMessageId: 'completedLesson.0',
      ),
    );
    await tester.pump();

    expect(find.text('Great work!'), findsOneWidget);
    expect(greetings(), findsOneWidget);
  });

  testWidgets('the fallback is shown when activity cannot be read', (
    tester,
  ) async {
    final gateway = _ActivityGateway();
    await pumpDashboard(tester, gateway);
    gateway.activity.completeError(StateError('database closed'));
    await tester.pump();

    expect(messageVisible(tester), isTrue);
    expect(
      find.text(DashboardMessage.fallback.headline).hitTestable(),
      findsOneWidget,
    );
    expect(find.text(DashboardMessage.fallback.body), findsOneWidget);
    expect(gateway.remembered, isEmpty);
  });

  testWidgets(
    'a content sync crossfade overlays the two greetings in one place',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sync = Completer<ContentSyncResult?>();
      final gateway = _SyncingGateway(sync.future);
      await tester.pumpWidget(
        MaterialApp(
          home: AppShell(
            profile: const LearnerProfile(
              username: 'test_user',
              fullName: name,
            ),
            authGateway: gateway,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Welcome, $name'), findsOneWidget);
      expect(find.text('Welcome back!'), findsNothing);

      // A sync with new content rebuilds Home inside the AnimatedSwitcher.
      sync.complete(
        ContentSyncResult(
          counts: const ServerSyncCounts(
            modules: 1,
            entries: 0,
            unpublishedModules: 0,
            hiddenEntries: 0,
          ),
          syncedAt: now,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));

      // Mid-crossfade the old and new Home are both in the tree. On a phone
      // Home is taller than the screen, so both fill it and their greeting
      // lines sit at the same place and read as one. On a screen taller
      // than Home (e.g. 390x1400) the AnimatedSwitcher centres two
      // differently sized pages and the lines are apart for 220 ms; that
      // is not covered by this fix.
      final lines = find.text('Welcome, $name');
      expect(lines, findsNWidgets(2));
      expect(tester.getRect(lines.first), tester.getRect(lines.last));
      expect(find.text('Welcome back!'), findsNothing);

      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Welcome, $name'), findsOneWidget);
      expect(greetings(), findsOneWidget);
      await tester.pump(const Duration(seconds: 5)); // SnackBar timer
    },
  );
}

/// Learner activity under the test's control; everything else on Home is
/// empty or unavailable.
class _ActivityGateway implements AuthGateway, LearnerActivityGateway {
  final activity = Completer<LearnerActivity>();
  final remembered = <String>[];

  @override
  Future<LearnerActivity> fetchLearnerActivity() => activity.future;

  @override
  Future<void> rememberDashboardMessage(String messageId) async =>
      remembered.add(messageId);

  @override
  Future<List<LearningModule>> fetchModules({String search = ''}) async =>
      const [];

  @override
  Future<RewardsOverview> fetchRewards() =>
      Future.error(StateError('no rewards in this test'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A returning learner whose classroom sync completes when the test says so.
class _SyncingGateway extends _ActivityGateway implements ContentSyncProvider {
  _SyncingGateway(Future<ContentSyncResult?> result)
    : contentSync = _FakeContentSync(result) {
    activity.complete(
      LearnerActivity(
        completedLessons: 3,
        startedLessons: 3,
        previousActiveAt: DateTime.now().subtract(const Duration(days: 1)),
        lastLessonCompletedAt: DateTime.now().subtract(
          const Duration(days: 5),
        ),
        sessionMessageId: 'returning.0',
      ),
    );
  }

  @override
  final ServerContentSync contentSync;

  @override
  Future<LearnerProfile> fetchProfile() async =>
      const LearnerProfile(username: 'test_user', fullName: 'Test Learner');
}

class _FakeContentSync implements ServerContentSync {
  _FakeContentSync(this._result);

  final Future<ContentSyncResult?> _result;

  @override
  Future<ContentSyncResult?> syncIfDue() => _result;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
