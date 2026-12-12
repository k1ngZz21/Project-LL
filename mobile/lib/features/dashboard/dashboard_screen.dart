import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../app/responsive_layout.dart';
import '../../core/app_log.dart';
import '../../core/dashboard_message.dart';
import '../../core/learning_experience/experience_strings.dart';
import '../../core/learning_experience/learning_experience.dart';
import '../../core/learning_snapshot.dart';
import '../../core/server_notifications.dart';
import '../../core/server_security_reports.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/info_note.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learner_avatar.dart';
import '../../widgets/learnlite_progress_indicator.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/section_header.dart';
import '../auth/auth_gateway.dart';
import '../content/content_gateway.dart';
import '../content/local_vocabulary.dart';
import '../help/learning_help.dart';
import '../../core/localization/app_language.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    required this.snapshot,
    required this.gateway,
    required this.onOpenModules,
    required this.onContinueLearning,
    required this.onOpenRewards,
    required this.onOpenVocabulary,
    this.onOpenQuiz,
    this.onOpenProgress,
    this.onOpenDictionary,
    this.onOpenTutor,
    this.onOpenHelp,
    super.key,
  });

  final LearningSnapshot snapshot;
  final AuthGateway gateway;
  final VoidCallback onOpenModules;
  final Future<void> Function(LearningModule module) onContinueLearning;
  final VoidCallback onOpenRewards;
  final VoidCallback onOpenVocabulary;

  /// Shortcuts shown on Home in Easy Mode (each only when given).
  final VoidCallback? onOpenQuiz;
  final VoidCallback? onOpenProgress;
  final VoidCallback? onOpenDictionary;
  final VoidCallback? onOpenTutor;
  final VoidCallback? onOpenHelp;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late Future<List<LearningModule>> _modulesFuture;
  late Future<RewardsOverview> _rewardsFuture;
  Future<LocalVocabularyCatalog>? _vocabularyFuture;
  bool _isContinuingLearning = false;
  DashboardMessage _message = DashboardMessage.fallback;

  /// False while the first activity read is running, so the fallback is not
  /// shown for a moment and then replaced by the learner's own message.
  bool _messageReady = true;

  @override
  void initState() {
    super.initState();
    _messageReady = widget.gateway is! LearnerActivityGateway;
    _modulesFuture = widget.gateway.fetchModules();
    _rewardsFuture = widget.gateway.fetchRewards();
    final gateway = widget.gateway;
    if (gateway is DictionaryGateway) {
      _vocabularyFuture = (gateway as DictionaryGateway).localVocabulary();
    }
    _loadMessage();
  }

  /// Chooses the greeting from the learner's saved activity. On any failure
  /// the neutral fallback stays, so Home always renders.
  Future<void> _loadMessage() async {
    final gateway = widget.gateway;
    if (gateway is! LearnerActivityGateway) return;
    final activityGateway = gateway as LearnerActivityGateway;
    try {
      final activity = await activityGateway.fetchLearnerActivity();
      final message = selectDashboardMessage(activity, now: DateTime.now());
      if (!mounted) return;
      setState(() {
        _message = message;
        _messageReady = true;
      });
      await activityGateway.rememberDashboardMessage(message.id);
    } on Object catch (error) {
      appLog('LearnLite: dashboard message skipped: $error');
      // The fallback stays and is shown.
      if (mounted && !_messageReady) setState(() => _messageReady = true);
    }
  }

  @override
  void didUpdateWidget(covariant DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSnapshot = oldWidget.snapshot;
    final snapshot = widget.snapshot;
    if (snapshot.completedLessons != oldSnapshot.completedLessons ||
        snapshot.xp != oldSnapshot.xp ||
        snapshot.streak != oldSnapshot.streak ||
        snapshot.userLevel != oldSnapshot.userLevel) {
      _modulesFuture = widget.gateway.fetchModules();
      _rewardsFuture = widget.gateway.fetchRewards();
      _loadMessage();
    }
  }

  Future<void> _continueLearning(LearningModule module) async {
    setState(() => _isContinuingLearning = true);
    try {
      await widget.onContinueLearning(module);
    } finally {
      if (mounted) setState(() => _isContinuingLearning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = constraints.maxWidth.clamp(
          0.0,
          ResponsiveLayout.contentMaxWidth,
        );
        final horizontalPadding = ResponsiveLayout.horizontalPadding(
          contentWidth,
        );

        // Home answers one question: what do I do next? Level and streak
        // live in the hero, then the next lesson, today's word and today's
        // quest. Module lists, badges and the streak calendar have their
        // own tabs (Lessons, Progress) and are not repeated here.
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            AppSpace.xl,
            horizontalPadding,
            AppSpace.xxl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: ResponsiveLayout.contentMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _WelcomeHero(
                    snapshot: widget.snapshot,
                    message: _message,
                    messageReady: _messageReady,
                  ),
                  if (widget.gateway case final NotificationsProvider provider)
                    _Announcements(provider: provider),
                  const SizedBox(height: AppSpace.xl),
                  if (ExperiencePresentation.of(
                    LearningExperienceScope.of(context),
                  ).showQuickActions) ...[
                    EasyHomeStart(
                      actions: _quickActions(context),
                      onOpenHelp: widget.onOpenHelp,
                    ),
                    const SizedBox(height: AppSpace.xl),
                  ],
                  LayoutBuilder(
                    builder: (context, contentConstraints) {
                      final continueLearning = _buildContinueLearning();
                      final dailyWord = _buildDailyWord();
                      if (contentConstraints.maxWidth >= 820) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 3, child: continueLearning),
                            const SizedBox(width: AppSpace.xl),
                            Expanded(flex: 2, child: dailyWord),
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          continueLearning,
                          const SizedBox(height: AppSpace.xl),
                          dailyWord,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: AppSpace.xl),
                  _TodayQuest(
                    rewardsFuture: _rewardsFuture,
                    onOpenRewards: widget.onOpenRewards,
                    onRetry: () => setState(() {
                      _rewardsFuture = widget.gateway.fetchRewards();
                    }),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Easy Mode's labelled shortcuts to the main learning areas.
  List<QuickAction> _quickActions(BuildContext context) {
    final strings = ExperienceStrings.of(context);
    return [
      QuickAction(
        id: 'lessons',
        icon: Icons.auto_stories_rounded,
        label: strings.actionLessons,
        hint: strings.actionLessonsHint,
        onTap: widget.onOpenModules,
      ),
      if (widget.onOpenQuiz != null)
        QuickAction(
          id: 'quiz',
          icon: Icons.quiz_rounded,
          label: strings.actionQuiz,
          hint: strings.actionQuizHint,
          onTap: widget.onOpenQuiz!,
        ),
      if (widget.onOpenDictionary != null)
        QuickAction(
          id: 'dictionary',
          icon: Icons.menu_book_rounded,
          label: strings.actionDictionary,
          hint: strings.actionDictionaryHint,
          onTap: widget.onOpenDictionary!,
        ),
      if (widget.onOpenTutor != null)
        QuickAction(
          id: 'tutor',
          icon: Icons.forum_rounded,
          label: strings.actionTutor,
          hint: strings.actionTutorHint,
          onTap: widget.onOpenTutor!,
        ),
      if (widget.onOpenProgress != null)
        QuickAction(
          id: 'progress',
          icon: Icons.insights_rounded,
          label: strings.actionProgress,
          hint: strings.actionProgressHint,
          onTap: widget.onOpenProgress!,
        ),
    ];
  }

  Widget _buildContinueLearning() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Continue learning'),
        const SizedBox(height: 12),
        FutureBuilder<List<LearningModule>>(
          future: _modulesFuture,
          builder: (context, modulesSnapshot) {
            if (modulesSnapshot.connectionState == ConnectionState.waiting) {
              return const LoadingCard(height: 190);
            }
            if (modulesSnapshot.hasError) {
              return LearnLiteCard(
                child: EmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Learning content is unavailable',
                  message: 'Check your connection to load your modules.',
                  action: TextButton(
                    onPressed: () => setState(() {
                      _modulesFuture = widget.gateway.fetchModules();
                    }),
                    child: const TrText('Try again'),
                  ),
                ),
              );
            }
            final modules = modulesSnapshot.data ?? const [];
            final currentModule = continueModule(modules);
            if (currentModule == null) {
              return LearnLiteCard(
                child: Column(
                  children: [
                    TrText(
                      'No learning modules are available yet.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    TrText(
                      'Approved modules will appear here when content is uploaded.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 16),
                    LearnLiteButton(
                      label: 'Browse lessons',
                      icon: Icons.grid_view_outlined,
                      onPressed: widget.onOpenModules,
                      variant: LearnLiteButtonVariant.outlined,
                    ),
                  ],
                ),
              );
            }

            final module = currentModule;
            final progress = module.lessonCount == 0
                ? 0.0
                : (module.completedLessons / module.lessonCount).clamp(
                    0.0,
                    1.0,
                  );
            final hasStarted =
                module.lastLessonIndex != null || module.completedLessons > 0;
            final textTheme = Theme.of(context).textTheme;
            return LearnLiteCard(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatusPill(
                    label: hasStarted ? 'In progress' : 'Up next',
                    tone: hasStarted ? IconBadgeTone.red : IconBadgeTone.gold,
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Text(module.title, style: textTheme.titleLarge),
                  if (module.description.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      module.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpace.lg),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.tr('{done} of {total} lessons', {
                            'done': module.completedLessons,
                            'total': module.lessonCount,
                          }),
                          style: textTheme.labelLarge,
                        ),
                      ),
                      Text(
                        '${(progress * 100).round()}%',
                        style: textTheme.labelLarge?.copyWith(
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.sm),
                  LearnLiteProgressIndicator(progress: progress),
                  const SizedBox(height: AppSpace.lg),
                  LearnLiteButton(
                    label: _isContinuingLearning
                        ? 'Opening lesson'
                        : hasStarted
                        ? 'Continue learning'
                        : 'Start learning',
                    icon: Icons.play_arrow_rounded,
                    isLoading: _isContinuingLearning,
                    onPressed: _isContinuingLearning
                        ? null
                        : () => _continueLearning(module),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildDailyWord() {
    final vocabularyFuture = _vocabularyFuture;
    if (vocabularyFuture == null) {
      return const _DailyWordUnavailable();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Daily Word'),
        const SizedBox(height: 12),
        FutureBuilder<LocalVocabularyCatalog>(
          future: vocabularyFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const LoadingCard(height: 200);
            }
            if (snapshot.hasError) {
              return const _DailyWordUnavailable();
            }
            final words = snapshot.data!.vocabulary
                .where(
                  (entry) =>
                      entry.subanen.trim().isNotEmpty &&
                      entry.english.trim().isNotEmpty,
                )
                .toList();
            if (words.isEmpty) return const _DailyWordUnavailable();
            final today = DateTime.now();
            final dayOfYear = today.difference(DateTime(today.year)).inDays;
            final word = words[dayOfYear % words.length];
            return _DailyWordCard(
              word: word,
              onBrowse: widget.onOpenVocabulary,
            );
          },
        ),
      ],
    );
  }
}

/// The module "Continue learning" opens: the unfinished module the learner
/// worked in most recently, so they pick up where they stopped. Without any
/// activity yet, the first unfinished module; when all are done, the first.
LearningModule? continueModule(List<LearningModule> modules) {
  if (modules.isEmpty) return null;
  bool unfinished(LearningModule m) => m.completedLessons < m.lessonCount;
  LearningModule? recent;
  for (final module in modules.where(unfinished)) {
    final at = module.lastActivityAt;
    if (at == null) continue;
    final best = recent?.lastActivityAt;
    if (best == null || at.isAfter(best)) recent = module;
  }
  return recent ?? modules.where(unfinished).firstOrNull ?? modules.first;
}

/// Nickname, then full name, then "learner"; blank values are skipped so the
/// greeting never reads "Welcome, ".
String _displayName(LearningSnapshot snapshot) =>
    [snapshot.nickname, snapshot.fullName]
        .map((value) => value?.trim() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => 'learner');

/// Whether [message]'s headline greets the learner again ("Welcome back!")
/// right below `Welcome, <name>`. The hero then shows only the body, so
/// the learner is greeted once.
bool repeatsHeroGreeting(DashboardMessage message) {
  switch (message.kind) {
    case DashboardMessageKind.newUser:
    case DashboardMessageKind.returning:
    case DashboardMessageKind.inactive:
      final headline = message.headline.trim().toLowerCase();
      return headline.startsWith('welcome') ||
          headline.startsWith('good to see you');
    default:
      return false;
  }
}

/// The one raised block on Home: who you are, one message, and where you
/// stand (level, XP to the next level, streak, lessons done).
class _WelcomeHero extends StatelessWidget {
  const _WelcomeHero({
    required this.snapshot,
    required this.message,
    required this.messageReady,
  });

  final LearningSnapshot snapshot;
  final DashboardMessage message;

  /// False while the message is loading: its space is kept, but it is not
  /// shown or read out.
  final bool messageReady;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final levelXp = snapshot.xp.remainder(100);
    final soft = AppColors.white.withValues(alpha: 0.86);
    return LearnLiteCard(
      backgroundColor: AppColors.primary,
      elevated: true,
      padding: const EdgeInsets.all(AppSpace.xl - 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              LearnerAvatar(
                imageUrl: snapshot.avatarUrl,
                avatarId: snapshot.avatarId,
                size: 48,
                backgroundColor: AppColors.lightPink,
                borderColor: AppColors.gold,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  context.tr('Welcome, {name}', {
                    'name': _displayName(snapshot) == 'learner'
                        ? context.tr('learner')
                        : _displayName(snapshot),
                  }),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(color: soft),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          Visibility(
            key: const ValueKey('dashboard-message'),
            visible: messageReady,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!repeatsHeroGreeting(message)) ...[
                  Text(
                    context.tr(message.headline),
                    style: textTheme.headlineSmall?.copyWith(
                      color: AppColors.white,
                    ),
                  ),
                  const SizedBox(height: AppSpace.xs),
                ],
                Text(
                  context.tr(
                    message.bodyTemplate ?? message.body,
                    message.args,
                  ),
                  style: textTheme.bodyMedium?.copyWith(color: soft),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.xl - 4),
          // Wraps onto two lines at large text sizes instead of overflowing.
          // Full width so spaceBetween has room to work, and a gap so the two
          // labels never touch ("Level 0" + "0 / 100 XP" read as "Level 00").
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppSpace.md,
              runSpacing: AppSpace.xs,
              children: [
                Text(
                  context.tr('Level {level}', {'level': snapshot.userLevel}),
                  style: textTheme.labelLarge?.copyWith(color: AppColors.white),
                ),
                Text(
                  '$levelXp / 100 XP',
                  style: textTheme.labelLarge?.copyWith(color: AppColors.gold),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          LearnLiteProgressIndicator(
            progress: levelXp / 100,
            color: AppColors.gold,
            backgroundColor: AppColors.darkBackground.withValues(alpha: 0.28),
          ),
          const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: AppSpace.lg,
            runSpacing: AppSpace.xs,
            children: [
              _HeroFact(
                icon: Icons.local_fire_department_rounded,
                label: context.tr('{count}-day streak', {
                  'count': snapshot.streak,
                }),
              ),
              _HeroFact(
                icon: Icons.check_circle_outline_rounded,
                label: context.tr(
                  snapshot.completedLessons == 1
                      ? '{count} lesson done'
                      : '{count} lessons done',
                  {'count': snapshot.completedLessons},
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroFact extends StatelessWidget {
  const _HeroFact({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ExcludeSemantics(child: Icon(icon, size: 16, color: AppColors.gold)),
      const SizedBox(width: AppSpace.xs),
      Flexible(
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: AppColors.white),
        ),
      ),
    ],
  );
}

/// Today's Subanen word, set on charcoal so the word itself is the focus.
class _DailyWordCard extends StatelessWidget {
  const _DailyWordCard({required this.word, required this.onBrowse});

  final LocalVocabularyEntry word;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final place = [
      word.module,
      word.topic,
    ].where((value) => value.trim().isNotEmpty).join(' · ');
    return LearnLiteCard(
      backgroundColor: AppColors.charcoal,
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl - 4,
        AppSpace.xl - 4,
        AppSpace.xl - 4,
        AppSpace.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            word.subanen,
            style: textTheme.displaySmall?.copyWith(color: AppColors.white),
          ),
          const SizedBox(height: AppSpace.lg),
          _TranslationLine(label: 'English', value: word.english),
          if (word.bisaya.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            _TranslationLine(label: 'Bisaya/Cebuano', value: word.bisaya),
          ],
          if (place.isNotEmpty || word.reviewStatus.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpace.lg),
            Wrap(
              spacing: AppSpace.md,
              runSpacing: AppSpace.xs,
              children: [
                for (final meta in [
                  place,
                  context.tr(word.reviewStatus.trim()),
                ])
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      style: textTheme.labelMedium?.copyWith(
                        color: AppColors.white.withValues(alpha: 0.72),
                      ),
                    ),
              ],
            ),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onBrowse,
              style: TextButton.styleFrom(foregroundColor: AppColors.gold),
              iconAlignment: IconAlignment.end,
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const TrText('Browse vocabulary'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Today's quest in one panel. The streak calendar and the weekly chest are
/// on the Progress tab.
class _TodayQuest extends StatelessWidget {
  const _TodayQuest({
    required this.rewardsFuture,
    required this.onOpenRewards,
    required this.onRetry,
  });

  final Future<RewardsOverview> rewardsFuture;
  final VoidCallback onOpenRewards;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Today’s quest',
          trailing: TextButton(
            onPressed: onOpenRewards,
            child: const TrText('Rewards'),
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        FutureBuilder<RewardsOverview>(
          future: rewardsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const LoadingCard(height: 96);
            }
            if (snapshot.hasError) {
              return InfoNote(
                icon: Icons.cloud_off_outlined,
                message: 'Quests are unavailable right now.',
                action: TextButton(
                  onPressed: onRetry,
                  child: const TrText('Try again'),
                ),
              );
            }
            final quest = snapshot.data!.dailyQuest;
            final textTheme = Theme.of(context).textTheme;
            final fraction = quest.target == 0
                ? 0.0
                : (quest.progress / quest.target).clamp(0.0, 1.0);
            return LearnLiteCard(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TrText(quest.title, style: textTheme.titleSmall),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      StatusPill(
                        label: quest.completed
                            ? context.tr('+{xp} XP earned', {
                                'xp': quest.xpAwarded,
                              })
                            : '${quest.xpReward} XP',
                        icon: quest.completed ? Icons.check_rounded : null,
                        tone: quest.completed
                            ? IconBadgeTone.gold
                            : IconBadgeTone.cream,
                      ),
                    ],
                  ),
                  if (quest.description.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      context.tr(quest.description),
                      style: textTheme.bodySmall?.copyWith(
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpace.md),
                  LearnLiteProgressIndicator(progress: fraction, minHeight: 6),
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    context.tr('{done} of {total} lessons', {
                      'done': quest.progress,
                      'total': quest.target,
                    }),
                    style: textTheme.labelSmall?.copyWith(
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _TranslationLine extends StatelessWidget {
  const _TranslationLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    // Label above value, so neither is squeezed at large text sizes.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr(label),
          style: textTheme.labelSmall?.copyWith(
            color: AppColors.white.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: textTheme.bodyLarge?.copyWith(color: AppColors.white),
        ),
      ],
    );
  }
}

class _DailyWordUnavailable extends StatelessWidget {
  const _DailyWordUnavailable();

  @override
  Widget build(BuildContext context) => const LearnLiteCard(
    child: EmptyState(
      icon: Icons.menu_book_outlined,
      title: 'Daily Word unavailable',
      message: 'A complete Subanen and English word pair is not available.',
    ),
  );
}

/// Announcements from the classroom's administrators. Shows the copy stored
/// on the phone at once (so it works offline), then asks the server for new
/// ones. Takes no space when there is nothing to show.
class _Announcements extends StatefulWidget {
  const _Announcements({required this.provider});

  final NotificationsProvider provider;

  @override
  State<_Announcements> createState() => _AnnouncementsState();
}

class _AnnouncementsState extends State<_Announcements> {
  List<LearnerNotification> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = widget.provider.notificationsUid;
    if (uid == null) return;
    final service = widget.provider.notifications;
    final stored = await service.cached(uid);
    if (mounted && stored.isNotEmpty) setState(() => _items = stored);
    final fresh = await service.refresh(uid);
    // Security reports written offline go out with the same server visit.
    final provider = widget.provider;
    if (fresh != null && provider is SecurityReportsProvider) {
      unawaited(
        (provider as SecurityReportsProvider).securityReports.flush(uid),
      );
    }
    if (mounted && fresh != null) {
      setState(
        () => _items = [
          for (final n in fresh)
            if (!n.isExpired) n,
        ],
      );
    }
  }

  Future<void> _open(LearnerNotification item) async {
    final uid = widget.provider.notificationsUid;
    if (uid != null && !item.read) {
      setState(
        () =>
            _items = [for (final n in _items) n.id == item.id ? n.asRead() : n],
      );
      unawaited(widget.provider.notifications.markRead(uid, item.id));
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.title),
        content: SingleChildScrollView(child: Text(item.body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const TrText('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final textTheme = Theme.of(context).textTheme;
    final unread = _items.where((n) => !n.read).length;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: 'Announcements',
            trailing: unread > 0
                ? StatusPill(
                    label: context.tr('{count} new', {'count': unread}),
                    tone: IconBadgeTone.gold,
                  )
                : null,
          ),
          const SizedBox(height: AppSpace.sm),
          for (final item in _items.take(3)) ...[
            LearnLiteCard(
              key: ValueKey('announcement-${item.id}'),
              padding: const EdgeInsets.all(AppSpace.lg),
              onTap: () => _open(item),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    item.read
                        ? Icons.campaign_outlined
                        : Icons.campaign_rounded,
                    color: item.read ? AppColors.inkSoft : AppColors.primary,
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.title, style: textTheme.titleSmall),
                        const SizedBox(height: AppSpace.xs),
                        Text(
                          item.body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.sm),
          ],
        ],
      ),
    );
  }
}
