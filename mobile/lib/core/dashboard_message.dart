/// What the dashboard knows about a learner's recent learning, read from the
/// device database. Every field is optional so a partial read still yields a
/// sensible message.
class LearnerActivity {
  const LearnerActivity({
    this.accountCreatedAt,
    this.previousActiveAt,
    this.completedLessons = 0,
    this.lessonsCompletedToday = 0,
    this.startedLessons = 0,
    this.streak = 0,
    this.lastLessonCompletedAt,
    this.lastQuizScore,
    this.lastQuizAt,
    this.lastQuizTopic,
    this.lastShownMessageId,
    this.sessionMessageId,
  });

  final DateTime? accountCreatedAt;

  /// The learner's last activity before the current app session started.
  final DateTime? previousActiveAt;
  final int completedLessons;
  final int lessonsCompletedToday;

  /// Lessons opened at least once (`learning_progress` rows with a lesson).
  final int startedLessons;
  final int streak;
  final DateTime? lastLessonCompletedAt;

  /// Score (0–100) of the most recent lesson or vocabulary quiz.
  final int? lastQuizScore;
  final DateTime? lastQuizAt;

  /// Lesson or category of the most recent quiz, when known.
  final String? lastQuizTopic;

  /// The message shown in an earlier app session, so it is not repeated.
  final String? lastShownMessageId;

  /// The message already shown in this app session, kept while it still fits
  /// so the greeting does not change on every visit to Home.
  final String? sessionMessageId;

  bool get hasLearningActivity =>
      completedLessons > 0 || startedLessons > 0 || lastQuizAt != null;
}

enum DashboardMessageKind {
  newUser,
  milestone,
  lowQuiz,
  completedLesson,
  inactive,
  activeLearner,
  returning,
  fallback,
}

class DashboardMessage {
  const DashboardMessage({
    required this.id,
    required this.kind,
    required this.eyebrow,
    required this.headline,
    required this.body,
    this.bodyTemplate,
    this.args = const {},
  });

  /// `<kind>.<variant>`, stored to avoid repeating the same wording.
  final String id;
  final DashboardMessageKind kind;
  final String eyebrow;
  final String headline;
  final String body;

  /// [body] with `{placeholders}` instead of values, for translation (see
  /// `core/localization`). Null when [body] has no values in it.
  final String? bodyTemplate;

  /// The values for [bodyTemplate].
  final Map<String, Object?> args;

  /// Shown while activity is loading or when it cannot be read. It makes no
  /// claim about the learner's history.
  static const fallback = DashboardMessage(
    id: 'fallback.0',
    kind: DashboardMessageKind.fallback,
    eyebrow: 'WELCOME',
    headline: 'Ready for today’s lesson?',
    body: 'Build your Subanen language and culture skills, one step at a time.',
  );
}

/// Learners away this long get the "it's been a while" message.
const inactiveAfter = Duration(days: 7);

/// A quiz below this score is a cue to review the topic.
const lowQuizScore = 60;

/// Quiz and lesson results older than this are not mentioned.
const _recentWindow = Duration(days: 2);

/// Lesson counts that count as a milestone (matching the badges and beyond).
const _lessonMilestones = [1, 5, 10, 25, 50, 100];

typedef _Wording = (String headline, String body);

const _variants = <DashboardMessageKind, (String, List<_Wording>)>{
  DashboardMessageKind.newUser: (
    'WELCOME',
    [
      (
        'Welcome to LearnLite!',
        'Start your learning journey today with your first lesson.',
      ),
      (
        'Your learning journey starts here',
        'Open a lesson to begin learning Subanen language and culture.',
      ),
    ],
  ),
  DashboardMessageKind.milestone: (
    'MILESTONE',
    [
      ('Congratulations!', 'You’ve reached another learning milestone.'),
      ('A new milestone!', 'Your steady practice is paying off. Keep going.'),
    ],
  ),
  DashboardMessageKind.lowQuiz: (
    'KEEP PRACTICING',
    [
      (
        'Keep practicing!',
        'Review this topic to strengthen your understanding.',
      ),
      (
        'Practice makes progress',
        'Another look at this topic will help it stick.',
      ),
    ],
  ),
  DashboardMessageKind.completedLesson: (
    'GREAT WORK',
    [
      (
        'Great work!',
        'You completed your previous lesson. Ready for the next one?',
      ),
      (
        'Nicely done!',
        'Your last lesson is complete. Keep the momentum going.',
      ),
    ],
  ),
  DashboardMessageKind.inactive: (
    'WELCOME BACK',
    [
      ('It’s been a while!', 'Let’s continue learning at your own pace.'),
      (
        'Good to see you again',
        'Pick up where you left off, one lesson at a time.',
      ),
    ],
  ),
  DashboardMessageKind.activeLearner: (
    'ON A ROLL',
    [
      ('You’re making excellent progress', 'Keep it up!'),
      (
        'Your streak is growing',
        'Learning a little every day adds up. Keep it going.',
      ),
    ],
  ),
  DashboardMessageKind.returning: (
    'WELCOME BACK',
    [
      ('Welcome back!', 'Ready to continue where you left off?'),
      (
        'Ready for today’s lesson?',
        'Build your Subanen language and culture skills, one step at a time.',
      ),
      ('Let’s keep learning', 'Your next lesson is waiting for you.'),
    ],
  ),
};

