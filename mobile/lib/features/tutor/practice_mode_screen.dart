import 'dart:math';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../widgets/answer_option_tile.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_text_field.dart';
import 'learning_engine.dart';
import 'tutor_learning_service.dart';
import '../../core/localization/app_language.dart';

/// Practice Mode: quizzes made from a lesson's workbook words, with hints,
/// explanations and results saved on the device. Everything is checked by
/// the app (never by the AI), so it works offline.
class PracticeModeScreen extends StatefulWidget {
  const PracticeModeScreen({
    required this.service,
    required this.snapshot,
    required this.level,
    this.initialLesson,
    this.focusSkill,
    this.focusWords = const {},
    this.random,
    super.key,
  });

  final TutorLearningService service;
  final TutorLearningSnapshot snapshot;
  final LearnerLevel level;
  final TutorLessonRef? initialLesson;

  /// Recall practice (typing words from their meaning) when set.
  final PracticeSkill? focusSkill;

  /// Words (see [workbookWordKey]) asked first, such as missed words.
  final Set<String> focusWords;
  final Random? random;

  @override
  State<PracticeModeScreen> createState() => _PracticeModeScreenState();
}

class _PracticeModeScreenState extends State<PracticeModeScreen> {
  late final Random _random = widget.random ?? Random();
  late LearnerLevel _level = widget.level;
  late TutorLearningSnapshot _snapshot = widget.snapshot;
  final _typed = TextEditingController();

  TutorLessonRef? _lesson;
  PracticeSkill? _focusSkill;
  Set<String> _focusWords = const {};
  late PracticePlan _plan;
  List<PracticeQuestion> _questions = const [];
  final List<AnswerCheck> _checks = [];
  int _index = 0;
  int? _choice;
  AnswerCheck? _current;
  int _hintsUsed = 0;
  bool _showHint = false;
  bool _saving = false;
  bool _saved = false;
  String? _saveError;
  LearnerLevel? _levelAfter;

  bool get _finished =>
      _questions.isNotEmpty &&
      _checks.length == _questions.length &&
      _current == null;

