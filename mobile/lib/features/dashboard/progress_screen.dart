import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../app/responsive_layout.dart';
import '../../core/display_format.dart';
import '../../core/user_message.dart';
import '../../core/learning_snapshot.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_progress_indicator.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/section_header.dart';
import '../auth/auth_gateway.dart';
import '../content/content_gateway.dart';
import 'daily_engagement_card.dart';
import '../../core/localization/app_language.dart';

class ProgressScreen extends StatefulWidget {
  const ProgressScreen({
    required this.snapshot,
    required this.gateway,
    required this.onOpenRewards,
    super.key,
  });

  final LearningSnapshot snapshot;
  final AuthGateway gateway;
  final VoidCallback onOpenRewards;

  @override
  State<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends State<ProgressScreen> {
  late Future<List<LearningModule>> _modulesFuture;
  late Future<RewardsOverview> _rewardsFuture;
  late Future<List<_QuizHistoryEntry>> _quizHistoryFuture;

  @override
  void initState() {
    super.initState();
    _loadProgress();
  }

  @override
  void didUpdateWidget(covariant ProgressScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.snapshot.completedLessons !=
            oldWidget.snapshot.completedLessons ||
        widget.snapshot.xp != oldWidget.snapshot.xp ||
        widget.snapshot.streak != oldWidget.snapshot.streak) {
      _loadProgress();
    }
  }

  void _loadProgress() {
    _modulesFuture = widget.gateway.fetchModules();
    _rewardsFuture = widget.gateway.fetchRewards();
    _quizHistoryFuture = _loadQuizHistory();
  }