/// Picks the dashboard message that fits [activity] at [now].
///
/// Order: brand-new learners, then events from today or this session
/// (milestone, low quiz, completed lesson), then long absences, then
/// streaks, then a general welcome back. Only completed activity is
/// praised, and a low quiz is mentioned only while it is the latest result.
DashboardMessage selectDashboardMessage(
  LearnerActivity activity, {
  required DateTime now,
}) {
  final kind = _kindFor(activity, now);
  return _wordingFor(kind, activity);
}

DashboardMessageKind _kindFor(LearnerActivity activity, DateTime now) {
  if (!activity.hasLearningActivity) return DashboardMessageKind.newUser;

  if (_reachedMilestoneToday(activity)) return DashboardMessageKind.milestone;

  final quizAt = activity.lastQuizAt;
  final quizScore = activity.lastQuizScore;
  final lessonAt = activity.lastLessonCompletedAt;
  if (quizAt != null &&
      quizScore != null &&
      quizScore < lowQuizScore &&
      now.difference(quizAt) <= _recentWindow &&
      // A lesson finished after the quiz is newer news. Submitting a quiz
      // records the lesson within the same moment, hence the margin.
      (lessonAt == null ||
          !lessonAt.isAfter(quizAt.add(const Duration(minutes: 1))))) {
    return DashboardMessageKind.lowQuiz;
  }

  final previous = activity.previousActiveAt;
  if (lessonAt != null &&
      now.difference(lessonAt) <= _recentWindow &&
      (previous == null ||
          lessonAt.isAfter(previous) ||
          activity.lessonsCompletedToday > 0)) {
    return DashboardMessageKind.completedLesson;
  }

  if (previous != null && now.difference(previous) >= inactiveAfter) {
    return DashboardMessageKind.inactive;
  }

  if (activity.streak >= 3) return DashboardMessageKind.activeLearner;

  return DashboardMessageKind.returning;
}

bool _reachedMilestoneToday(LearnerActivity activity) {
  final today = activity.lessonsCompletedToday;
  if (today <= 0) return false;
  final before = activity.completedLessons - today;
  final lessonMilestone = _lessonMilestones.any(
    (milestone) => before < milestone && activity.completedLessons >= milestone,
  );
  // A streak of 7, 14, 21… days counts when today's lesson completed it.
  final streakMilestone = activity.streak >= 7 && activity.streak % 7 == 0;
  return lessonMilestone || streakMilestone;
}

DashboardMessage _wordingFor(
  DashboardMessageKind kind,
  LearnerActivity activity,
) {
  final (eyebrow, wordings) = _variants[kind]!;
  final prefix = '${kind.name}.';

  int variant;
  final session = activity.sessionMessageId;
  final last = activity.lastShownMessageId;
  if (session != null && session.startsWith(prefix)) {
    // Same situation as earlier in this session: keep the same words.
    variant = int.tryParse(session.substring(prefix.length)) ?? 0;
  } else if (last != null && last.startsWith(prefix)) {
    // Same situation as last session: move on to the next wording.
    final previous = int.tryParse(last.substring(prefix.length)) ?? -1;
    variant = previous + 1;
  } else {
    variant = 0;
  }
  variant %= wordings.length;
  if (variant < 0) variant = 0;

  var (headline, body) = wordings[variant];
  String? bodyTemplate;
  final topic = activity.lastQuizTopic?.trim() ?? '';
  if (kind == DashboardMessageKind.lowQuiz && topic.isNotEmpty) {
    bodyTemplate = variant == 0
        ? 'Review “{topic}” to strengthen your understanding.'
        : 'Another look at “{topic}” will help it stick.';
    body = bodyTemplate.replaceAll('{topic}', topic);
  }
  return DashboardMessage(
    id: '$prefix$variant',
    kind: kind,
    eyebrow: eyebrow,
    headline: headline,
    body: body,
    bodyTemplate: bodyTemplate,
    args: bodyTemplate == null ? const {} : {'topic': topic},
  );
}

/// Read and remember the learner's dashboard activity. Optional: a gateway
/// that does not implement it gets [DashboardMessage.fallback].
abstract interface class LearnerActivityGateway {
  Future<LearnerActivity> fetchLearnerActivity();
  Future<void> rememberDashboardMessage(String messageId);
}
