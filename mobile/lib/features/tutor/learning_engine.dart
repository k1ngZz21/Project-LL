import 'dart:math';

import '../auth/auth_models.dart';
import '../content/content_gateway.dart';
import '../content/local_vocabulary.dart';

/// The AI Tutor's teaching engine: learner levels, topic mastery, what to
/// study next, practice questions and answer checking.
///
/// Everything here is plain Dart working on data already on the device
/// (workbook rows, lesson quiz results and practice results), so it works
/// offline and never asks the AI to grade an answer or supply a Subanen
/// word. The AI only explains; the workbook stays the source of every word.

// ---------------------------------------------------------------------------
// Levels
// ---------------------------------------------------------------------------

enum LearnerLevel {
  beginner('Beginner', 'Simple explanations, more hints, short questions.'),
  intermediate(
    'Intermediate',
    'More detail, practical examples, typed answers.',
  ),
  advanced('Advanced', 'Harder questions, less help, recall from memory.');

  const LearnerLevel(this.label, this.description);

  final String label;
  final String description;

  /// The name the Tutor bridge accepts.
  String get apiName => name;

  LearnerLevel get easier =>
      LearnerLevel.values[max(0, index - 1)];
  LearnerLevel get harder =>
      LearnerLevel.values[min(LearnerLevel.values.length - 1, index + 1)];
}

/// What a practice question tests: recognising a word you see, or recalling
/// a word from its meaning.
enum PracticeSkill { recognition, recall }

/// One answer the learner gave about one workbook word.
class AnswerRecord {
  const AnswerRecord({
    required this.english,
    required this.subanen,
    required this.correct,
    required this.skill,
    required this.answeredAt,
  });

  final String english;
  final String subanen;
  final bool correct;
  final PracticeSkill skill;
  final DateTime answeredAt;

  String get wordKey => workbookWordKey(english, subanen);
}

/// The key that identifies one workbook word across lessons and quizzes.
String workbookWordKey(String english, String subanen) =>
    '${_fold(english)}|${_fold(subanen)}';

/// Minimum answers before the level can move away from beginner.
const levelEvidenceMinimum = 8;

/// Answers considered when choosing a level (the most recent ones).
const levelEvidenceWindow = 30;

/// Recommends a level from the learner's real answers.
///
/// Finishing lessons alone never raises the level: only how well the learner
/// answers does. Few answers keep the learner a beginner. Advanced also needs
/// strong recall (typing words from memory) and at least two mastered topics.
LearnerLevel recommendLevel(
  List<AnswerRecord> answers, {
  int masteredTopics = 0,
}) {
  final recent = [...answers]
    ..sort((a, b) => b.answeredAt.compareTo(a.answeredAt));
  final window = recent.take(levelEvidenceWindow).toList();
  if (window.length < levelEvidenceMinimum) return LearnerLevel.beginner;
  final accuracy = _accuracy(window);
  final recall = [
    for (final answer in window)
      if (answer.skill == PracticeSkill.recall) answer,
  ];
  if (accuracy >= 0.85 &&
      recall.length >= 5 &&
      _accuracy(recall) >= 0.8 &&
      masteredTopics >= 2) {
    return LearnerLevel.advanced;
  }
  if (accuracy >= 0.65) return LearnerLevel.intermediate;
  return LearnerLevel.beginner;
}

double _accuracy(List<AnswerRecord> answers) => answers.isEmpty
    ? 0
    : answers.where((answer) => answer.correct).length / answers.length;

// ---------------------------------------------------------------------------
// Lessons and mastery
// ---------------------------------------------------------------------------

/// A lesson the Tutor can teach, with the workbook rows it teaches.
class TutorLessonRef {
  const TutorLessonRef({
    required this.moduleId,
    required this.moduleTitle,
    required this.lesson,
    required this.entries,
    this.isLastOpened = false,
  });

  final int moduleId;
  final String moduleTitle;
  final ModuleLesson lesson;

  /// Workbook rows with both an English and a Subanen form. Empty for a
  /// lesson that did not come from the workbook (a server lesson).
  final List<LocalVocabularyEntry> entries;

