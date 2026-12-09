import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learner_cloud_store.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/settings/settings_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Records which backups were deleted; can fail or hang on request.
class _FakeCloudStore implements LearnerCloudStore {
  _FakeCloudStore({this.failWith, this.hang = false});

  final Object? failWith;
  final bool hang;
  final List<String> deleted = [];

  @override
  Future<void> delete(String uid) async {
    if (hang) await Completer<void>().future;
    if (failWith != null) throw failWith!;
    deleted.add(uid);
  }

  @override
  Future<Map<String, Object?>?> read(String uid) async => null;

  @override
  Future<void> write(String uid, Map<String, Object?> backup) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  // Account deletion's online-backup step (firestore.rules allow backup
  // access only to the verified owner). Release-readiness review 2026-12-05:
  // an unverified account could not delete itself, because this step was
  // always tried and always refused.
  group('deleteOnlineBackupBeforeAccount', () {
    test('an unverified account skips the backup step and is not blocked',
        () async {
      final store = _FakeCloudStore(
        failWith: Exception('PERMISSION_DENIED'),
      );
      await deleteOnlineBackupBeforeAccount(
        store: store,
        uid: 'unverified-uid',
        emailVerified: false,
      );
      expect(store.deleted, isEmpty);
    });

    test('a verified account deletes only its own backup', () async {
      final store = _FakeCloudStore();
      await deleteOnlineBackupBeforeAccount(
        store: store,
        uid: 'owner-uid',
        emailVerified: true,
      );
      expect(store.deleted, ['owner-uid']);
    });

    test('a verified account is kept when its backup cannot be deleted',
        () async {
      final store = _FakeCloudStore(failWith: Exception('offline'));
      await expectLater(
        deleteOnlineBackupBeforeAccount(
          store: store,
          uid: 'owner-uid',
          emailVerified: true,
        ),
        throwsA(
          isA<AuthFailure>().having(
            (failure) => failure.message,
            'message',
            contains('the account was kept'),
          ),
        ),
      );
      expect(store.deleted, isEmpty);
    });

    test('a backup delete that hangs times out and keeps the account',
        () async {
      await expectLater(
        deleteOnlineBackupBeforeAccount(
          store: _FakeCloudStore(hang: true),
          uid: 'owner-uid',
          emailVerified: true,
          timeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<AuthFailure>()),
      );
    });

    test('without an online store there is nothing to delete', () async {
      await deleteOnlineBackupBeforeAccount(
        store: null,
        uid: 'owner-uid',
        emailVerified: true,
      );
    });
  });

