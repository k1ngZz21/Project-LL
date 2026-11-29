import '../../core/workbook_modules.dart';
import '../auth/auth_models.dart';
import '../content/content_gateway.dart';
import '../content/local_vocabulary.dart';
import 'learning_engine.dart';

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
  });

  final List<TutorLessonRef> lessons;
  final List<TopicMastery> topics;
  final List<AnswerRecord> answers;

  /// The level the learner's own answers point to.
  final LearnerLevel recommendedLevel;
  final List<TutorRecommendation> recommendations;

  /// Workbook rows of each module (distractors for practice), by module ID.
  final Map<int, List<LocalVocabularyEntry>> moduleEntries;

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
  TutorLearningService({required this.auth, this.dictionary});

  final AuthGateway auth;
  final DictionaryGateway? dictionary;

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
    var vocabularyAttempts = const <VocabularyQuizAttempt>[];
    if (dictionary != null) {
      final catalog = await dictionary.localVocabulary();
      vocabulary = [...catalog.vocabulary, ...catalog.starterList];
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
        final entries = workbookLessonEntries(
          vocabulary,
          moduleTitle: module.title,
          lessonTitle: lesson.title,
        );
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
