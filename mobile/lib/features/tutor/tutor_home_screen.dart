import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../widgets/async_states.dart';
import '../../widgets/decorative_border.dart';
import '../content/local_vocabulary.dart';
import 'learning_engine.dart';
import 'tutor_chat_store.dart';
import 'tutor_gateway.dart';
import 'tutor_learning_service.dart';
import 'tutor_screen.dart';
import '../../core/localization/app_language.dart';

/// The AI Tutor opens straight on the conversation.
///
/// The Learning Room and Practice Mode are hidden from learners; the
/// workbook lessons and saved results still guide the Tutor and set the
/// level. Level and progress sit behind the menu.
///
/// Lessons, level and progress all work offline from the device database. Only the conversation needs the classroom computer,
/// and the chat's status line and notices say so plainly when it is missing.
class TutorHomeScreen extends StatefulWidget {
  const TutorHomeScreen({
    required this.service,
    this.idTokenProvider,
    this.refreshIdTokenProvider,
    this.apiBaseUrl,
    this.vocabularyLookup,
    this.gateway,
    this.onProgressChanged,
    this.chatStore,
    super.key,
  });

  final TutorLearningService service;
  final Future<String?> Function()? idTokenProvider;

  /// A forced-refresh ID token, used once after a 401 (see
  /// [OllamaTutorGateway.refreshIdTokenProvider]).
  final Future<String?> Function()? refreshIdTokenProvider;
  final String? apiBaseUrl;
  final Future<List<LocalVocabularyEntry>> Function(String question)?
  vocabularyLookup;

  /// For tests; by default the screen makes its own gateway.
  final OllamaTutorGateway? gateway;

  /// Called after a lesson or practice round changed saved progress.
  final VoidCallback? onProgressChanged;

  /// Keeps the conversation and draft on the phone (see [TutorChatStore]).
  final TutorChatStore? chatStore;

  @override
  State<TutorHomeScreen> createState() => _TutorHomeScreenState();
}

class _TutorHomeScreenState extends State<TutorHomeScreen> {
  late final OllamaTutorGateway _gateway;

  /// The last loaded snapshot. Kept while reloading after a lesson, so the
  /// conversation on screen is never thrown away.
  TutorLearningSnapshot? _snapshot;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _gateway =
        widget.gateway ??
        OllamaTutorGateway(
          idTokenProvider: widget.idTokenProvider ?? () async => null,
          refreshIdTokenProvider: widget.refreshIdTokenProvider,
          apiBaseUrl: widget.apiBaseUrl,
        );
    // The conversation gets the AI ready itself, only while it is open,
    // never at app start.
    _load();
  }

  @override
  void dispose() {
    if (widget.gateway == null) _gateway.close();
    super.dispose();
  }

  Future<TutorLearningSnapshot?> _load() async {
    try {
      final snapshot = await widget.service.load();
      if (mounted) {
        setState(() {
          _snapshot = snapshot;
          _failed = false;
        });
      }
      return snapshot;
    } on Object {
      if (mounted && _snapshot == null) setState(() => _failed = true);
      return null;
    }
  }

  /// Saves the chosen level on the device; choosing the suggested level
  /// goes back to following the learner's results.
  Future<TutorLearningSnapshot?> _chooseLevel(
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
          const SnackBar(content: TrText('Your level could not be saved.')),
        );
      }
    }
    return _load();
  }

  void _showLevelAndProgress(TutorLearningSnapshot snapshot) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.cream,
      builder: (_) => _LevelAndProgressSheet(
        snapshot: snapshot,
        onLevelChanged: _chooseLevel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    if (snapshot == null) {
      return Scaffold(
        appBar: AppBar(
          title: const TrText('AI Tutor'),
          bottom: weaveAppBarBottom,
        ),
        body: SafeArea(
          child: _failed
              ? ErrorState(
                  message: 'Your lessons could not be opened. Try again.',
                  onRetry: () {
                    setState(() => _failed = false);
                    _load();
                  },
                )
              : const Center(
                  child: InlineSpinner(label: 'Loading your lessons'),
                ),
        ),
      );
    }
    // The learner's saved choice, else what their results suggest.
    final level = snapshot.level;
    return TutorScreen(
      gateway: _gateway,
      chatStore: widget.chatStore,
      vocabularyLookup: widget.vocabularyLookup,
      level: level,
      // The Tutor answers from these lessons and at this level on its own.
      // The Learning Room and Practice Mode are not offered to learners:
      // the workbook lessons stay the Tutor's reference, and saved quiz and
      // practice results still set the level shown under the menu.
      lessons: snapshot.lessons,
      title: 'AI Tutor',
      menuEntries: [
        TutorMenuEntry(
          key: const ValueKey('tutor-level-progress'),
          icon: Icons.insights_outlined,
          label: 'Level and progress',
          onSelected: () => _showLevelAndProgress(snapshot),
        ),
      ],
    );
  }
}