  /// The lesson the learner opened last in this module.
  final bool isLastOpened;

  int get lessonIndex => lesson.index;
  String get title => lesson.title;
  bool get completed => lesson.completed;
  String get key => '$moduleId:${lesson.index}';
}

/// How well one word is known.
class WordMastery {
  WordMastery(this.english, this.subanen);

  final String english;
  final String subanen;
  final List<AnswerRecord> _answers = [];

  int get attempts => _answers.length;
  int get correct => _answers.where((answer) => answer.correct).length;

  List<AnswerRecord> get _latestFirst =>
      [..._answers]..sort((a, b) => b.answeredAt.compareTo(a.answeredAt));

  /// Known: the last two answers were right.
  bool get mastered {
    final latest = _latestFirst;
    return latest.length >= 2 && latest[0].correct && latest[1].correct;
  }

  /// Needs review: the last answer was wrong, or two of the last three.
  bool get weak {
    final latest = _latestFirst.take(3).toList();
    if (latest.isEmpty) return false;
    if (!latest.first.correct) return true;
    return latest.where((answer) => !answer.correct).length >= 2;
  }

  double accuracyFor(PracticeSkill skill) {
    final matching = [
      for (final answer in _answers)
        if (answer.skill == skill) answer,
    ];
    return matching.isEmpty ? -1 : _accuracy(matching);
  }
}

enum MasteryStatus {
  notStarted('Not started'),
  learning('Learning'),
  needsReview('Needs review'),
  mastered('Mastered');

  const MasteryStatus(this.label);
  final String label;
}

/// How well the learner knows one lesson's topic.
class TopicMastery {
  TopicMastery({
    required this.lesson,
    required this.words,
    required this.bestCheckScore,
    required this.checkAttempts,
  });

  final TutorLessonRef lesson;
  final List<WordMastery> words;

  /// Best comprehension-check (lesson quiz) score, 0–100, or null.
  final int? bestCheckScore;
  final int checkAttempts;

  int get masteredWords => words.where((word) => word.mastered).length;
  List<WordMastery> get weakWords => [
    for (final word in words)
      if (word.weak) word,
  ];
  int get answered => words.fold(0, (sum, word) => sum + word.attempts);

  /// Share of the lesson's words that are mastered, 0–1.
  double get progress => words.isEmpty
      ? (lesson.completed ? 1 : 0)
      : masteredWords / words.length;

  double _skillAccuracy(PracticeSkill skill) {
    final answers = [
      for (final word in words)
        for (final answer in word._answers)
          if (answer.skill == skill) answer,
    ];
    return answers.isEmpty ? -1 : _accuracy(answers);
  }

  /// Accuracy on recognising words, 0–1, or -1 with no answers.
  double get recognitionAccuracy =>
      _skillAccuracy(PracticeSkill.recognition);

  /// Accuracy on recalling words, 0–1, or -1 with no answers.
  double get recallAccuracy => _skillAccuracy(PracticeSkill.recall);

  MasteryStatus get status {
    if (answered == 0 && !lesson.completed && !lesson.isLastOpened) {
      return MasteryStatus.notStarted;
    }
    if (weakWords.isNotEmpty) return MasteryStatus.needsReview;
    if (words.isNotEmpty &&
        masteredWords / words.length >= 0.8 &&
        (bestCheckScore ?? 0) >= 80) {
      return MasteryStatus.mastered;
    }
    if (words.isEmpty && lesson.completed && (bestCheckScore ?? 100) >= 80) {
      return MasteryStatus.mastered;
    }
    return MasteryStatus.learning;
  }
}

/// Reads per-word answers out of lesson quiz results. Workbook quiz
/// questions name the English meaning in quotes and their right choice is
/// the Subanen form (see `workbook_modules.dart`); other questions are
/// skipped.
List<AnswerRecord> answersFromLessonQuiz(QuizResult result) {
  final records = <AnswerRecord>[];
  final meaning = RegExp(r'"([^"]+)"\?\s*$');
  for (final question in result.questions) {
    final match = meaning.firstMatch(question.question);
    if (match == null) continue;
    if (question.correctAnswerIndex < 0 ||
        question.correctAnswerIndex >= question.choices.length) {
      continue;
    }
    records.add(
      AnswerRecord(
        english: match.group(1)!,
        subanen: question.choices[question.correctAnswerIndex],
        correct: question.selectedAnswerIndex == question.correctAnswerIndex,
        skill: PracticeSkill.recall,
        answeredAt: result.completedAt,
      ),
    );
  }
  return records;
}

