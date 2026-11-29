import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/features/auth/auth_models.dart';
import 'package:learnlite/features/content/content_gateway.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/tutor/learning_engine.dart';

/// The Tutor's teaching engine: levels from real answers, topic mastery,
/// recommendations from weaknesses, practice questions and offline grading.
/// Words are made-up placeholders, not workbook Subanen.
void main() {
  LocalVocabularyEntry word(
    String english,
    String subanen, {
    String alternate = '',
    int row = 1,
  }) => LocalVocabularyEntry(
    english: english,
    bisaya: '',
    subanen: subanen,
    module: '1 · Basics',
    topic: 'Basics',
    variety: '',
    alternateForms: alternate,
    source: 'test',
    reviewStatus: 'Pending review',
    notes: '',
    sourceFile: 'test',
    sourceRow: row,
  );

  final words = [
    word('hello', 'zarim'),
    word('thank you', 'velosa', alternate: 'veloza; velos'),
    word('mother', 'amaro'),
    word('father', 'apari'),
    word('water', 'tubira'),
  ];
  final t0 = DateTime.utc(2026, 11, 1);

  AnswerRecord answer(
    LocalVocabularyEntry entry,
    bool correct, {
    PracticeSkill skill = PracticeSkill.recognition,
    int minute = 0,
  }) => AnswerRecord(
    english: entry.english,
    subanen: entry.subanen,
    correct: correct,
    skill: skill,
    answeredAt: t0.add(Duration(minutes: minute)),
  );

  TutorLessonRef lesson({
    int index = 0,
    bool completed = false,
    bool lastOpened = false,
    List<LocalVocabularyEntry>? entries,
  }) => TutorLessonRef(
    moduleId: 1,
    moduleTitle: 'Basics',
    lesson: ModuleLesson(
      index: index,
      title: 'Lesson $index',
      content: 'Content',
      completed: completed,
      keywords: const [],
      quiz: const [],
    ),
    entries: entries ?? words,
    isLastOpened: lastOpened,
  );

  group('level', () {
    test('few answers keep a beginner, whatever the score', () {
      final answers = [for (var i = 0; i < 7; i++) answer(words[0], true, minute: i)];
      expect(recommendLevel(answers, masteredTopics: 5), LearnerLevel.beginner);
    });

    test('good accuracy gives intermediate; poor accuracy stays beginner', () {
      final good = [
        for (var i = 0; i < 10; i++) answer(words[i % 5], i != 0, minute: i),
      ];
      expect(recommendLevel(good), LearnerLevel.intermediate);
      final poor = [
        for (var i = 0; i < 10; i++) answer(words[i % 5], i.isEven, minute: i),
      ];
      expect(recommendLevel(poor), LearnerLevel.beginner);
    });

    test('advanced needs strong recall and mastered topics', () {
      final answers = [
        for (var i = 0; i < 12; i++)
          answer(words[i % 5], true, skill: PracticeSkill.recall, minute: i),
      ];
      expect(recommendLevel(answers, masteredTopics: 1), LearnerLevel.intermediate);
      expect(recommendLevel(answers, masteredTopics: 2), LearnerLevel.advanced);
      final recognitionOnly = [
        for (var i = 0; i < 12; i++) answer(words[i % 5], true, minute: i),
      ];
      expect(
        recommendLevel(recognitionOnly, masteredTopics: 3),
        LearnerLevel.intermediate,
      );
    });

    test('recent answers count, so a learner can drop back', () {
      final answers = [
        for (var i = 0; i < 30; i++)
          answer(words[i % 5], true, skill: PracticeSkill.recall, minute: i),
        for (var i = 30; i < 60; i++) answer(words[i % 5], false, minute: i),
      ];
      expect(recommendLevel(answers, masteredTopics: 4), LearnerLevel.beginner);
    });
  });

  group('mastery and recommendations', () {
    test('completing a lesson without answers is not mastery', () {
      final topics = buildTopicMastery(
        lessons: [lesson(completed: true)],
        answers: const [],
        checkResults: const {},
      );
      expect(topics.single.status, MasteryStatus.learning);
      expect(topics.single.masteredWords, 0);
    });

    test('repeated mistakes mark the topic and words for review', () {
      final topics = buildTopicMastery(
        lessons: [lesson(completed: true)],
        answers: [
          answer(words[2], false, minute: 1),
          answer(words[2], false, minute: 2),
          for (final w in [words[0], words[1]]) ...[
            answer(w, true, minute: 3),
            answer(w, true, minute: 4),
          ],
        ],
        checkResults: const {},
      );
      final topic = topics.single;
      expect(topic.status, MasteryStatus.needsReview);
      expect([for (final w in topic.weakWords) w.english], ['mother']);
      expect(topic.masteredWords, 2);
      final next = recommendNext(topics).first;
      expect(next.kind, RecommendationKind.reviewWords);
      expect(next.reason, contains('"mother"'));
    });

    test('recognising but not recalling sends the learner to recall practice', () {
      final topics = buildTopicMastery(
        lessons: [lesson(completed: true)],
        answers: [
          for (var i = 0; i < 5; i++) answer(words[i], true, minute: i),
          for (var i = 0; i < 5; i++)
            answer(words[i], i == 4, skill: PracticeSkill.recall, minute: 10 + i),
        ],
        checkResults: const {},
      );
      final next = recommendNext(topics).first;
      expect(next.kind, RecommendationKind.practiceRecall);
      expect(next.practiceSkill, PracticeSkill.recall);
      expect(next.opensPractice, isTrue);
      expect(next.words, hasLength(4));
    });

    test('an unfinished lesson is resumed before a new one is started', () {
      final topics = buildTopicMastery(
        lessons: [
          lesson(index: 0, completed: true),
          lesson(index: 1, lastOpened: true),
          lesson(index: 2),
        ],
        answers: const [],
        checkResults: const {},
      );
      final kinds = recommendNext(topics).map((r) => r.kind).toList();
      expect(kinds.first, RecommendationKind.continueLesson);
      expect(kinds, contains(RecommendationKind.startLesson));
      expect(recommendNext(topics)[1].topic.lesson.lessonIndex, 2);
    });

    test('mastery needs known words and a good check score', () {
      final ref = lesson(completed: true);
      final answers = [
        for (final w in words) ...[
          answer(w, true, minute: 1),
          answer(w, true, minute: 2),
        ],
      ];
      QuizResult check(int score) => QuizResult(
        attemptId: 1,
        score: score,
        totalQuestions: 5,
        correctAnswers: score ~/ 20,
        incorrectAnswers: 5 - score ~/ 20,
        lessonXpAwarded: 0,
        totalXpAwarded: 0,
        completedAt: t0,
        questions: const [],
      );
      final low = buildTopicMastery(
        lessons: [ref],
        answers: answers,
        checkResults: {ref.key: [check(60)]},
      ).single;
      expect(low.status, MasteryStatus.learning);
      final high = buildTopicMastery(
        lessons: [ref],
        answers: answers,
        checkResults: {ref.key: [check(60), check(100)]},
      ).single;
      expect(high.status, MasteryStatus.mastered);
      expect(high.bestCheckScore, 100);
    });

    test('lesson quiz results are read back as recall answers per word', () {
      final result = QuizResult(
        attemptId: 1,
        score: 50,
        totalQuestions: 2,
        correctAnswers: 1,
        incorrectAnswers: 1,
        lessonXpAwarded: 0,
        totalXpAwarded: 0,
        completedAt: t0,
        questions: const [
          QuizResultQuestion(
            question: 'Which Subanen form does the workbook give for "hello"?',
            choices: ['amaro', 'zarim'],
            selectedAnswerIndex: 1,
            correctAnswerIndex: 1,
          ),
          QuizResultQuestion(
            question: 'Which Subanen form does the workbook give for "mother"?',
            choices: ['amaro', 'zarim'],
            selectedAnswerIndex: 1,
            correctAnswerIndex: 0,
          ),
          QuizResultQuestion(
            question: 'A question in another format',
            choices: ['a', 'b'],
            selectedAnswerIndex: 0,
            correctAnswerIndex: 0,
          ),
        ],
      );
      final records = answersFromLessonQuiz(result);
      expect(records, hasLength(2));
      expect(records[0].wordKey, workbookWordKey('hello', 'zarim'));
      expect(records[0].correct, isTrue);
      expect(records[1].subanen, 'amaro');
      expect(records[1].correct, isFalse);
    });
  });

  group('practice questions', () {
    test('each level uses its own question types and count', () {
      for (final level in LearnerLevel.values) {
        final plan = PracticePlan.forLevel(level);
        final round = buildPracticeRound(
          words: words,
          distractorPool: words,
          plan: plan,
          random: Random(1),
        );
        expect(round, hasLength(plan.questionCount), reason: level.name);
        expect(
          round.map((q) => q.type).toSet().difference(plan.types.toSet()),
          isEmpty,
          reason: level.name,
        );
      }
      expect(PracticePlan.forLevel(LearnerLevel.beginner).hintLimit, isNull);
      expect(PracticePlan.forLevel(LearnerLevel.advanced).hintLimit, 1);
      final recall = PracticePlan.forLevel(
        LearnerLevel.beginner,
        focus: PracticeSkill.recall,
      );
      expect(recall.types.every((t) => t.skill == PracticeSkill.recall), isTrue);
    });

    test('focus words come first and words repeat at most twice', () {
      final round = buildPracticeRound(
        words: words.take(2).toList(),
        distractorPool: words,
        plan: PracticePlan.forLevel(LearnerLevel.advanced),
        focusWords: {workbookWordKey('mother', 'amaro'), workbookWordKey('thank you', 'velosa')},
        random: Random(2),
      );
      expect(round.first.english, 'thank you');
      expect(round, hasLength(4)); // 2 words × 2, though the plan asks for 8
    });

    test('questions never show the answer before submitting', () {
      final round = buildPracticeRound(
        words: words,
        distractorPool: words,
        plan: PracticePlan.forLevel(LearnerLevel.advanced),
        random: Random(3),
      );
      for (final question in round) {
        if (question.type == PracticeQuestionType.identification ||
            question.type == PracticeQuestionType.fillInTheBlank) {
          expect(question.prompt, isNot(contains(question.subanen)));
          expect(question.hint(), isNot(contains(question.subanen)));
        }
        if (question.type == PracticeQuestionType.multipleChoice) {
          expect(question.choices, contains(question.subanen));
          expect(question.choices.toSet(), hasLength(question.choices.length));
        }
        if (question.blankedForm case final blanked?) {
          expect(blanked, isNot(question.subanen));
          expect(blanked.length, question.subanen.length);
        }
      }
    });

    test('a single-word lesson still gets questions without distractors', () {
      final round = buildPracticeRound(
        words: [words[0]],
        distractorPool: const [],
        plan: PracticePlan.forLevel(LearnerLevel.beginner),
        random: Random(4),
      );
      expect(round, isNotEmpty);
      for (final question in round) {
        if (!question.type.isTyped) {
          expect(question.choices.length, greaterThanOrEqualTo(2));
        }
      }
    });

    test('no usable words gives no questions', () {
      expect(
        buildPracticeRound(
          words: [word('hello', '')],
          distractorPool: words,
          plan: PracticePlan.forLevel(LearnerLevel.beginner),
        ),
        isEmpty,
      );
    });
  });

  group('answer checking', () {
    PracticeQuestion typed(PracticeQuestionType type, LocalVocabularyEntry entry) =>
        PracticeQuestion(
          type: type,
          prompt: 'p',
          entry: entry,
          acceptedAnswers: type == PracticeQuestionType.shortAnswer
              ? englishMeanings(entry)
              : subanenForms(entry),
        );

    test('typed Subanen ignores case, spaces, punctuation and accents', () {
      final q = typed(PracticeQuestionType.identification, words[1]);
      for (final text in ['velosa', ' VELOSA! ', 'velósa', 'veloza', 'velos']) {
        expect(checkPracticeAnswer(q, typed: text).verdict, AnswerVerdict.correct, reason: text);
      }
      expect(checkPracticeAnswer(q, typed: 'velisa').verdict, AnswerVerdict.almost);
      expect(checkPracticeAnswer(q, typed: 'amaro').verdict, AnswerVerdict.incorrect);
      expect(checkPracticeAnswer(q, typed: '').isCorrect, isFalse);
    });

    test('short words get no spelling allowance', () {
      final q = typed(PracticeQuestionType.identification, word('one', 'isa'));
      expect(checkPracticeAnswer(q, typed: 'iso').verdict, AnswerVerdict.incorrect);
    });

    test('short answers accept articles and listed meanings', () {
      final q = typed(PracticeQuestionType.shortAnswer, word('mother; mom', 'amaro'));
      for (final text in ['mother', 'Mom', 'the mother', 'mother; mom']) {
        expect(checkPracticeAnswer(q, typed: text).isCorrect, isTrue, reason: text);
      }
      expect(checkPracticeAnswer(q, typed: 'father').isCorrect, isFalse);
    });

    test('choices are checked by index and explained from the workbook row', () {
      final q = buildPracticeRound(
        words: [words[2]],
        distractorPool: words,
        plan: const PracticePlan(
          questionCount: 1,
          types: [PracticeQuestionType.multipleChoice],
          hintLimit: null,
        ),
        random: Random(5),
      ).single;
      final right = checkPracticeAnswer(q, choice: q.correctChoice);
      expect(right.isCorrect, isTrue);
      expect(right.message, contains('The workbook gives "amaro" for "mother"'));
      final wrong = checkPracticeAnswer(q, choice: (q.correctChoice! + 1) % q.choices.length);
      expect(wrong.isCorrect, isFalse);
      expect(wrong.message, contains('The answer is "amaro"'));
      expect(checkPracticeAnswer(q).isCorrect, isFalse);
    });

    test('saved practice responses read back with their skill', () {
      final recall = typed(PracticeQuestionType.identification, words[0]);
      final recognition = typed(PracticeQuestionType.shortAnswer, words[2]);
      final checks = [
        checkPracticeAnswer(recall, typed: 'zarim'),
        checkPracticeAnswer(recognition, typed: 'wrong'),
      ];
      final responses = practiceResponses([recall, recognition], checks);
      final attempts = [
        for (final MapEntry(key: skill, value: list) in responses.entries)
          VocabularyQuizAttempt(
            id: skill.name,
            category: practiceCategory('Lesson 0', skill),
            completedAt: t0,
            responses: list,
          ),
      ];
      final records = answersFromVocabularyAttempts(attempts);
      expect(records, hasLength(2));
      final byWord = {for (final r in records) r.english: r};
      expect(byWord['hello']!.skill, PracticeSkill.recall);
      expect(byWord['hello']!.correct, isTrue);
      expect(byWord['mother']!.skill, PracticeSkill.recognition);
      expect(byWord['mother']!.correct, isFalse);
    });
  });

  test('lesson objectives come from the lesson words', () {
    final objectives = lessonObjectives(lesson());
    expect(objectives.first, contains('"hello"'));
    expect(objectives.first, contains('and 1 more'));
    expect(lessonObjectives(lesson(entries: const [])).first, contains('Lesson 0'));
  });
}
