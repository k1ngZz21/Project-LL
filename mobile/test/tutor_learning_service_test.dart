import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/tutor/learning_engine.dart';
import 'package:learnlite/features/tutor/tutor_learning_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The Tutor's learning data, end to end and offline: the bundled workbook
/// seeded into SQLite, the app's own gateway with no Firebase (a guest), a
/// comprehension check and a practice round saved and read back after the
/// database is closed and opened again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory folder;
  late String path;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('learnlite_tutor_');
    path = p.join(folder.path, 'learnlite.db');
  });

  tearDown(() async {
    if (await folder.exists()) await folder.delete(recursive: true);
  });

  Future<(LearningDatabase, TutorLearningService)> open() async {
    final database = LearningDatabase(
      factory: databaseFactoryFfi,
      databasePath: path,
    );
    final repository = LocalVocabularyRepository();
    await database.seedVocabularyIfChanged(repository);
    await database.seedWorkbookModulesIfChanged(repository);
    final gateway = FirebaseAuthGateway(database: database);
    return (
      database,
      TutorLearningService(auth: gateway, dictionary: gateway),
    );
  }

  test('lessons come with their workbook words and start fresh', () async {
    final (database, service) = await open();
    addTearDown(database.close);
    final snapshot = await service.load();

    expect(snapshot.lessons, isNotEmpty);
    final first = snapshot.lessons.first;
    expect(first.moduleTitle, 'Basic Greetings');
    expect(first.entries, isNotEmpty);
    for (final entry in first.entries) {
      expect(entry.english.trim(), isNotEmpty);
      expect(entry.subanen.trim(), isNotEmpty);
    }
    expect(snapshot.recommendedLevel, LearnerLevel.beginner);
    expect(snapshot.completedLessons, 0);
    expect(snapshot.next?.kind, RecommendationKind.startLesson);
    expect(snapshot.next?.topic.lesson.key, first.key);
  });

  test('a check and a practice round persist and drive the next step', () async {
    var (database, service) = await open();
    var snapshot = await service.load();
    final lesson = snapshot.lessons.first;
    final quiz = lesson.lesson.quiz;
    expect(quiz, isNotEmpty);

    // Answer every check question wrongly.
    final module = await service.auth.fetchModule(lesson.moduleId);
    final wrong = [
      for (final question in module.lessons[lesson.lessonIndex].quiz)
        question.choices.length - 1,
    ];
    final attempts = await service.auth.fetchLessonQuizAttempts(
      lesson.moduleId,
      lesson.lessonIndex,
    );
    expect(attempts, isEmpty);
    final result = await service.auth.submitLessonQuiz(
      lesson.moduleId,
      lesson.lessonIndex,
      wrong,
    );
    expect(result.totalQuestions, quiz.length);

    // A practice round where every typed answer is right.
    final questions = buildPracticeRound(
      words: lesson.entries,
      distractorPool: snapshot.moduleEntries[lesson.moduleId]!,
      plan: PracticePlan.forLevel(
        LearnerLevel.beginner,
        focus: PracticeSkill.recall,
      ),
    );
    final checks = [
      for (final question in questions)
        checkPracticeAnswer(question, typed: question.subanen),
    ];
    expect(checks.every((check) => check.isCorrect), isTrue);
    await service.savePractice(lesson, questions, checks);

    // Close and reopen: everything was saved in SQLite.
    await database.close();
    (database, service) = await open();
    addTearDown(database.close);
    snapshot = await service.load();

    final reopened = snapshot.lessons.firstWhere((l) => l.key == lesson.key);
    expect(reopened.completed, isTrue);
    final topic = snapshot.topicFor(reopened)!;
    expect(topic.checkAttempts, 1);
    expect(topic.bestCheckScore, result.score);
    expect(
      snapshot.answers.where((a) => a.skill == PracticeSkill.recall).length,
      greaterThanOrEqualTo(questions.length),
    );
    // Words missed in the check but right in the latest practice are not
    // "mastered" yet (one right answer), and nothing is marked weak by an
    // older mistake once the latest answer is right.
    expect(topic.status, isNot(MasteryStatus.mastered));
    expect(snapshot.recommendations, isNotEmpty);
  });
}
