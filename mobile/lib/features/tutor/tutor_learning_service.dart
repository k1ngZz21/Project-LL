import '../../core/workbook_modules.dart';
import '../auth/auth_models.dart';
import '../content/content_gateway.dart';
import '../content/local_vocabulary.dart';
import 'learning_engine.dart';
import 'tutor_state.dart';

/// Everything the AI Tutor's home, Learning Room and Practice Mode show,
/// read from the device database in one go.
class TutorLearningSnapshot {
  TutorLearningSnapshot({
    required this.lessons,
    required this.topics,
    required this.answers,
    required this.recommendedLevel,
    required this.recommendations,
    required this.moduleEntries,
    this.state = TutorProgressState.empty,
  });

  final List<TutorLessonRef> lessons;
  final List<TopicMastery> topics;
  final List<AnswerRecord> answers;

  /// The level the learner's own answers point to.
  final LearnerLevel recommendedLevel;
  final List<TutorRecommendation> recommendations;

  /// Workbook rows of each module (distractors for practice), by module ID.
  final Map<int, List<LocalVocabularyEntry>> moduleEntries;

  /// The saved level choice and lesson positions.
  final TutorProgressState state;

  /// The level used by the Tutor: the learner's choice, else their results.
  LearnerLevel get level => state.chosenLevel ?? recommendedLevel;

  /// The unfinished lesson the learner was in last, with where they were.
  ({TutorLessonRef lesson, LessonPosition position})? get resume {
    final key = state.currentLessonKey;
    if (key == null) return null;
    final position = state.positionOf(key);
    for (final lesson in lessons) {
      if (lesson.key == key && position != null && !lesson.completed) {
        return (lesson: lesson, position: position);
      }
    }
    return null;
  }

  TopicMastery? topicFor(TutorLessonRef lesson) {
    for (final topic in topics) {
      if (topic.lesson.key == lesson.key) return topic;
    }
    return null;
  }

  int get completedLessons => lessons.where((l) => l.completed).length;
  int get masteredTopics =>
      topics.where((t) => t.status == MasteryStatus.mastered).length;
  int get topicsToReview =>
      topics.where((t) => t.status == MasteryStatus.needsReview).length;

  /// Words answered right in their latest two answers.
  int get wordsLearned =>
      topics.fold(0, (sum, topic) => sum + topic.masteredWords);

  TutorRecommendation? get next =>
      recommendations.isEmpty ? null : recommendations.first;
}

/// Reads and saves the Tutor's learning data through the app's existing
/// gateways, so lessons, checks and progress stay in SQLite and work
/// offline. Nothing here needs the AI Tutor or the network.
class TutorLearningService {
  TutorLearningService({
    required this.auth,
    this.dictionary,
    TutorStateStore? stateStore,
  }) : stateStore =
           stateStore ?? (auth is TutorStateStore ? auth as TutorStateStore : null);

  final AuthGateway auth;
  final DictionaryGateway? dictionary;

  /// Where the level choice and lesson positions are kept; null keeps them
  /// for this session only.
  final TutorStateStore? stateStore;

  TutorProgressState _sessionState = TutorProgressState.empty;

  Future<TutorProgressState> readState() async {
    final store = stateStore;
    if (store == null) return _sessionState;
    try {
      return _sessionState = await store.readTutorState();
    } on Object {
      // A broken saved state must not stop the learner from studying.
      return _sessionState;
    }
  }

  Future<void> _write(TutorProgressState state) async {
    _sessionState = state;
    await stateStore?.saveTutorState(state);
  }

  /// Saves the level the learner chose (null: follow their results).
  Future<void> saveLevel(LearnerLevel? level) async =>
      _write((await readState()).withLevel(level));

  /// Saves the section the learner is on in [lesson], and that it was seen.
  Future<void> savePosition(
    TutorLessonRef lesson,
    int section,
    Set<int> reached,
  ) async => _write(
    (await readState()).withPosition(
      lesson.key,
      LessonPosition(
        section: section,
        reached: {...reached, section},
        updatedAt: DateTime.now().toUtc(),
      ),
    ),
  );

