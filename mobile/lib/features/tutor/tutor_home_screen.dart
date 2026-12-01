import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../widgets/async_states.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../content/local_vocabulary.dart';
import 'learning_engine.dart';
import 'learning_room_screen.dart';
import 'practice_mode_screen.dart';
import 'tutor_availability.dart';
import 'tutor_gateway.dart';
import 'tutor_learning_service.dart';
import 'tutor_screen.dart';

/// The AI Tutor's home: the Learning Room, Ask Your Tutor and Practice Mode,
/// the learner's progress and what to study next.
///
/// Lessons, practice, checking answers and progress all work offline from
/// the device database. Only the AI explanations and conversation need the
/// classroom computer, and the screen says so plainly when it is missing.
class TutorHomeScreen extends StatefulWidget {
  const TutorHomeScreen({
    required this.service,
    required this.isGuest,
    this.idTokenProvider,
    this.onSignIn,
    this.apiBaseUrl,
    this.vocabularyLookup,
    this.gateway,
    this.onProgressChanged,
    super.key,
  });

  final TutorLearningService service;
  final bool isGuest;
  final Future<String?> Function()? idTokenProvider;
  final VoidCallback? onSignIn;
  final String? apiBaseUrl;
  final Future<List<LocalVocabularyEntry>> Function(String question)?
  vocabularyLookup;

  /// For tests; by default the screen makes its own gateway.
  final OllamaTutorGateway? gateway;

  /// Called after a lesson or practice round changed saved progress.
  final VoidCallback? onProgressChanged;

  @override
  State<TutorHomeScreen> createState() => _TutorHomeScreenState();
}

class _TutorHomeScreenState extends State<TutorHomeScreen> {
  late final OllamaTutorGateway _gateway;
  late Future<TutorLearningSnapshot> _snapshot;

  @override
  void initState() {
    super.initState();
    _gateway =
        widget.gateway ??
        OllamaTutorGateway(
          idTokenProvider: widget.idTokenProvider ?? () async => null,
          apiBaseUrl: widget.apiBaseUrl,
        );
    _snapshot = widget.service.load();
    // The AI is got ready only when the learner opens the Tutor, never at
    // app start.
    if (!widget.isGuest && _gateway.configurationMessage == null) {
      _availability = TutorAvailabilityController.of(_gateway)..attach();
    }
  }

  /// Null for guests and an unconfigured Tutor (the notice says why).
  TutorAvailabilityController? _availability;