  @override
  void initState() {
    super.initState();
    final lesson = widget.initialLesson;
    if (lesson != null) {
      _start(lesson, skill: widget.focusSkill, focusWords: widget.focusWords);
    }
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _start(
    TutorLessonRef lesson, {
    PracticeSkill? skill,
    Set<String> focusWords = const {},
  }) {
    _lesson = lesson;
    _focusSkill = skill;
    _focusWords = focusWords;
    _plan = PracticePlan.forLevel(_level, focus: skill);
    _questions = buildPracticeRound(
      words: lesson.entries,
      distractorPool: _snapshot.moduleEntries[lesson.moduleId] ?? const [],
      plan: _plan,
      focusWords: focusWords,
      random: _random,
    );
    _checks.clear();
    _index = 0;
    _choice = null;
    _current = null;
    _hintsUsed = 0;
    _showHint = false;
    _saved = false;
    _saveError = null;
    _levelAfter = null;
    _typed.clear();
  }

  bool get _canHint =>
      !_showHint &&
      _current == null &&
      (_plan.hintLimit == null || _hintsUsed < _plan.hintLimit!);

  void _submit() {
    final question = _questions[_index];
    if (!question.type.isTyped && _choice == null) return;
    setState(() {
      _current = checkPracticeAnswer(
        question,
        choice: _choice,
        typed: _typed.text,
      );
    });
  }

  Future<void> _next() async {
    final check = _current;
    if (check == null) return;
    setState(() {
      _checks.add(check);
      _current = null;
      _choice = null;
      _showHint = false;
      _typed.clear();
      if (_index < _questions.length - 1) _index++;
    });
    if (_checks.length == _questions.length) await _save();
  }

  Future<void> _save() async {
    final lesson = _lesson;
    if (lesson == null || widget.service.dictionary == null) return;
    setState(() => _saving = true);
    try {
      await widget.service.savePractice(lesson, _questions, _checks);
      final after = await widget.service.load();
      if (!mounted) return;
      setState(() {
        _saved = true;
        _snapshot = after;
        _levelAfter = after.recommendedLevel;
      });
    } on Object {
      if (mounted) {
        setState(() => _saveError = 'Your results could not be saved.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _lesson == null ? 'Practice Mode' : 'Practice: ${_lesson!.title}',
      ),
      actions: [
        PopupMenuButton<LearnerLevel>(
          key: const ValueKey('practice-level'),
          tooltip: 'Difficulty',
          icon: const Icon(Icons.tune),
          onSelected: (level) => setState(() {
            _level = level;
            final lesson = _lesson;
            if (lesson != null) {
              _start(lesson, skill: _focusSkill, focusWords: _focusWords);
            }
          }),
          itemBuilder: (_) => [
            for (final level in LearnerLevel.values)
              CheckedPopupMenuItem(
                value: level,
                checked: level == _level,
                child: Text(level.label),
              ),
          ],
        ),
      ],
      bottom: weaveAppBarBottom,
    ),
    body: SafeArea(
      child: _lesson == null
          ? _buildPicker(context)
          : _questions.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: TrText(
                  'This lesson has no workbook words to practise.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : _finished
          ? _buildResults(context)
          : _buildQuestion(context),
    ),
  );

  Widget _buildPicker(BuildContext context) {
    final lessons = [
      for (final lesson in _snapshot.lessons)
        if (lesson.entries.isNotEmpty) lesson,
    ];
    if (lessons.isEmpty) {
      return const Center(
        child: TrText('No workbook lessons to practise yet.'),
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        Text('Choose a lesson. Level: ${_level.label} — ${_level.description}'),
        const SizedBox(height: 12),
        for (final lesson in lessons)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: LearnLiteCard(
              key: ValueKey('practice-lesson-${lesson.key}'),
              onTap: () => setState(() => _start(lesson)),
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  const IconBadge(icon: Icons.quiz_outlined, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(lesson.title),
                        Text(
                          '${lesson.moduleTitle} · '
                          '${_snapshot.topicFor(lesson)?.status.label ?? ''}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildQuestion(BuildContext context) {
    final question = _questions[_index];
    final check = _current;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Question ${_index + 1} of ${_questions.length} · '
          '${question.type.label}',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: _index / _questions.length,
          minHeight: 4,
          color: AppColors.primary,
          backgroundColor: AppColors.borderSoft,
        ),
        const SizedBox(height: 16),
        Text(
          question.prompt,
          key: const ValueKey('practice-prompt'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (question.blankedForm case final blanked?) ...[
          const SizedBox(height: 8),
          Text(
            blanked,
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(letterSpacing: 3),
          ),
        ],
        const SizedBox(height: 12),
        if (question.type.isTyped)
          LearnLiteTextField(
            key: const ValueKey('practice-answer'),
            controller: _typed,
            label: 'Your answer',
            enabled: check == null,
            textInputAction: TextInputAction.done,
          )
        else
          for (var i = 0; i < question.choices.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AnswerOptionTile(
                index: i,
                label: question.choices[i],
                state: check == null
                    ? (_choice == i
                          ? AnswerOptionState.selected
                          : AnswerOptionState.idle)
                    : i == question.correctChoice
                    ? AnswerOptionState.correct
                    : i == _choice
                    ? AnswerOptionState.incorrect
                    : AnswerOptionState.disabled,
                onTap: check == null ? () => setState(() => _choice = i) : null,
              ),
            ),
        if (_showHint)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Hint: ${question.hint()}',
              key: const ValueKey('practice-hint'),
            ),
          ),
        if (check != null) ...[
          const SizedBox(height: 12),
          LearnLiteCard(
            key: const ValueKey('practice-feedback'),
            backgroundColor: check.isCorrect
                ? AppColors.successSoft
                : AppColors.lightPink,
            padding: const EdgeInsets.all(12),
            // Announced by TalkBack as soon as the answer is checked.
            child: Semantics(liveRegion: true, child: Text(check.message)),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            if (check == null)
              TextButton(
                key: const ValueKey('practice-hint-button'),
                onPressed: _canHint
                    ? () => setState(() {
                        _showHint = true;
                        _hintsUsed++;
                      })
                    : null,
                child: Text(
                  _plan.hintLimit == null
                      ? 'Hint'
                      : 'Hint (${_plan.hintLimit! - _hintsUsed} left)',
                ),
              ),
            const Spacer(),
            if (check == null)
              FilledButton(
                key: const ValueKey('practice-submit'),
                onPressed: _submit,
                child: const TrText('Submit'),
              )
            else
              FilledButton(
                key: const ValueKey('practice-next'),
                onPressed: _next,
                child: Text(
                  _checks.length + 1 == _questions.length
                      ? 'See results'
                      : 'Next question',
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildResults(BuildContext context) {
    final right = _checks.where((check) => check.isCorrect).length;
    final missed = <PracticeQuestion>[
      for (var i = 0; i < _questions.length; i++)
        if (!_checks[i].isCorrect) _questions[i],
    ];
    final levelAfter = _levelAfter;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      key: const ValueKey('practice-results'),
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'You got $right of ${_questions.length}',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        Text(
          _saving
              ? 'Saving your results…'
              : _saved
              ? 'Saved on this device.'
              : _saveError ?? 'Results are not saved for this account.',
        ),
        if (levelAfter != null && levelAfter != _level)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              levelAfter.index > _level.index
                  ? 'Your results now suggest ${levelAfter.label}. Try a '
                        'harder round!'
                  : 'Your results suggest ${levelAfter.label} for now. More '
                        'hints and easier questions will help.',
              key: const ValueKey('practice-level-change'),
            ),
          ),
        const SizedBox(height: 12),
        for (var i = 0; i < _questions.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LearnLiteCard(
              backgroundColor: _checks[i].isCorrect
                  ? AppColors.successSoft
                  : AppColors.lightPink,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_questions[i].prompt),
                  const SizedBox(height: 4),
                  Text(
                    _checks[i].message,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              key: const ValueKey('practice-retry'),
              onPressed: () => setState(
                () => _start(
                  _lesson!,
                  skill: _focusSkill,
                  focusWords: _focusWords,
                ),
              ),
              child: const TrText('Try again'),
            ),
            if (missed.isNotEmpty)
              OutlinedButton(
                key: const ValueKey('practice-missed'),
                onPressed: () => setState(
                  () => _start(
                    _lesson!,
                    skill: _focusSkill,
                    focusWords: {
                      for (final question in missed)
                        workbookWordKey(question.english, question.subanen),
                    },
                  ),
                ),
                child: const TrText('Practise the missed words'),
              ),
            OutlinedButton(
              onPressed: () => setState(() => _lesson = null),
              child: const TrText('Choose another lesson'),
            ),
          ],
        ),
      ],
    );
  }
}
