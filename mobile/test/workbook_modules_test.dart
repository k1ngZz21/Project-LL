import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/workbook_modules.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late List<LocalVocabularyEntry> workbook;

  setUpAll(() async {
    final catalog = await LocalVocabularyRepository().load();
    // The main workbook and the starter list, as the app seeds them.
    workbook = [...catalog.vocabulary, ...catalog.starterList];
  });

  group('workbook module generation', () {
    test('builds the workbook modules plus the starter-list module', () {
      final seeds = buildWorkbookModules(workbook);

      expect(seeds.map((seed) => seed.module['title']), [
        'Basic Greetings',
        'Family & Community',
        'Numbers & Counting',
        'Everyday Phrases',
        'Culture & Traditions',
        starterModuleTitle,
      ]);
      expect(seeds.map((seed) => seed.key), [
        for (var n = 1; n <= 5; n++) 'workbook-module-$n',
        starterModuleKey,
      ]);
      final lessonCount = seeds.fold<int>(
        0,
        (sum, seed) => sum + (seed.module['lessons'] as List).length,
      );
      expect(lessonCount, 42, reason: '30 workbook + 12 starter lessons');
    });

    test('no lesson has more than the word limit, and none is lost', () {
      final seeds = buildWorkbookModules(workbook);
      var taught = 0;
      for (final seed in seeds) {
        final moduleTitle = seed.module['title'] as String;
        for (final lesson in seed.module['lessons'] as List) {
          final rows = workbookLessonEntries(
            workbook,
            moduleTitle: moduleTitle,
            lessonTitle: lesson['title'] as String,
          );
          expect(rows, isNotEmpty, reason: lesson['title'] as String);
          expect(rows.length, lessThanOrEqualTo(workbookLessonWordLimit));
          taught += rows.length;
        }
      }
      final teachable = workbook.where(
        (e) =>
            e.english.trim().isNotEmpty &&
            e.subanen.trim().isNotEmpty &&
            ((e.sourceFile == workbookSourceFile &&
                    workbookModuleNumber(e.module) != null &&
                    e.topic.trim().isNotEmpty) ||
                e.sourceFile == starterSourceFile),
      );
      expect(taught, teachable.length, reason: 'every word is in a lesson');
    });

    test('a long topic is split into evenly sized, numbered parts', () {
      final everyday = buildWorkbookModules(workbook)
          .singleWhere((seed) => seed.module['title'] == 'Everyday Phrases')
          .module;
      final titles = [
        for (final lesson in everyday['lessons'] as List)
          lesson['title'] as String,
      ];
      expect(titles, containsAll([
        'Common actions (part 1 of 4)',
        'Common actions (part 4 of 4)',
        'Colors',
      ]));
      final sizes = [
        for (var part = 1; part <= 4; part++)
          workbookLessonEntries(
            workbook,
            moduleTitle: 'Everyday Phrases',
            lessonTitle: 'Common actions (part $part of 4)',
          ).length,
      ];
      expect(sizes.reduce((a, b) => a + b), 29);
      expect(sizes.reduce((a, b) => a > b ? a : b) -
          sizes.reduce((a, b) => a < b ? a : b), lessThanOrEqualTo(1));
    });

    test('each lesson opens with what it is about', () {
      final greetings = buildWorkbookModules(workbook).first.module;
      final lesson = (greetings['lessons'] as List).first;
      final content = lesson['content'] as String;
      expect(content, startsWith('Topic: Part 1 of 2 of "Greetings by time of day"'));
      expect(content, contains('In this lesson you will learn'));
      expect(content, contains('Good morning'));
      expect(content, contains('pending review'));
      expect(lesson['keywords'], contains('Good morning'));
    });

    test('quiz answers and choices come only from workbook rows', () {
      for (final seed in buildWorkbookModules(workbook)) {
        final moduleTitle = seed.module['title'] as String;
        final moduleSubanen = {
          for (final lesson in seed.module['lessons'] as List)
            for (final entry in workbookLessonEntries(
              workbook,
              moduleTitle: moduleTitle,
              lessonTitle: lesson['title'] as String,
            ))
              entry.subanen.trim().toLowerCase(),
        };
        for (final lesson in seed.module['lessons'] as List) {
          final lessonTitle = lesson['title'] as String;
          final lessonRows = workbookLessonEntries(
            workbook,
            moduleTitle: moduleTitle,
            lessonTitle: lessonTitle,
          );
          expect(lessonRows, isNotEmpty, reason: lessonTitle);

          final quiz = lesson['quiz'] as List;
          expect(quiz.length, lessThanOrEqualTo(workbookQuizQuestionLimit));
          for (final question in quiz) {
            final choices = (question['choices'] as List).cast<String>();
            final correct = choices[question['correct_answer_index'] as int];
            // The right answer is the Subanen form of a row in this lesson
            // whose English meaning the question quotes.
            final match = lessonRows.where(
              (row) =>
                  row.subanen.trim() == correct &&
                  (question['question'] as String).contains(
                    '"${row.english.trim()}"',
                  ),
            );
            expect(match, isNotEmpty, reason: question['question'] as String);
            // Every choice is a Subanen form from the same module; no
            // invented answers, and no duplicate choices.
            for (final choice in choices) {
              expect(moduleSubanen, contains(choice.toLowerCase()));
            }
            expect(
              choices.map((choice) => choice.toLowerCase()).toSet().length,
              choices.length,
            );
            expect(
              question['explanation'] as String,
              contains(' row ${match.first.sourceRow}:'),
            );
          }
        }
      }
    });

    test('generation is deterministic', () {
      expect(
        jsonEncode([
          for (final seed in buildWorkbookModules(workbook)) seed.module,
        ]),
        jsonEncode([
          for (final seed in buildWorkbookModules(workbook)) seed.module,
        ]),
      );
    });

    test('rows without a numbered module or topic are not made into lessons',
        () {
      final seeds = buildWorkbookModules(const [
        LocalVocabularyEntry(
          english: 'water',
          bisaya: '',
          subanen: 'tubig',
          module: 'Nature and environment',
          topic: '',
          variety: '',
          alternateForms: '',
          source: '',
          reviewStatus: 'Starter list',
          notes: '',
          sourceFile: workbookSourceFile,
          sourceRow: 3,
        ),
      ]);
      expect(seeds, isEmpty);
    });
  });

  group('workbook module seeding', () {
    late LearningDatabase database;

    setUp(() async {
      database = LearningDatabase(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await database.database;
    });

    tearDown(() => database.close());

    test('installs the modules once and skips while unchanged', () async {
      final repository = LocalVocabularyRepository();
      expect(await database.seedWorkbookModulesIfChanged(repository), isTrue);
      final modules = await database.modules(uid: null);
      expect(modules.length, 6);
      expect(
        modules.fold<int>(0, (sum, m) => sum + (m['lesson_count'] as int)),
        42,
      );

      expect(await database.seedWorkbookModulesIfChanged(repository), isFalse);
      expect((await database.modules(uid: null)).length, 6);
    });

    test('an updated workbook keeps module IDs and learner progress', () async {
      final seeds = buildWorkbookModules(workbook);
      await database.seedWorkbookModules(seeds, fingerprint: 'first');
      final before = await database.modules(uid: null);
      final greetingsId = before.first['id']! as int;

      await database.createLearner(
        uid: 'learner-a',
        email: 'a@example.test',
        username: 'learner_a',
        fullName: 'Learner A',
        learningPreference: 'language',
      );
      expect(await database.completeLesson('learner-a', greetingsId, 0), isTrue);

      // A corrected workbook: the first lesson's text changes.
      final changed = [
        for (final seed in seeds)
          WorkbookModuleSeed(
            key: seed.key,
            module: {
              ...seed.module,
              'description': '${seed.module['description']} (updated)',
            },
          ),
      ];
      await database.seedWorkbookModules(changed, fingerprint: 'second');

      final after = await database.modules(uid: 'learner-a');
      expect(after.length, 6);
      expect(after.map((m) => m['id']), before.map((m) => m['id']));
      expect(after.first['description'], endsWith('(updated)'));
      expect(after.first['completed_lessons'], 1);
    });

    test('progress follows its lesson when topics are split into parts',
        () async {
      // The old layout: one lesson per topic.
      Map<String, dynamic> lesson(int index, String title) => {
        'index': index,
        'title': title,
        'content': title,
        'quiz': [
          {
            'question': 'Q?',
            'choices': ['a', 'b'],
            'correct_answer_index': 0,
          },
        ],
      };
      final old = WorkbookModuleSeed(
        key: 'workbook-module-9',
        module: {
          'title': 'Test module',
          'description': '',
          'is_published': true,
          'lessons': [lesson(0, 'Alpha'), lesson(1, 'Beta'), lesson(2, 'Gamma')],
        },
      );
      await database.seedWorkbookModules([old], fingerprint: 'v2');
      final moduleId = (await database.modules(uid: null)).single['id'] as int;
      await database.createLearner(
        uid: 'learner-b',
        email: 'b@example.test',
        username: 'learner_b',
        fullName: 'Learner B',
        learningPreference: 'both',
      );
      // B finished "Beta" (with a quiz) and stopped in "Gamma".
      await database.submitQuiz('learner-b', moduleId, 1, [0]);
      await database.startLesson('learner-b', moduleId, 2);

      // The new layout: "Alpha" split in two, so "Beta" and "Gamma" move.
      await database.seedWorkbookModules([
        WorkbookModuleSeed(
          key: 'workbook-module-9',
          module: {
            ...old.module,
            'lessons': [
              lesson(0, 'Alpha (part 1 of 2)'),
              lesson(1, 'Alpha (part 2 of 2)'),
              lesson(2, 'Beta'),
              lesson(3, 'Gamma'),
            ],
          },
        ),
      ], fingerprint: 'v3');

      final module = (await database.modules(uid: 'learner-b')).single;
      final lessons = (module['lessons'] as List).cast<Map>();
      expect(module['id'], moduleId);
      expect([for (final l in lessons) l['completed']], [false, false, true, false],
          reason: 'the completion moved with "Beta"');
      expect(module['last_lesson_index'], 3, reason: 'resume stays on "Gamma"');
      expect(await database.quizAttempts('learner-b', moduleId, 2), hasLength(1));
      expect(await database.quizAttempts('learner-b', moduleId, 1), isEmpty);
    });
  });
}
