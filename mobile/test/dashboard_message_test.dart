import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/dashboard_message.dart';

void main() {
  final now = DateTime(2026, 11, 21, 15);

  DashboardMessageKind kindOf(LearnerActivity activity) =>
      selectDashboardMessage(activity, now: now).kind;

  test('a learner with no activity gets the new-user welcome', () {
    final message = selectDashboardMessage(
      LearnerActivity(previousActiveAt: now),
      now: now,
    );
    expect(message.kind, DashboardMessageKind.newUser);
    expect(message.headline, 'Welcome to LearnLite!');
    expect(message.eyebrow, 'WELCOME');
  });

  test('a started but unfinished lesson is not treated as a new user', () {
    expect(
      kindOf(
        LearnerActivity(
          startedLessons: 1,
          previousActiveAt: now.subtract(const Duration(hours: 3)),
        ),
      ),
      DashboardMessageKind.returning,
    );
  });

  test('a lesson completed since the last visit is praised', () {
    final previous = now.subtract(const Duration(hours: 20));
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 3,
          startedLessons: 3,
          previousActiveAt: previous,
          lastLessonCompletedAt: previous.add(const Duration(minutes: 10)),
        ),
      ),
      DashboardMessageKind.completedLesson,
    );
  });

  test('no congratulations for lessons completed before the last visit', () {
    final previous = now.subtract(const Duration(hours: 20));
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 3,
          startedLessons: 3,
          previousActiveAt: previous,
          lastLessonCompletedAt: previous.subtract(const Duration(hours: 1)),
        ),
      ),
      DashboardMessageKind.returning,
    );
  });

  test('a long absence gets the inactive message, not old praise', () {
    final previous = now.subtract(const Duration(days: 12));
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 4,
          startedLessons: 4,
          previousActiveAt: previous,
          lastLessonCompletedAt: previous.add(const Duration(minutes: 5)),
        ),
      ),
      DashboardMessageKind.inactive,
    );
  });

  test('a recent low quiz asks for review and names the topic', () {
    final quizAt = now.subtract(const Duration(hours: 2));
    final message = selectDashboardMessage(
      LearnerActivity(
        completedLessons: 2,
        startedLessons: 2,
        previousActiveAt: now.subtract(const Duration(days: 1)),
        lastLessonCompletedAt: quizAt,
        lastQuizScore: 40,
        lastQuizAt: quizAt,
        lastQuizTopic: 'Greetings',
      ),
      now: now,
    );
    expect(message.kind, DashboardMessageKind.lowQuiz);
    expect(message.body, contains('Greetings'));
  });

  test('a lesson finished after a low quiz replaces the review prompt', () {
    final quizAt = now.subtract(const Duration(hours: 5));
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 3,
          startedLessons: 3,
          previousActiveAt: now.subtract(const Duration(days: 1)),
          lastLessonCompletedAt: quizAt.add(const Duration(hours: 2)),
          lastQuizScore: 20,
          lastQuizAt: quizAt,
        ),
      ),
      DashboardMessageKind.completedLesson,
    );
  });

  test('an old low quiz is not mentioned', () {
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 1,
          startedLessons: 1,
          previousActiveAt: now.subtract(const Duration(days: 1)),
          lastLessonCompletedAt: now.subtract(const Duration(days: 5)),
          lastQuizScore: 20,
          lastQuizAt: now.subtract(const Duration(days: 5)),
        ),
      ),
      DashboardMessageKind.returning,
    );
  });

  test('reaching five lessons today is a milestone', () {
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 5,
          lessonsCompletedToday: 1,
          startedLessons: 5,
          lastLessonCompletedAt: now,
          previousActiveAt: now.subtract(const Duration(hours: 1)),
        ),
      ),
      DashboardMessageKind.milestone,
    );
  });

  test('a milestone passed on an earlier day is not celebrated again', () {
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 5,
          startedLessons: 5,
          lastLessonCompletedAt: now.subtract(const Duration(days: 3)),
          previousActiveAt: now.subtract(const Duration(days: 1)),
        ),
      ),
      DashboardMessageKind.returning,
    );
  });

  test('a three-day streak without news is an active learner', () {
    expect(
      kindOf(
        LearnerActivity(
          completedLessons: 6,
          startedLessons: 6,
          streak: 3,
          lastLessonCompletedAt: now.subtract(const Duration(days: 1)),
          previousActiveAt: now.subtract(const Duration(hours: 2)),
        ),
      ),
      DashboardMessageKind.activeLearner,
    );
  });

  test('the same situation in a new session uses the next wording', () {
    final activity = LearnerActivity(
      completedLessons: 2,
      startedLessons: 2,
      lastLessonCompletedAt: now.subtract(const Duration(days: 4)),
      previousActiveAt: now.subtract(const Duration(days: 1)),
      lastShownMessageId: 'returning.0',
    );
    final message = selectDashboardMessage(activity, now: now);
    expect(message.id, 'returning.1');
    expect(message.headline, isNot('Welcome back!'));
  });

  test('wording wraps around after the last variant', () {
    final message = selectDashboardMessage(
      LearnerActivity(
        startedLessons: 1,
        previousActiveAt: now.subtract(const Duration(hours: 1)),
        lastShownMessageId: 'returning.2',
      ),
      now: now,
    );
    expect(message.id, 'returning.0');
  });

  test('within one session the chosen wording stays the same', () {
    final message = selectDashboardMessage(
      LearnerActivity(
        startedLessons: 1,
        previousActiveAt: now.subtract(const Duration(hours: 1)),
        lastShownMessageId: 'returning.0',
        sessionMessageId: 'returning.1',
      ),
      now: now,
    );
    expect(message.id, 'returning.1');
  });

  test('the fallback makes no claim about past activity', () {
    expect(DashboardMessage.fallback.eyebrow, 'WELCOME');
    expect(DashboardMessage.fallback.headline, isNot(contains('back')));
  });
}