  /// Forgets the position of a finished lesson.
  Future<void> finishLesson(TutorLessonRef lesson) async =>
      _write((await readState()).withoutLesson(lesson.key));

  Future<TutorLearningSnapshot> load() async {
    final summaries = await auth.fetchModules();
    final modules = <LearningModule>[];
    // The list may leave out lesson details (quizzes), so each module is
    // read in full.
    for (final summary in summaries) {
      modules.add(await auth.fetchModule(summary.id));
    }

    final dictionary = this.dictionary;
    var vocabulary = const <LocalVocabularyEntry>[];
    var stillNeeded = const <LocalVocabularyEntry>[];
    var vocabularyAttempts = const <VocabularyQuizAttempt>[];
    if (dictionary != null) {
      final catalog = await dictionary.localVocabulary();
      vocabulary = [...catalog.vocabulary, ...catalog.starterList];
      stillNeeded = catalog.stillNeeded;
      vocabularyAttempts = await dictionary.fetchVocabularyQuizAttempts();
    }

    final lessons = <TutorLessonRef>[];
    final moduleEntries = <int, List<LocalVocabularyEntry>>{};
    final checks = <String, List<QuizResult>>{};
    final answers = <AnswerRecord>[
      ...answersFromVocabularyAttempts(vocabularyAttempts),
    ];
    for (final module in modules) {
      final all = <LocalVocabularyEntry>[];
      for (final lesson in module.lessons) {
        // The Tutor drills Subanen forms, so rows still waiting for one
        // ("Words still needed" lessons) give it no words.
        final entries = workbookLessonEntries(
          vocabulary,
          moduleTitle: module.title,
          lessonTitle: lesson.title,
          stillNeeded: stillNeeded,
        ).where((entry) => !entry.needsSubanenForm).toList();
        all.addAll(entries);
        final ref = TutorLessonRef(
          moduleId: module.id,
          moduleTitle: module.title,
          lesson: lesson,
          entries: entries,
          isLastOpened: module.lastLessonIndex == lesson.index,
        );
        lessons.add(ref);
        // Taking the check marks the lesson completed, so only completed
        // lessons can have check results.
        if (lesson.completed && lesson.quiz.isNotEmpty) {
          final results = await auth.fetchLessonQuizAttempts(
            module.id,
            lesson.index,
          );
          checks[ref.key] = results;
          for (final result in results) {
            answers.addAll(answersFromLessonQuiz(result));
          }
        }
      }
      moduleEntries[module.id] = all;
    }

    final state = await readState();
    final topics = buildTopicMastery(
      lessons: lessons,
      answers: answers,
      checkResults: checks,
    );
    final mastered = topics
        .where((topic) => topic.status == MasteryStatus.mastered)
        .length;
    return TutorLearningSnapshot(
      lessons: lessons,
      topics: topics,
      answers: answers,
      recommendedLevel: recommendLevel(answers, masteredTopics: mastered),
      recommendations: recommendNext(topics),
      moduleEntries: moduleEntries,
      state: state,
    );
  }

  /// Saves a Practice Mode round locally, one attempt per skill, so mastery
  /// can tell recognising words from recalling them.
  Future<void> savePractice(
    TutorLessonRef lesson,
    List<PracticeQuestion> questions,
    List<AnswerCheck> checks,
  ) async {
    final dictionary = this.dictionary;
    if (dictionary == null) return;
    final bySkill = practiceResponses(questions, checks);
    for (final MapEntry(key: skill, value: responses) in bySkill.entries) {
      if (responses.isEmpty) continue;
      await dictionary.saveVocabularyQuizAttempt(
        category: practiceCategory(lesson.title, skill),
        responses: responses,
      );
    }
  }
}