  @override
  void dispose() {
    _availability?.detach();
    if (widget.gateway == null) _gateway.close();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _snapshot = widget.service.load();
    });
    widget.onProgressChanged?.call();
  }

  /// Saves the chosen level on the device; choosing the suggested level
  /// goes back to following the learner's results.
  Future<void> _chooseLevel(
    TutorLearningSnapshot snapshot,
    LearnerLevel value,
  ) async {
    try {
      await widget.service.saveLevel(
        value == snapshot.recommendedLevel ? null : value,
      );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Your level could not be saved.')),
        );
      }
    }
    if (mounted) {
      setState(() {
        _snapshot = widget.service.load();
      });
    }
  }

  /// Why the AI parts cannot be used, or null when they can be tried.
  String? get _tutorUnavailable {
    if (widget.isGuest) {
      return 'Sign in with a verified LearnLite account for the AI Tutor\'s '
          'explanations. Lessons, practice and checks work without it.';
    }
    return _gateway.configurationMessage;
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _reload();
  }

  void _openLearningRoom(TutorLearningSnapshot snapshot, LearnerLevel level,
      {TutorLessonRef? lesson}) {
    _open(
      LearningRoomScreen(
        service: widget.service,
        snapshot: snapshot,
        gateway: _gateway,
        level: level,
        tutorUnavailable: _tutorUnavailable,
        onSignIn: widget.onSignIn,
        initialLesson: lesson,
      ),
    );
  }

  void _openPractice(
    TutorLearningSnapshot snapshot,
    LearnerLevel level, {
    TutorLessonRef? lesson,
    PracticeSkill? focus,
    Set<String> focusWords = const {},
  }) {
    _open(
      PracticeModeScreen(
        service: widget.service,
        snapshot: snapshot,
        level: level,
        initialLesson: lesson,
        focusSkill: focus,
        focusWords: focusWords,
      ),
    );
  }

  void _openAsk(LearnerLevel level) {
    _open(
      TutorScreen(
        isGuest: widget.isGuest,
        onSignIn: widget.onSignIn,
        gateway: _gateway,
        vocabularyLookup: widget.vocabularyLookup,
        level: level,
      ),
    );
  }

  void _follow(
    TutorRecommendation recommendation,
    TutorLearningSnapshot snapshot,
    LearnerLevel level,
  ) {
    if (recommendation.opensPractice) {
      _openPractice(
        snapshot,
        recommendation.kind == RecommendationKind.challenge
            ? level.harder
            : level,
        lesson: recommendation.topic.lesson,
        focus: recommendation.kind == RecommendationKind.reviewWords
            ? null
            : PracticeSkill.recall,
        focusWords: {
          for (final word in recommendation.words)
            workbookWordKey(word.english, word.subanen),
        },
      );
    } else {
      _openLearningRoom(snapshot, level, lesson: recommendation.topic.lesson);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AI Tutor'), bottom: weaveAppBarBottom),
    body: SafeArea(
      child: FutureBuilder<TutorLearningSnapshot>(
        future: _snapshot,
        builder: (context, state) {
          if (state.connectionState != ConnectionState.done) {
            return const Center(
              child: InlineSpinner(label: 'Loading your lessons'),
            );
          }
          final snapshot = state.data;
          if (snapshot == null) {
            return ErrorState(
              message: 'Your lessons could not be opened. Try again.',
              onRetry: _reload,
            );
          }
          return _buildHome(context, snapshot);
        },
      ),
    ),
  );

  Widget _buildHome(BuildContext context, TutorLearningSnapshot snapshot) {
    // The learner's saved choice, else what their results suggest.
    final level = snapshot.level;
    final resume = snapshot.resume;
    final next = snapshot.next;
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
          children: [
            Text('Your personal teacher', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(
              'Learn a lesson, ask questions, practise, and see what to '
              'improve next.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            _Notice(
              message:
                  _tutorUnavailable ??
                  'AI explanations come from the classroom computer. '
                      'Lessons, practice and your progress work offline.',
              warning: _tutorUnavailable != null,
              action: widget.isGuest && widget.onSignIn != null
                  ? TextButton(
                      onPressed: widget.onSignIn,
                      child: const Text('Sign in'),
                    )
                  : null,
            ),
            if (_availability case final availability?) ...[
              const SizedBox(height: 8),
              TutorAvailabilityBanner(controller: availability),
            ],
            if (resume != null) ...[
              const SizedBox(height: 16),
              LearnLiteCard(
                key: const ValueKey('tutor-resume'),
                backgroundColor: AppColors.successSoft,
                onTap: () =>
                    _openLearningRoom(snapshot, level, lesson: resume.lesson),
                child: Row(
                  children: [
                    const IconBadge(
                      icon: Icons.play_arrow_rounded,
                      tone: IconBadgeTone.dark,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Continue where you left off',
                            style: theme.textTheme.labelSmall,
                          ),
                          Text(
                            resume.lesson.title,
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            'Step ${resume.position.section + 1} of '
                            '${LessonSection.values.length}: '
                            '${LessonSection.values[resume.position.section].label}',
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            _ModeCard(
              key: const ValueKey('tutor-learning-room'),
              icon: Icons.school_outlined,
              title: 'Learning Room',
              description: 'Step-by-step lessons with a check at the end.',
              onTap: () => _openLearningRoom(snapshot, level),
            ),
            _ModeCard(
              key: const ValueKey('tutor-ask'),
              icon: Icons.forum_outlined,
              title: 'Ask Your Tutor',
              description: 'Questions and follow-ups, in English, Cebuano or '
                  'Filipino.',
              onTap: () => _openAsk(level),
            ),
            _ModeCard(
              key: const ValueKey('tutor-practice'),
              icon: Icons.quiz_outlined,
              title: 'Practice Mode',
              description: 'Quizzes with hints and feedback. Works offline.',
              onTap: () => _openPractice(snapshot, level),
            ),
            if (next != null) ...[
              LearnLiteCard(
                key: const ValueKey('tutor-recommendation'),
                backgroundColor: AppColors.goldSoft,
                onTap: () => _follow(next, snapshot, level),
                child: Row(
                  children: [
                    const IconBadge(
                      icon: Icons.lightbulb_outline,
                      tone: IconBadgeTone.gold,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Recommended next',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: AppColors.goldDeep,
                            ),
                          ),
                          Text(next.title, style: theme.textTheme.titleMedium),
                          const SizedBox(height: 4),
                          Text(next.reason),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 8),
            _LevelCard(
              level: level,
              recommended: snapshot.recommendedLevel,
              isChosen: snapshot.state.chosenLevel != null,
              onChanged: (value) => _chooseLevel(snapshot, value),
            ),
            const SizedBox(height: 12),
            _ProgressCard(snapshot: snapshot),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.warning, this.action});

  final String message;
  final bool warning;
  final Widget? action;

  @override
  Widget build(BuildContext context) => LearnLiteCard(
    key: const ValueKey('tutor-availability'),
    backgroundColor: warning ? AppColors.lightPink : AppColors.cream,
    padding: const EdgeInsets.all(12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          warning ? Icons.cloud_off_outlined : Icons.offline_bolt_outlined,
          color: AppColors.primary,
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
        ?action,
      ],
    ),
  );
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: LearnLiteCard(
      onTap: onTap,
      child: Row(
        children: [
          IconBadge(icon: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(description),
              ],
            ),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
    ),
  );
}

class _LevelCard extends StatelessWidget {
  const _LevelCard({
    required this.level,
    required this.recommended,
    required this.isChosen,
    required this.onChanged,
  });

  final LearnerLevel level;
  final LearnerLevel recommended;
  final bool isChosen;
  final ValueChanged<LearnerLevel> onChanged;

  @override
  Widget build(BuildContext context) => LearnLiteCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Level', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          isChosen
              ? 'You chose ${level.label}. Your results suggest '
                    '${recommended.label}.'
              : 'Based on your quiz and practice results: ${level.label}. '
                    '${level.description}',
        ),
        const SizedBox(height: 10),
        SegmentedButton<LearnerLevel>(
          key: const ValueKey('tutor-level'),
          segments: [
            for (final value in LearnerLevel.values)
              ButtonSegment(value: value, label: Text(value.label)),
          ],
          selected: {level},
          showSelectedIcon: false,
          onSelectionChanged: (selection) => onChanged(selection.single),
        ),
      ],
    ),
  );
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.snapshot});

  final TutorLearningSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final stats = [
      ('Lessons completed', '${snapshot.completedLessons} of '
          '${snapshot.lessons.length}'),
      ('Topics mastered', '${snapshot.masteredTopics}'),
      ('Topics to review', '${snapshot.topicsToReview}'),
      ('Words learned', '${snapshot.wordsLearned}'),
      ('Answers given', '${snapshot.answers.length}'),
    ];
    return LearnLiteCard(
      key: const ValueKey('tutor-progress'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Learning progress',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final (label, value) in stats)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(child: Text(label)),
                  Text(
                    value,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Text(
            'Saved on this device.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: AppColors.gray),
          ),
        ],
      ),
    );
  }
}