  Future<List<_QuizHistoryEntry>> _loadQuizHistory() async {
    final modules = await widget.gateway.fetchModules();
    final history = <_QuizHistoryEntry>[];
    for (final module in modules) {
      for (final lesson in module.lessons.where(
        (lesson) => lesson.quiz.isNotEmpty,
      )) {
        final attempts = await widget.gateway.fetchLessonQuizAttempts(
          module.id,
          lesson.index,
        );
        history.addAll(
          attempts.map(
            (attempt) => _QuizHistoryEntry(
              title: '${module.title} · ${lesson.title}',
              score: attempt.score,
              correctAnswers: attempt.correctAnswers,
              totalQuestions: attempt.totalQuestions,
              completedAt: attempt.completedAt,
              answerDetails: [
                for (final question in attempt.questions)
                  (
                    prompt: question.question,
                    answer: question.choices[question.selectedAnswerIndex],
                    correction:
                        question.selectedAnswerIndex ==
                            question.correctAnswerIndex
                        ? null
                        : question.choices[question.correctAnswerIndex],
                  ),
              ],
            ),
          ),
        );
      }
    }
    if (widget.gateway case final DictionaryGateway dictionaryGateway) {
      final attempts = await dictionaryGateway.fetchVocabularyQuizAttempts();
      history.addAll(
        attempts.map(
          (attempt) => _QuizHistoryEntry(
            title: '${context.tr('Vocabulary')} · ${attempt.category}',
            score: attempt.score,
            correctAnswers: attempt.correctAnswers,
            totalQuestions: attempt.totalQuestions,
            completedAt: attempt.completedAt,
            answerDetails: [
              for (final response in attempt.responses)
                (
                  prompt: response.english,
                  answer: response.selectedAnswer,
                  correction: response.isCorrect
                      ? null
                      : response.correctAnswer,
                ),
            ],
          ),
        ),
      );
    }
    history.sort((a, b) => b.completedAt.compareTo(a.completedAt));
    return history;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = ResponsiveLayout.horizontalPadding(
          constraints.maxWidth,
        );

        return ListView(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            24,
            horizontalPadding,
            32,
          ),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: ResponsiveLayout.contentMaxWidth,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionHeader(
                      title: 'Your learning progress',
                      subtitle: 'Every lesson builds a stronger foundation.',
                    ),
                    const SizedBox(height: AppSpace.lg),
                    _LevelHeroCard(snapshot: widget.snapshot),
                    const SizedBox(height: 24),
                    DailyEngagementCard(
                      rewardsFuture: _rewardsFuture,
                      onRetry: () => setState(_loadProgress),
                    ),
                    const SizedBox(height: 24),
                    SectionHeader(
                      title: 'Progress by module',
                      trailing: TextButton(
                        onPressed: widget.onOpenRewards,
                        child: const TrText('Rewards'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FutureBuilder<List<LearningModule>>(
                      future: _modulesFuture,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return const LoadingCard(height: 110);
                        }
                        if (snapshot.hasError) {
                          return LearnLiteCard(
                            child: EmptyState(
                              icon: Icons.cloud_off_outlined,
                              title: 'Module progress is unavailable',
                              message: 'Check your connection and try again.',
                              action: TextButton(
                                onPressed: () => setState(() {
                                  _modulesFuture = widget.gateway
                                      .fetchModules();
                                }),
                                child: const TrText('Try again'),
                              ),
                            ),
                          );
                        }
                        final modules = snapshot.data ?? const [];
                        if (modules.isEmpty) {
                          return const LearnLiteCard(
                            child: EmptyState(
                              icon: Icons.auto_stories_outlined,
                              title: 'No module progress yet',
                              message: 'Start a lesson to see progress by learning category.',
                            ),
                          );
                        }
                        return Column(
                          children: [
                            for (final module in modules) ...[
                              _ModuleProgressCard(module: module),
                              const SizedBox(height: 10),
                            ],
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    const SectionHeader(title: 'Quiz history'),
                    const SizedBox(height: 12),
                    FutureBuilder<List<_QuizHistoryEntry>>(
                      future: _quizHistoryFuture,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return const LoadingCard(height: 110);
                        }
                        if (snapshot.hasError) {
                          return LearnLiteCard(
                            child: EmptyState(
                              icon: Icons.history_outlined,
                              title: 'Quiz history is unavailable',
                              message: userMessage(
                                snapshot.error,
                                fallback: 'Saved quiz results could not be loaded right now.',
                              ),
                              action: TextButton(
                                onPressed: () => setState(() {
                                  _quizHistoryFuture = _loadQuizHistory();
                                }),
                                child: const TrText('Try again'),
                              ),
                            ),
                          );
                        }
                        final attempts = snapshot.data ?? const [];
                        if (attempts.isEmpty) {
                          return const LearnLiteCard(
                            child: EmptyState(
                              icon: Icons.history_outlined,
                              title: 'No quiz results yet',
                              message: 'Completed lesson and vocabulary quizzes will appear here.',
                            ),
                          );
                        }
                        return Column(
                          children: [
                            for (final attempt in attempts) ...[
                              LearnLiteCard(
                                padding: EdgeInsets.zero,
                                child: Material(
                                  color: AppColors.white,
                                  child: ExpansionTile(
                                    leading: _ScoreBadge(score: attempt.score),
                                    title: Text(attempt.title),
                                    subtitle: Text(
                                      '${attempt.score}% · '
                                      '${context.tr('{correct} of {total} correct', {'correct': attempt.correctAnswers, 'total': attempt.totalQuestions})} · '
                                      '${friendlyDateTime(attempt.completedAt)}',
                                    ),
                                    childrenPadding: const EdgeInsets.fromLTRB(
                                      16,
                                      0,
                                      16,
                                      12,
                                    ),
                                    children: [
                                      for (final detail
                                          in attempt.answerDetails)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 8,
                                          ),
                                          child: Align(
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              _answerDetailText(
                                                context,
                                                detail,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _QuizHistoryEntry {
  const _QuizHistoryEntry({
    required this.title,
    required this.score,
    required this.correctAnswers,
    required this.totalQuestions,
    required this.completedAt,
    required this.answerDetails,
  });

  final String title;
  final int score;
  final int correctAnswers;
  final int totalQuestions;
  final DateTime completedAt;
  final List<_AnswerDetail> answerDetails;
}

/// One reviewed answer: the question, the learner's answer and, when it
/// was wrong, the right one. Worded at display time, in the current
/// interface language.
typedef _AnswerDetail = ({String prompt, String answer, String? correction});

String _answerDetailText(BuildContext context, _AnswerDetail detail) {
  final buffer = StringBuffer(detail.prompt)
    ..write('\n')
    ..write(context.tr('Your answer: {answer}', {'answer': detail.answer}));
  final correction = detail.correction;
  if (correction != null) {
    buffer
      ..write('\n')
      ..write(context.tr('Correct answer: {answer}', {'answer': correction}));
  }
  return buffer.toString();
}

/// "1 day", "2 days": correct singular/plural for day counts.
String dayCount(int days) => '$days ${days == 1 ? 'day' : 'days'}';

/// Dark level card: a ring showing XP toward the next level.
class _LevelHeroCard extends StatelessWidget {
  const _LevelHeroCard({required this.snapshot});

  final LearningSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final levelXp = snapshot.xp.remainder(100);
    return LearnLiteCard(
      backgroundColor: AppColors.charcoal,
      padding: const EdgeInsets.all(AppSpace.xl - 4),
      elevated: true,
      child: Row(
        children: [
          ScoreRing(
            progress: levelXp / 100,
            size: 96,
            color: AppColors.gold,
            trackColor: AppColors.white.withValues(alpha: 0.1),
            // Scales down inside the fixed ring at large text sizes.
            center: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TrText(
                    'LEVEL',
                    style: textTheme.labelSmall?.copyWith(
                      color: AppColors.white.withValues(alpha: 0.6),
                      letterSpacing: 1.2,
                    ),
                  ),
                  Text(
                    '${snapshot.userLevel}',
                    style: textTheme.headlineMedium?.copyWith(
                      color: AppColors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$levelXp / 100 XP',
                  style: textTheme.titleLarge?.copyWith(color: AppColors.gold),
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr('toward Level {level}', {
                    'level': snapshot.userLevel + 1,
                  }),
                  style: textTheme.bodySmall?.copyWith(
                    color: AppColors.white.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: AppSpace.md),
                Text(
                  '${context.tr('{xp} XP in total', {'xp': snapshot.xp})} · '
                  '${context.tr(snapshot.completedLessons == 1 ? '{count} lesson completed' : '{count} lessons completed', {'count': snapshot.completedLessons})}',
                  style: textTheme.labelMedium?.copyWith(
                    color: AppColors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    final good = score >= 80;
    final ok = score >= 50;
    return Container(
      width: 46,
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: good
            ? AppColors.successSoft
            : ok
            ? AppColors.goldSoft
            : AppColors.lightPink,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        '$score%',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w800,
          color: good
              ? AppColors.success
              : ok
              ? AppColors.goldDeep
              : AppColors.primary,
        ),
      ),
    );
  }
}

class _ModuleProgressCard extends StatelessWidget {
  const _ModuleProgressCard({required this.module});

  final LearningModule module;

  @override
  Widget build(BuildContext context) {
    final progress = module.lessonCount == 0
        ? 0.0
        : (module.completedLessons / module.lessonCount).clamp(0.0, 1.0);
    final textTheme = Theme.of(context).textTheme;
    return LearnLiteCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconBadge(
            icon: progress >= 1
                ? Icons.emoji_events_rounded
                : Icons.auto_stories_rounded,
            tone: progress >= 1 ? IconBadgeTone.dark : IconBadgeTone.red,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(module.title, style: textTheme.titleSmall),
                    ),
                    Text(
                      '${(progress * 100).round()}%',
                      style: textTheme.labelLarge?.copyWith(
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
                if (module.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    module.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                LearnLiteProgressIndicator(progress: progress),
                const SizedBox(height: 6),
                Text(
                  context.tr('{done} of {total} lessons completed', {
                    'done': module.completedLessons,
                    'total': module.lessonCount,
                  }),
                  style: textTheme.labelMedium?.copyWith(color: AppColors.gray),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