/// Level and progress, behind the Tutor's menu: looked at now and then, not
/// on every visit.
class _LevelAndProgressSheet extends StatefulWidget {
  const _LevelAndProgressSheet({
    required this.snapshot,
    required this.onLevelChanged,
  });

  final TutorLearningSnapshot snapshot;
  final Future<TutorLearningSnapshot?> Function(
    TutorLearningSnapshot snapshot,
    LearnerLevel value,
  )
  onLevelChanged;

  @override
  State<_LevelAndProgressSheet> createState() => _LevelAndProgressSheetState();
}

class _LevelAndProgressSheetState extends State<_LevelAndProgressSheet> {
  late TutorLearningSnapshot _snapshot = widget.snapshot;

  Future<void> _choose(LearnerLevel value) async {
    final updated = await widget.onLevelChanged(_snapshot, value);
    if (mounted && updated != null) setState(() => _snapshot = updated);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _LevelSection(
                level: _snapshot.level,
                recommended: _snapshot.recommendedLevel,
                isChosen: _snapshot.state.chosenLevel != null,
                onChanged: _choose,
              ),
              const Divider(height: 32),
              _ProgressSection(snapshot: _snapshot),
            ],
          ),
        ),
      ),
    ),
  );
}

class _LevelSection extends StatelessWidget {
  const _LevelSection({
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
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TrText('Level', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      Text(
        isChosen
            ? context.tr(
                'You chose {level}. Your results suggest {suggested}.',
                {
                  'level': context.tr(level.label),
                  'suggested': context.tr(recommended.label),
                },
              )
            : '${context.tr('Based on your quiz and practice results: {level}.', {'level': context.tr(level.label)})} '
                  '${context.tr(level.description)}',
      ),
      const SizedBox(height: 10),
      SegmentedButton<LearnerLevel>(
        key: const ValueKey('tutor-level'),
        segments: [
          for (final value in LearnerLevel.values)
            ButtonSegment(
              value: value,
              // Never break a level name mid-word on a narrow phone.
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: TrText(value.label, maxLines: 1, softWrap: false),
              ),
            ),
        ],
        selected: {level},
        showSelectedIcon: false,
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
        ),
        onSelectionChanged: (selection) => onChanged(selection.single),
      ),
    ],
  );
}

class _ProgressSection extends StatelessWidget {
  const _ProgressSection({required this.snapshot});

  final TutorLearningSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final stats = [
      (
        'Lessons completed',
        context.tr('{done} of {total}', {
          'done': snapshot.completedLessons,
          'total': snapshot.lessons.length,
        }),
      ),
      ('Topics mastered', '${snapshot.masteredTopics}'),
      ('Topics to review', '${snapshot.topicsToReview}'),
      ('Words learned', '${snapshot.wordsLearned}'),
      ('Answers given', '${snapshot.answers.length}'),
    ];
    return Column(
      key: const ValueKey('tutor-progress'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TrText(
          'Learning progress',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final (label, value) in stats)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Expanded(child: TrText(label)),
                Text(
                  value,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        const SizedBox(height: 4),
        TrText(
          'Saved on this device.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: AppColors.gray),
        ),
      ],
    );
  }
}