/// Category prefix of Practice Mode results stored as vocabulary quiz
/// attempts. The skill is part of it so mastery can tell recognising from
/// recalling.
const practiceCategoryPrefix = 'Tutor practice';

String practiceCategory(String lessonTitle, PracticeSkill skill) =>
    '$practiceCategoryPrefix (${skill.name}): $lessonTitle';

/// Reads per-word answers out of stored vocabulary quiz attempts. Practice
/// Mode answers keep their skill; other vocabulary quizzes (multiple choice,
/// English → Subanen) count as recognition.
List<AnswerRecord> answersFromVocabularyAttempts(
  List<VocabularyQuizAttempt> attempts,
) {
  final records = <AnswerRecord>[];
  for (final attempt in attempts) {
    final skill = attempt.category.startsWith('$practiceCategoryPrefix (recall)')
        ? PracticeSkill.recall
        : PracticeSkill.recognition;
    for (final response in attempt.responses) {
      records.add(
        AnswerRecord(
          english: response.english,
          subanen: response.correctAnswer,
          correct: response.isCorrect,
          skill: skill,
          answeredAt: attempt.completedAt,
        ),
      );
    }
  }
  return records;
}

/// Builds the mastery of each lesson from all the learner's answers.
List<TopicMastery> buildTopicMastery({
  required List<TutorLessonRef> lessons,
  required List<AnswerRecord> answers,
  required Map<String, List<QuizResult>> checkResults,
}) {
  final byWord = <String, List<AnswerRecord>>{};
  for (final answer in answers) {
    byWord.putIfAbsent(answer.wordKey, () => []).add(answer);
  }
  return [
    for (final lesson in lessons)
      TopicMastery(
        lesson: lesson,
        words: [
          for (final entry in _distinctWords(lesson.entries))
            WordMastery(entry.english.trim(), entry.subanen.trim())
              .._answers.addAll(
                byWord[workbookWordKey(entry.english, entry.subanen)] ??
                    const [],
              ),
        ],
        bestCheckScore: (checkResults[lesson.key] ?? const [])
            .map((result) => result.score)
            .fold<int?>(null, (best, score) => best == null || score > best ? score : best),
        checkAttempts: (checkResults[lesson.key] ?? const []).length,
      ),
  ];
}

List<LocalVocabularyEntry> _distinctWords(List<LocalVocabularyEntry> entries) {
  final seen = <String>{};
  return [
    for (final entry in entries)
      if (entry.english.trim().isNotEmpty &&
          entry.subanen.trim().isNotEmpty &&
          seen.add(workbookWordKey(entry.english, entry.subanen)))
        entry,
  ];
}

// ---------------------------------------------------------------------------
// Recommendations
// ---------------------------------------------------------------------------

enum RecommendationKind {
  continueLesson,
  practiceRecall,
  reviewWords,
  retryCheck,
  startLesson,
  takeCheck,
  challenge,
}

/// One thing the Tutor suggests doing next, with the reason in plain words.
class TutorRecommendation {
  const TutorRecommendation({
    required this.kind,
    required this.title,
    required this.reason,
    required this.topic,
    this.words = const [],
  });

  final RecommendationKind kind;
  final String title;
  final String reason;
  final TopicMastery topic;

  /// The words to practise, for review recommendations.
  final List<WordMastery> words;

  /// Whether this opens Practice Mode (otherwise the Learning Room).
  bool get opensPractice =>
      kind == RecommendationKind.practiceRecall ||
      kind == RecommendationKind.reviewWords ||
      kind == RecommendationKind.challenge;

  PracticeSkill get practiceSkill => kind == RecommendationKind.practiceRecall
      ? PracticeSkill.recall
      : PracticeSkill.recognition;
}

