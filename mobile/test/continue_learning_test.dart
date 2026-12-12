import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/bundled_learning_content.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/dashboard/dashboard_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

LearningModule _module(
  int id, {
  int lessons = 3,
  int done = 0,
  DateTime? lastActivityAt,
}) => LearningModule(
  id: id,
  title: 'Module $id',
  description: '',
  lessonCount: lessons,
  completedLessons: done,
  lastActivityAt: lastActivityAt,
);

Map<String, dynamic> _lessonModule(String title) => {
  'title': title,
  'description': 'Test module',
  'is_published': true,
  'lessons': [
    for (var i = 0; i < 2; i++)
      {
        'index': i,
        'title': '$title lesson $i',
        'content': 'Content',
        'quiz': [
          {
            'question': 'Q?',
            'choices': ['a', 'b'],
            'correct_answer_index': 0,
          },
        ],
      },
  ],
};

void main() {
  group('continueModule', () {
    final morning = DateTime.utc(2026, 11, 22, 8);
    final noon = DateTime.utc(2026, 11, 22, 12);

    test('picks the unfinished module worked in most recently', () {
      final picked = continueModule([
        _module(1, lastActivityAt: morning),
        _module(2),
        _module(3, lastActivityAt: noon),
      ]);
      expect(picked?.id, 3);
    });

    test('skips a finished module even if it was the latest', () {
      final picked = continueModule([
        _module(1, lastActivityAt: morning),
        _module(2, done: 3, lastActivityAt: noon),
      ]);
      expect(picked?.id, 1);
    });

    test('without any activity, the first unfinished module', () {
      final picked = continueModule([
        _module(1, done: 3),
        _module(2),
        _module(3),
      ]);
      expect(picked?.id, 2);
    });

    test('all finished: the first module; none: null', () {
      expect(continueModule([_module(4, done: 3), _module(5, done: 3)])?.id, 4);
      expect(continueModule(const []), isNull);
    });
  });

  group('database', () {
    sqfliteFfiInit();
    late LearningDatabase database;

    setUp(() async {
      database = LearningDatabase(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await database.database;
    });

    tearDown(() => database.close());

    test('the retired study guide is hidden but its records are kept',
        () async {
      final guideId = await database.seedBundledModule(
        key: bundledOfflineModuleKey,
        module: bundledOfflineModule,
      );
      final gateway = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
      await gateway.submitLessonQuiz(guideId, 0, [0]);

      expect(await database.retireBundledModule(bundledOfflineModuleKey),
          isTrue);
      expect(await database.retireBundledModule(bundledOfflineModuleKey),
          isFalse, reason: 'already hidden');

      expect(await gateway.fetchModules(), isEmpty,
          reason: 'not offered to the learner any more');
      final hidden = await database.module(
        guideId,
        uid: 'offline-guest',
        includeUnpublished: true,
      );
      expect(hidden?['completed_lessons'], 1, reason: 'progress kept');
      expect(await gateway.fetchLessonQuizAttempts(guideId, 0), hasLength(1));
    });

    test('retiring on a device that never had the guide does nothing',
        () async {
      expect(await database.retireBundledModule(bundledOfflineModuleKey),
          isFalse);
    });

    test('modules report when the learner last worked in them', () async {
      final firstId = await database.seedBundledModule(
        key: 'test-first',
        module: _lessonModule('First'),
      );
      final secondId = await database.seedBundledModule(
        key: 'test-second',
        module: _lessonModule('Second'),
      );
      final gateway = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');

      var modules = await gateway.fetchModules();
      expect(modules.every((m) => m.lastActivityAt == null), isTrue,
          reason: 'a new learner has no activity');
      expect(continueModule(modules)?.id, firstId);

      await gateway.startModuleLesson(firstId, 0);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // The learner moves on to the second module and stops mid-lesson.
      await gateway.startModuleLesson(secondId, 1);

      modules = await gateway.fetchModules();
      final second = modules.singleWhere((m) => m.id == secondId);
      expect(second.lastActivityAt, isNotNull);
      expect(second.lastLessonIndex, 1);
      expect(continueModule(modules)?.id, secondId,
          reason: 'Continue learning returns to where the learner stopped');
    });
  });
}
