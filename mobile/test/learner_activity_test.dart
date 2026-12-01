import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/bundled_learning_content.dart';
import 'package:learnlite/core/dashboard_message.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/content/content_gateway.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late LearningDatabase database;

  setUp(() async {
    database = LearningDatabase(
      factory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
    );
    await database.database;
    await database.seedBundledModule(
      key: bundledOfflineModuleKey,
      module: bundledOfflineModule,
    );
  });

  tearDown(() => database.close());

  test('a fresh guest has no learning activity', () async {
    final gateway = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
    final activity = await gateway.fetchLearnerActivity();

    expect(activity.hasLearningActivity, isFalse);
    expect(activity.completedLessons, 0);
    expect(activity.startedLessons, 0);
    expect(activity.lastQuizAt, isNull);
    expect(
      selectDashboardMessage(activity, now: DateTime.now()).kind,
      DashboardMessageKind.newUser,
    );
  });

  test('lessons, quiz scores and streak are read from SQLite', () async {
    final gateway = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
    final module = (await gateway.fetchModules()).first;
    await gateway.startModuleLesson(module.id, 0);
    // The bundled lesson's single question has answer 0 (see the guest quiz
    // test in learning_database_test.dart), so answer 1 is wrong.
    expect(module.lessons.first.quiz, hasLength(1));
    await gateway.submitLessonQuiz(module.id, 0, [1]);

    final activity = await gateway.fetchLearnerActivity();
    expect(activity.startedLessons, 1);
    expect(activity.completedLessons, 1);
    expect(activity.lessonsCompletedToday, 1);
    expect(activity.streak, 1);
    expect(activity.lastQuizScore, 0);
    expect(activity.lastQuizTopic, module.lessons.first.title);
  });

  test('a newer vocabulary quiz is the latest quiz', () async {
    final gateway = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
    await gateway.saveVocabularyQuizAttempt(
      category: 'Everyday',
      responses: const [
        VocabularyQuizResponse(
          english: 'water',
          selectedAnswer: 'a',
          correctAnswer: 'a',
        ),
        VocabularyQuizResponse(
          english: 'fire',
          selectedAnswer: 'b',
          correctAnswer: 'c',
        ),
      ],
    );
    final activity = await gateway.fetchLearnerActivity();
    expect(activity.lastQuizScore, 50);
    expect(activity.lastQuizTopic, 'Everyday');
    expect(activity.hasLearningActivity, isTrue);
  });

  test('the previous visit is kept although every profile load '
      'refreshes last_login', () async {
    final gateway = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
    await gateway.fetchProfile(); // creates the guest profile
    final db = await database.database;
    final longAgo = DateTime.utc(2026, 1, 1).toIso8601String();
    await db.update('learners', {'last_login': longAgo});

    // A new app session: the first read sees the stored time…
    final session = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
    await session.fetchProfile();
    final row = await database.learner('offline-guest');
    expect(row!['last_login'], isNot(longAgo), reason: 'last active updated');

    // …and later reads in the same session still report it.
    await session.fetchProfile();
    final activity = await session.fetchLearnerActivity();
    expect(activity.previousActiveAt, DateTime.parse(longAgo));
  });

  test('the shown message is remembered across app restarts', () async {
    final first = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
    await first.fetchLearnerActivity();
    await first.rememberDashboardMessage('returning.1');

    // Same session: kept as the session's message.
    expect((await first.fetchLearnerActivity()).sessionMessageId, 'returning.1');

    final restarted = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
    final activity = await restarted.fetchLearnerActivity();
    expect(activity.lastShownMessageId, 'returning.1');
    expect(activity.sessionMessageId, isNull);
  });
}