/// What to study next, most useful first, based on real weaknesses.
///
/// A learner who recognises words but cannot recall them is sent to recall
/// practice for those words rather than through the whole lesson again.
List<TutorRecommendation> recommendNext(List<TopicMastery> topics) {
  final result = <TutorRecommendation>[];

  for (final topic in topics) {
    if (topic.lesson.isLastOpened &&
        !topic.lesson.completed &&
        topic.answered == 0) {
      result.add(
        TutorRecommendation(
          kind: RecommendationKind.continueLesson,
          title: 'Continue "${topic.lesson.title}"',
          reason: 'You started this lesson but have not finished it yet.',
          topic: topic,
        ),
      );
    }
  }

  for (final topic in topics) {
    final weak = topic.weakWords;
    if (weak.isEmpty) continue;
    final recognition = topic.recognitionAccuracy;
    final recall = topic.recallAccuracy;
    final recallGap = recognition >= 0.7 && recall >= 0 && recall < 0.6;
    result.add(
      TutorRecommendation(
        kind: recallGap
            ? RecommendationKind.practiceRecall
            : RecommendationKind.reviewWords,
        title: recallGap
            ? 'Recall practice: ${topic.lesson.title}'
            : 'Review ${weak.length} ${weak.length == 1 ? 'word' : 'words'}: '
                  '${topic.lesson.title}',
        reason: recallGap
            ? 'You recognise these words when you see them, but find it hard '
                  'to remember them yourself. Practise typing them from their '
                  'meaning.'
            : 'You had trouble with ${_wordList(weak)} recently. A short '
                  'review of just these words will help.',
        topic: topic,
        words: weak,
      ),
    );
  }

  for (final topic in topics) {
    final best = topic.bestCheckScore;
    if (topic.lesson.completed &&
        best != null &&
        best < 70 &&
        topic.weakWords.isEmpty) {
      result.add(
        TutorRecommendation(
          kind: RecommendationKind.retryCheck,
          title: 'Retry the check: ${topic.lesson.title}',
          reason: 'Your best check score is $best%. Try again to reach 70% or '
              'more.',
          topic: topic,
        ),
      );
    }
  }

  for (final topic in topics) {
    if (topic.lesson.completed || topic.lesson.isLastOpened) continue;
    if (topic.status != MasteryStatus.notStarted) continue;
    result.add(
      TutorRecommendation(
        kind: RecommendationKind.startLesson,
        title: 'Start "${topic.lesson.title}"',
        reason: 'This is the next lesson in ${topic.lesson.moduleTitle}.',
        topic: topic,
      ),
    );
    break;
  }

  if (result.isEmpty) {
    final unchecked = topics.where(
      (topic) => topic.lesson.completed && topic.checkAttempts == 0,
    );
    if (unchecked.isNotEmpty) {
      final topic = unchecked.first;
      result.add(
        TutorRecommendation(
          kind: RecommendationKind.takeCheck,
          title: 'Take the check: ${topic.lesson.title}',
          reason: 'You finished this lesson. The check shows what you '
              'remember.',
          topic: topic,
        ),
      );
    } else if (topics.isNotEmpty) {
      final topic = topics.firstWhere(
        (topic) => topic.status != MasteryStatus.mastered,
        orElse: () => topics.first,
      );
      result.add(
        TutorRecommendation(
          kind: RecommendationKind.challenge,
          title: 'Challenge practice: ${topic.lesson.title}',
          reason: 'You are doing well. Recall practice keeps the words fresh.',
          topic: topic,
        ),
      );
    }
  }
  return result;
}