  group('deleteLearnerData', () {
    late LearningDatabase database;

    setUp(() async {
      database = LearningDatabase(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await database.database;
    });

    tearDown(() => database.close());

    Future<int> saveModule() async {
      final id = await database.saveModule({
        'title': 'Local lesson',
        'description': 'Stored offline',
        'lessons': [
          {
            'title': 'Lesson one',
            'content': 'Saved locally.',
            'quiz': [
              {
                'question': 'Which answer is correct?',
                'choices': ['Incorrect', 'Correct'],
                'correct_answer_index': 1,
                'explanation': 'The second option.',
              },
            ],
          },
        ],
      });
      await database.setModulePublished(id, true);
      return id;
    }

    Future<void> addLearnerWithProgress(String uid, int moduleId) async {
      await database.createLearner(
        uid: uid,
        email: '$uid@example.test',
        username: uid.replaceAll('-', '_'),
        fullName: 'Learner $uid',
        learningPreference: 'both',
      );
      await database.completeLesson(uid, moduleId, 0);
      await database.submitQuiz(uid, moduleId, 0, [1]);
      await database.addHistory(id: 'h-$uid', uid: uid, eventType: 'test');
      await database.addRecentSearch(uid, 'water');
      final db = await database.database;
      await db.insert('app_metadata', {
        'key': 'tutor_state_v1:$uid',
        'value': '{}',
      });
    }

    Future<Map<String, int>> countsFor(String uid) async {
      final db = await database.database;
      final counts = <String, int>{};
      for (final table in const [
        'learners',
        'quiz_results',
        'lesson_completions',
        'learning_history',
        'dictionary_searches',
      ]) {
        final rows = await db.rawQuery(
          'SELECT COUNT(*) AS n FROM $table WHERE uid = ?',
          [uid],
        );
        counts[table] = rows.single['n']! as int;
      }
      final meta = await db.query(
        'app_metadata',
        where: 'key = ?',
        whereArgs: ['tutor_state_v1:$uid'],
      );
      counts['app_metadata'] = meta.length;
      return counts;
    }

    test('erases only the deleted account; others, guest and lessons stay',
        () async {
      final moduleId = await saveModule();
      await addLearnerWithProgress('learner-a', moduleId);
      await addLearnerWithProgress('learner-b', moduleId);
      await addLearnerWithProgress('offline-guest', moduleId);
      final db = await database.database;
      await db.insert('app_metadata', {'key': 'unrelated', 'value': 'x'});
      final keepB = await countsFor('learner-b');
      final keepGuest = await countsFor('offline-guest');
      expect(keepB.values.every((n) => n > 0), isTrue, reason: '$keepB');

      await database.deleteLearnerData('learner-a');

      expect(
        (await countsFor('learner-a')).values.every((n) => n == 0),
        isTrue,
      );
      expect(await countsFor('learner-b'), keepB);
      expect(await countsFor('offline-guest'), keepGuest);
      expect(await database.module(moduleId, uid: null), isNotNull);
      expect(
        await db.query('app_metadata', where: "key = 'unrelated'"),
        hasLength(1),
      );
    });

    test('refuses the guest profile and an empty id', () async {
      expect(
        () => database.deleteLearnerData('offline-guest'),
        throwsArgumentError,
      );
      expect(() => database.deleteLearnerData(' '), throwsArgumentError);
    });
  });

  group('Settings: Delete account', () {
    Future<_DeletingGateway> openDialog(WidgetTester tester) async {
      final gateway = _DeletingGateway();
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              gateway: gateway,
              profile: const LearnerProfile(
                username: 'test_user',
                fullName: 'Test Learner',
              ),
              accountEmail: 'learner@example.test',
              onSignOut: () async => gateway.signedOut = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('settings-delete-account'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      return gateway;
    }

    FilledButton confirmButton(WidgetTester tester) => tester.widget(
      find.byKey(const ValueKey('delete-account-confirm')),
    );

    testWidgets('needs the checkbox and the password before deleting',
        (tester) async {
      final gateway = await openDialog(tester);
      expect(find.text('Delete account?'), findsOneWidget);
      expect(confirmButton(tester).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('delete-account-understood')));
      await tester.pumpAndSettle();
      expect(confirmButton(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('delete-account-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Enter your current password.'), findsOneWidget);
      expect(gateway.attempts, 0);

      await tester.enterText(
        find.byKey(const ValueKey('delete-account-password')),
        'Secret123abc',
      );
      await tester.tap(find.byKey(const ValueKey('delete-account-confirm')));
      await tester.pumpAndSettle();
      expect(gateway.attempts, 1);
      expect(gateway.lastPassword, 'Secret123abc');
      expect(gateway.signedOut, isTrue);
      expect(find.text('Your account has been deleted.'), findsOneWidget);
    });

    testWidgets('shows the error and keeps the account when deletion fails',
        (tester) async {
      final gateway = await openDialog(tester);
      gateway.failure = const AuthFailure('Your password is incorrect.');
      await tester.tap(find.byKey(const ValueKey('delete-account-understood')));
      await tester.enterText(
        find.byKey(const ValueKey('delete-account-password')),
        'wrong',
      );
      await tester.tap(find.byKey(const ValueKey('delete-account-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Your password is incorrect.'), findsOneWidget);
      expect(find.text('Delete account?'), findsOneWidget);
      expect(gateway.signedOut, isFalse);
    });

    testWidgets('Cancel deletes nothing', (tester) async {
      final gateway = await openDialog(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Delete account?'), findsNothing);
      expect(gateway.attempts, 0);
      expect(gateway.signedOut, isFalse);
    });

    testWidgets('guests (no account email) see no Delete account row',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              gateway: _DeletingGateway(),
              profile: const LearnerProfile(
                username: 'guest',
                fullName: 'Guest',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-delete-account')),
        findsNothing,
      );
    });
  });
}

class _DeletingGateway implements AuthGateway {
  int attempts = 0;
  String? lastPassword;
  AuthFailure? failure;
  bool signedOut = false;

  @override
  Future<void> deleteAccount({required String currentPassword}) async {
    attempts++;
    lastPassword = currentPassword;
    final error = failure;
    if (error != null) throw error;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