String _wordList(List<WordMastery> words) {
  final names = [for (final word in words.take(3)) '"${word.english}"'];
  if (words.length > 3) names.add('${words.length - 3} more');
  if (names.length == 1) return names.single;
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

// ---------------------------------------------------------------------------
// Practice questions
// ---------------------------------------------------------------------------

enum PracticeQuestionType {
  multipleChoice('Multiple choice', PracticeSkill.recognition),
  meaningChoice('Multiple choice', PracticeSkill.recognition),
  trueFalse('True or false', PracticeSkill.recognition),
  identification('Identification', PracticeSkill.recall),
  fillInTheBlank('Fill in the blank', PracticeSkill.recall),
  shortAnswer('Short answer', PracticeSkill.recognition);

  const PracticeQuestionType(this.label, this.skill);
  final String label;
  final PracticeSkill skill;

  bool get isTyped =>
      this == identification || this == fillInTheBlank || this == shortAnswer;
}

/// One practice question. [acceptedAnswers] and [correctChoice] stay inside
/// the app: the screen shows only [prompt] and [choices] until the learner
/// submits.
class PracticeQuestion {
  const PracticeQuestion({
    required this.type,
    required this.prompt,
    required this.entry,
    this.choices = const [],
    this.correctChoice,
    this.acceptedAnswers = const [],
    this.blankedForm,
    this.statementIsTrue,
  });

  final PracticeQuestionType type;
  final String prompt;
  final LocalVocabularyEntry entry;
  final List<String> choices;
  final int? correctChoice;
  final List<String> acceptedAnswers;

  /// For fill in the blank: the Subanen form with letters hidden.
  final String? blankedForm;

  /// For true or false: whether the statement is true.
  final bool? statementIsTrue;

  String get english => entry.english.trim();
  String get subanen => entry.subanen.trim();

  /// The answer to show after submitting.
  String get answerText => switch (type) {
    PracticeQuestionType.multipleChoice ||
    PracticeQuestionType.meaningChoice => choices[correctChoice!],
    PracticeQuestionType.trueFalse => statementIsTrue! ? 'True' : 'False',
    PracticeQuestionType.shortAnswer => english,
    _ => subanen,
  };

  /// Why the answer is what it is, citing the workbook row.
  String get explanation {
    final status = entry.reviewStatus.trim().isEmpty
        ? 'pending review'
        : entry.reviewStatus.trim().toLowerCase();
    final row = entry.sourceRow > 0 ? ' (row ${entry.sourceRow}, $status)' : ' ($status)';
    return 'The workbook gives "$subanen" for "$english"$row.';
  }

  /// A hint that helps without giving the answer away.
  String hint() {
    switch (type) {
      case PracticeQuestionType.multipleChoice:
      case PracticeQuestionType.meaningChoice:
        final wrong = [
          for (var i = 0; i < choices.length; i++)
            if (i != correctChoice) choices[i],
        ];
        return wrong.isEmpty
            ? 'Read each choice out loud.'
            : 'It is not "${wrong.first}".';
      case PracticeQuestionType.trueFalse:
        final cebuano = entry.bisaya.trim();
        return cebuano.isNotEmpty
            ? 'In Cebuano, "$english" is "$cebuano". Think of the Subanen word '
                  'you learned for it.'
            : 'Think of the lesson "${entry.category}". Which word did it '
                  'teach for "$english"?';
      case PracticeQuestionType.shortAnswer:
        final words = english.split(RegExp(r'\s+')).length;
        return 'The meaning starts with "${english.characters.first}" and '
            'has $words ${words == 1 ? 'word' : 'words'}.';
      case PracticeQuestionType.identification:
      case PracticeQuestionType.fillInTheBlank:
        final letters = subanen.replaceAll(RegExp(r'\s'), '').length;
        return 'It starts with "${subanen.characters.first}" and has $letters '
            'letters.';
    }
  }
}

extension on String {
  // A light stand-in for package:characters, enough for hints.
  List<String> get characters => split('');
}

/// How a practice round is set up at each level.
class PracticePlan {
  const PracticePlan({
    required this.questionCount,
    required this.types,
    required this.hintLimit,
  });

  final int questionCount;
  final List<PracticeQuestionType> types;

  /// Hints per round; null means as many as the learner wants.
  final int? hintLimit;

  static PracticePlan forLevel(LearnerLevel level, {PracticeSkill? focus}) {
    if (focus == PracticeSkill.recall) {
      return PracticePlan(
        questionCount: level == LearnerLevel.beginner ? 5 : 6,
        types: const [
          PracticeQuestionType.fillInTheBlank,
          PracticeQuestionType.identification,
        ],
        hintLimit: level == LearnerLevel.advanced ? 1 : null,
      );
    }
    return switch (level) {
      LearnerLevel.beginner => const PracticePlan(
        questionCount: 5,
        types: [
          PracticeQuestionType.multipleChoice,
          PracticeQuestionType.meaningChoice,
          PracticeQuestionType.trueFalse,
        ],
        hintLimit: null,
      ),
      LearnerLevel.intermediate => const PracticePlan(
        questionCount: 6,
        types: [
          PracticeQuestionType.multipleChoice,
          PracticeQuestionType.trueFalse,
          PracticeQuestionType.shortAnswer,
          PracticeQuestionType.fillInTheBlank,
        ],
        hintLimit: 3,
      ),
      LearnerLevel.advanced => const PracticePlan(
        questionCount: 8,
        types: [
          PracticeQuestionType.identification,
          PracticeQuestionType.fillInTheBlank,
          PracticeQuestionType.shortAnswer,
          PracticeQuestionType.multipleChoice,
        ],
        hintLimit: 1,
      ),
    };
  }
}

/// Builds a practice round from workbook rows only.
///
/// [words] are the rows to practise; [distractorPool] supplies wrong
/// choices (other rows of the module). Weak words in [focusWords] come
/// first. Returns fewer questions when there are fewer words, and none when
/// there are no usable words.
List<PracticeQuestion> buildPracticeRound({
  required List<LocalVocabularyEntry> words,
  required List<LocalVocabularyEntry> distractorPool,
  required PracticePlan plan,
  Set<String> focusWords = const {},
  Random? random,
}) {
  final rng = random ?? Random();
  final usable = _distinctWords(words);
  if (usable.isEmpty) return const [];
  final pool = _distinctWords([...words, ...distractorPool]);

  final focused = [
    for (final entry in usable)
      if (focusWords.contains(workbookWordKey(entry.english, entry.subanen)))
        entry,
  ]..shuffle(rng);
  final others = [
    for (final entry in usable)
      if (!focusWords.contains(workbookWordKey(entry.english, entry.subanen)))
        entry,
  ]..shuffle(rng);
  final order = [...focused, ...others];

  final questions = <PracticeQuestion>[];
  for (var i = 0; questions.length < plan.questionCount; i++) {
    // Repeat words only when the lesson has fewer words than questions, and
    // never more than twice.
    if (i >= order.length * 2) break;
    final entry = order[i % order.length];
    final type = plan.types[questions.length % plan.types.length];
    final question = _question(type, entry, pool, rng);
    if (question != null) questions.add(question);
  }
  return questions;
}

PracticeQuestion? _question(
  PracticeQuestionType type,
  LocalVocabularyEntry entry,
  List<LocalVocabularyEntry> pool,
  Random rng,
) {
  final english = entry.english.trim();
  final subanen = entry.subanen.trim();
  final others = [
    for (final other in pool)
      if (_fold(other.subanen) != _fold(subanen) &&
          _fold(other.english) != _fold(english))
        other,
  ]..shuffle(rng);

  switch (type) {
    case PracticeQuestionType.multipleChoice:
      final wrong = _distinctValues(others.map((e) => e.subanen.trim()), 3);
      if (wrong.isEmpty) return _question(PracticeQuestionType.identification, entry, pool, rng);
      final choices = [...wrong]..insert(rng.nextInt(wrong.length + 1), subanen);
      return PracticeQuestion(
        type: type,
        prompt: 'Which Subanen form does the workbook give for "$english"?',
        entry: entry,
        choices: choices,
        correctChoice: choices.indexOf(subanen),
      );
    case PracticeQuestionType.meaningChoice:
      final wrong = _distinctValues(others.map((e) => e.english.trim()), 3);
      if (wrong.isEmpty) return _question(PracticeQuestionType.shortAnswer, entry, pool, rng);
      final choices = [...wrong]..insert(rng.nextInt(wrong.length + 1), english);
      return PracticeQuestion(
        type: type,
        prompt: 'What does "$subanen" mean?',
        entry: entry,
        choices: choices,
        correctChoice: choices.indexOf(english),
      );
    case PracticeQuestionType.trueFalse:
      final isTrue = others.isEmpty || rng.nextBool();
      final shown = isTrue ? english : others.first.english.trim();
      return PracticeQuestion(
        type: type,
        prompt: 'True or false: in the workbook, "$subanen" means "$shown".',
        entry: entry,
        choices: const ['True', 'False'],
        correctChoice: isTrue ? 0 : 1,
        statementIsTrue: isTrue,
      );
    case PracticeQuestionType.identification:
      return PracticeQuestion(
        type: type,
        prompt: 'Type the Subanen form the workbook gives for "$english".',
        entry: entry,
        acceptedAnswers: subanenForms(entry),
      );
    case PracticeQuestionType.fillInTheBlank:
      return PracticeQuestion(
        type: type,
        prompt: 'Fill in the missing letters of the Subanen form for '
            '"$english".',
        entry: entry,
        acceptedAnswers: subanenForms(entry),
        blankedForm: blankLetters(subanen),
      );
    case PracticeQuestionType.shortAnswer:
      return PracticeQuestion(
        type: type,
        prompt: 'In English, what does "$subanen" mean?',
        entry: entry,
        acceptedAnswers: englishMeanings(entry),
      );
  }
}

List<String> _distinctValues(Iterable<String> values, int limit) {
  final seen = <String>{};
  return [
    for (final value in values)
      if (value.isNotEmpty && seen.add(_fold(value))) value,
  ].take(limit).toList();
}

/// Hides about half of the letters of [word], always keeping the first
/// letter, spaces and punctuation. Deterministic: every second letter after
/// the first is hidden.
String blankLetters(String word) {
  final buffer = StringBuffer();
  var letter = 0;
  for (final char in word.split('')) {
    if (RegExp(r"[A-Za-zÀ-ÿ]").hasMatch(char)) {
      buffer.write(letter == 0 || letter.isEven ? char : '_');
      letter++;
    } else {
      buffer.write(char);
    }
  }
  return buffer.toString();
}

/// The Subanen form and its alternate forms from the workbook.
List<String> subanenForms(LocalVocabularyEntry entry) => {
  entry.subanen.trim(),
  for (final form in entry.alternateForms.split(RegExp(r'[,;/]')))
    if (form.trim().isNotEmpty) form.trim(),
}.toList();

/// The English meaning, and each of its parts when the workbook lists
/// several ("mother; mom").
List<String> englishMeanings(LocalVocabularyEntry entry) {
  final english = entry.english.trim();
  return {
    english,
    for (final part in english.split(RegExp(r'[,;/]')))
      if (part.trim().isNotEmpty) part.trim(),
  }.toList();
}

// ---------------------------------------------------------------------------
// Answer checking
// ---------------------------------------------------------------------------

enum AnswerVerdict { correct, almost, incorrect }

/// The result of checking one answer.
class AnswerCheck {
  const AnswerCheck(this.verdict, this.message);

  final AnswerVerdict verdict;
  final String message;

  /// "Almost" (one letter off) counts as right, with a spelling note.
  bool get isCorrect => verdict != AnswerVerdict.incorrect;
}

/// Checks an answer without the AI. Choices are compared by index; typed
/// answers ignore case, extra spaces, punctuation and accents, accept the
/// workbook's alternate forms, and allow one wrong letter in words of five
/// letters or more (reported as "almost").
AnswerCheck checkPracticeAnswer(
  PracticeQuestion question, {
  int? choice,
  String? typed,
}) {
  if (!question.type.isTyped) {
    final correct = choice != null && choice == question.correctChoice;
    return AnswerCheck(
      correct ? AnswerVerdict.correct : AnswerVerdict.incorrect,
      correct
          ? 'Correct! ${question.explanation}'
          : 'Not quite. The answer is "${question.answerText}". '
                '${question.explanation}',
    );
  }
  final given = _fold(typed ?? '');
  if (given.isEmpty) {
    return AnswerCheck(
      AnswerVerdict.incorrect,
      'No answer given. The answer is "${question.answerText}". '
      '${question.explanation}',
    );
  }
  final accepted = [
    for (final answer in question.acceptedAnswers) _fold(answer),
    if (question.type == PracticeQuestionType.shortAnswer)
      for (final answer in question.acceptedAnswers) _withoutArticle(_fold(answer)),
  ];
  final givenForms = {
    given,
    if (question.type == PracticeQuestionType.shortAnswer) _withoutArticle(given),
  };
  if (accepted.any(givenForms.contains)) {
    return AnswerCheck(
      AnswerVerdict.correct,
      'Correct! ${question.explanation}',
    );
  }
  for (final answer in accepted) {
    if (answer.length >= 5 && _withinOneEdit(given, answer)) {
      return AnswerCheck(
        AnswerVerdict.almost,
        'Almost! Check the spelling: "${question.answerText}". '
        '${question.explanation}',
      );
    }
  }
  return AnswerCheck(
    AnswerVerdict.incorrect,
    'Not quite. The answer is "${question.answerText}". '
    '${question.explanation}',
  );
}

String _withoutArticle(String text) =>
    text.replaceFirst(RegExp(r'^(to|a|an|the)\s+'), '');

const _accents = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a',
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
  'ñ': 'n',
};

/// Lowercase, accents removed, punctuation dropped, spaces collapsed.
String _fold(String text) {
  final lower = text.toLowerCase().trim();
  final buffer = StringBuffer();
  for (final char in lower.split('')) {
    buffer.write(_accents[char] ?? char);
  }
  return buffer
      .toString()
      .replaceAll(RegExp(r'''[.,!?;:"'“”‘’()\[\]]'''), '')
      .replaceAll(RegExp(r'[\s-]+'), ' ')
      .trim();
}

bool _withinOneEdit(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0, j = 0, edits = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      i++;
      j++;
      continue;
    }
    if (++edits > 1) return false;
    if (a.length > b.length) {
      i++;
    } else if (a.length < b.length) {
      j++;
    } else {
      i++;
      j++;
    }
  }
  edits += (a.length - i) + (b.length - j);
  return edits <= 1;
}

/// Turns checked practice answers into the stored attempt responses, one
/// list per skill (see [practiceCategory]).
Map<PracticeSkill, List<VocabularyQuizResponse>> practiceResponses(
  List<PracticeQuestion> questions,
  List<AnswerCheck> checks,
) {
  final result = <PracticeSkill, List<VocabularyQuizResponse>>{};
  for (var i = 0; i < questions.length && i < checks.length; i++) {
    final question = questions[i];
    result
        .putIfAbsent(question.type.skill, () => [])
        .add(
          VocabularyQuizResponse(
            english: question.english,
            // A right answer is stored as the workbook form, so
            // `isCorrect` (selected == correct) reads it back as right.
            selectedAnswer: checks[i].isCorrect ? question.subanen : '(missed)',
            correctAnswer: question.subanen,
          ),
        );
  }
  return result;
}

// ---------------------------------------------------------------------------
// Lesson plan (Learning Room)
// ---------------------------------------------------------------------------

/// The sections the Learning Room teaches, in order.
enum LessonSection {
  introduction('Introduction', 'introduction'),
  explanation('Explanation', 'explanation'),
  examples('Examples', 'examples'),
  guided('Guided practice', 'guided'),
  summary('Summary', 'summary'),
  check('Comprehension check', 'feedback');

  const LessonSection(this.label, this.tutorStep);
  final String label;

  /// The Learning Room step sent to the Tutor for this section.
  final String tutorStep;
}

/// What the learner should take away from [lesson], built from its words.
List<String> lessonObjectives(TutorLessonRef lesson) {
  final words = _distinctWords(lesson.entries);
  if (words.isEmpty) {
    return [
      'Read and understand "${lesson.title}".',
      'Answer the comprehension check.',
    ];
  }
  final meanings = [for (final word in words.take(4)) '"${word.english.trim()}"'];
  final more = words.length > 4 ? ' and ${words.length - 4} more' : '';
  return [
    'Recognise the Subanen words for ${meanings.join(', ')}$more.',
    'Say each word out loud and remember its meaning.',
    'Know when to use each word.',
    'Show what you learned in the comprehension check.',
  ];
}
