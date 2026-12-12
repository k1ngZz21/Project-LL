import 'dart:math';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../widgets/answer_option_tile.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_text_field.dart';
import '../auth/auth_models.dart';
import 'learning_engine.dart';
import 'practice_mode_screen.dart';
import 'tutor_conversation.dart';
import 'tutor_gateway.dart';
import 'tutor_learning_service.dart';
import 'tutor_screen.dart' show TutorThinkingIndicator;
import 'tutor_state.dart';
import '../../widgets/formatted_text.dart';
import '../../core/localization/app_language.dart';

/// The Learning Room: choose a workbook lesson and be taught it step by
/// step. It replaces the old Tutor Classroom and keeps what was useful from
/// it (topics from the workbook, words on a "board", the Tutor teaching and
/// answering raised hands, a quick check from workbook data).
class LearningRoomScreen extends StatelessWidget {
  const LearningRoomScreen({
    required this.service,
    required this.snapshot,
    required this.gateway,
    required this.level,
    this.tutorUnavailable,
    this.initialLesson,
    super.key,
  });

  final TutorLearningService service;
  final TutorLearningSnapshot snapshot;
  final OllamaTutorGateway gateway;
  final LearnerLevel level;

  /// Why the AI Tutor cannot be used, or null.
  final String? tutorUnavailable;

  /// Opened straight away (from a recommendation).
  final TutorLessonRef? initialLesson;

  @override
  Widget build(BuildContext context) {
    final initial = initialLesson;
    if (initial != null) return _session(initial);
    final byModule = <String, List<TutorLessonRef>>{};
    for (final lesson in snapshot.lessons) {
      byModule.putIfAbsent(lesson.moduleTitle, () => []).add(lesson);
    }
    return Scaffold(
      appBar: AppBar(
        title: const TrText('Learning Room'),
        bottom: weaveAppBarBottom,
      ),
      body: SafeArea(
        child: snapshot.lessons.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: TrText(
                    'No lessons are on this device yet.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  for (final MapEntry(key: module, value: lessons)
                      in byModule.entries) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                      child: Text(
                        module,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    for (final lesson in lessons)
                      _LessonTile(
                        lesson: lesson,
                        topic: snapshot.topicFor(lesson),
                        position: snapshot.state.positionOf(lesson.key),
                        onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(builder: (_) => _session(lesson)),
                        ),
                      ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _session(TutorLessonRef lesson) => LessonSessionScreen(
    service: service,
    snapshot: snapshot,
    lesson: lesson,
    initialPosition: lesson.completed
        ? null
        : snapshot.state.positionOf(lesson.key),
    gateway: gateway,
    level: level,
    tutorUnavailable: tutorUnavailable,
  );
}

class _LessonTile extends StatelessWidget {
  const _LessonTile({
    required this.lesson,
    required this.topic,
    required this.onTap,
    this.position,
  });

  final TutorLessonRef lesson;
  final TopicMastery? topic;

  /// Where the learner stopped in this lesson, if it is unfinished.
  final LessonPosition? position;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final status = topic?.status ?? MasteryStatus.notStarted;
    final saved = lesson.completed ? null : position;
    final resume = saved != null || (lesson.isLastOpened && !lesson.completed);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LearnLiteCard(
        key: ValueKey('learning-room-lesson-${lesson.key}'),
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            IconBadge(
              icon: lesson.completed
                  ? Icons.check_rounded
                  : resume
                  ? Icons.play_arrow_rounded
                  : Icons.menu_book_outlined,
              tone: lesson.completed ? IconBadgeTone.gold : IconBadgeTone.red,
              size: 40,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    lesson.title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (lesson.entries.isNotEmpty)
                        '${lesson.entries.length} workbook words',
                      if (saved != null)
                        'Resume at step ${saved.section + 1}: '
                            '${LessonSection.values[saved.section].label}'
                      else if (resume)
                        'Resume where you stopped'
                      else
                        status.label,
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (topic != null && topic!.words.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: topic!.progress,
                      minHeight: 4,
                      color: AppColors.success,
                      backgroundColor: AppColors.borderSoft,
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

/// One lesson in the Learning Room, taught in sections. The sections'
/// content comes from the workbook, so the lesson can be studied without
/// the AI Tutor; with it, the Tutor teaches each part and answers
/// questions about the lesson.
class LessonSessionScreen extends StatefulWidget {
  const LessonSessionScreen({
    required this.service,
    required this.snapshot,
    required this.lesson,
    required this.gateway,
    required this.level,
    this.tutorUnavailable,
    this.initialPosition,
    this.random,
    super.key,
  });

  final TutorLearningService service;
  final TutorLearningSnapshot snapshot;
  final TutorLessonRef lesson;
  final OllamaTutorGateway gateway;
  final LearnerLevel level;
  final String? tutorUnavailable;

  /// Where to resume an unfinished lesson (saved on the device).
  final LessonPosition? initialPosition;
  final Random? random;

  @override
  State<LessonSessionScreen> createState() => _LessonSessionScreenState();
}

class _LessonSessionScreenState extends State<LessonSessionScreen> {
  late final Random _random = widget.random ?? Random();
  late final LessonTutorController? _tutor;
  final _questionController = TextEditingController();
  late LearnerLevel _level = widget.level;

  late int _section = widget.initialPosition?.section ?? 0;

  /// Sections opened so far (saved, and shown as done in the bar).
  late final Set<int> _reached = {
    ...?widget.initialPosition?.reached,
    _section,
  };

  // Guided practice (workbook data only).
  PracticeQuestion? _guided;
  int? _guidedChoice;
  AnswerCheck? _guidedCheck;
  bool _guidedHint = false;

  // Comprehension check (the lesson's own quiz, checked by the database).
  late final List<int?> _answers = List.filled(
    widget.lesson.lesson.quiz.length,
    null,
  );
  QuizResult? _result;
  bool _submitting = false;
  bool _finished = false;
  String? _checkError;
  TutorLearningSnapshot? _after;

  List<LessonSection> get _sections => LessonSection.values;
  LessonSection get _current => _sections[_section];

  @override
  void initState() {
    super.initState();
    _tutor = widget.tutorUnavailable == null
        ? (LessonTutorController(
            gateway: widget.gateway,
            lessonTitle: widget.lesson.title,
            lessonEntries: widget.lesson.entries,
            language: 'English',
            level: widget.level,
          )..addListener(_changed))
        : null;
    _newGuidedQuestion();
    _savePosition();
    // Records the lesson as started, so it can be resumed from the list.
    widget.service.auth
        .startModuleLesson(widget.lesson.moduleId, widget.lesson.lessonIndex)
        .then((_) {}, onError: (Object _) {});
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tutor?.removeListener(_changed);
    _tutor?.dispose();
    _questionController.dispose();
    super.dispose();
  }

  void _newGuidedQuestion() {
    final round = buildPracticeRound(
      words: widget.lesson.entries,
      distractorPool:
          widget.snapshot.moduleEntries[widget.lesson.moduleId] ?? const [],
      plan: const PracticePlan(
        questionCount: 1,
        types: [PracticeQuestionType.multipleChoice],
        hintLimit: null,
      ),
      random: _random,
    );
    _guided = round.isEmpty ? null : round.first;
    _guidedChoice = null;
    _guidedCheck = null;
    _guidedHint = false;
  }

  void _goTo(int section) {
    if (section < 0 || section >= _sections.length) return;
    setState(() {
      _section = section;
      _reached.add(section);
    });
    _savePosition();
  }

  /// Saves the section on the device, so the lesson reopens here after the
  /// app restarts. A failed save only loses the position, never progress.
  void _savePosition() {
    if (_finished) return;
    widget.service
        .savePosition(widget.lesson, _section, _reached)
        .then((_) {}, onError: (Object _) {});
  }

  /// The lesson is done: it is no longer offered as "continue".
  Future<void> _forgetPosition() async {
    try {
      await widget.service.finishLesson(widget.lesson);
    } on Object {
      // Only the "continue" shortcut is affected.
    }
  }

  Future<void> _teach() async {
    final tutor = _tutor;
    if (tutor == null) return;
    await tutor.ask(
      lessonStepPrompt(_current.tutorStep, widget.lesson.title, tutor.language),
      step: _current.tutorStep,
    );
  }

  Future<void> _quick(String step) async {
    final tutor = _tutor;
    if (tutor == null) return;
    await tutor.ask(
      lessonStepPrompt(step, widget.lesson.title, tutor.language),
      step: step,
    );
  }

  Future<void> _askQuestion() async {
    final tutor = _tutor;
    final question = _questionController.text.trim();
    if (tutor == null || question.isEmpty || tutor.isSending) return;
    _questionController.clear();
    FocusScope.of(context).unfocus();
    await tutor.ask(question, step: 'question');
  }

  Future<void> _submitCheck() async {
    if (_submitting || _answers.any((answer) => answer == null)) return;
    setState(() {
      _submitting = true;
      _checkError = null;
    });
    try {
      final result = await widget.service.auth.submitLessonQuiz(
        widget.lesson.moduleId,
        widget.lesson.lessonIndex,
        [for (final answer in _answers) answer!],
      );
      await _forgetPosition();
      final after = await widget.service.load();
      if (!mounted) return;
      setState(() {
        _result = result;
        _after = after;
        _finished = true;
      });
    } on Object {
      if (mounted) {
        setState(
          () => _checkError = 'Your answers could not be saved. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _finishWithoutCheck() async {
    setState(() => _submitting = true);
    try {
      await widget.service.auth.completeModuleLesson(
        widget.lesson.moduleId,
        widget.lesson.lessonIndex,
      );
      await _forgetPosition();
      final after = await widget.service.load();
      if (!mounted) return;
      setState(() {
        _after = after;
        _finished = true;
      });
    } on Object {
      if (mounted) {
        setState(
          () => _checkError = 'The lesson could not be saved. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _explainMistake(QuizResultQuestion question) {
    final tutor = _tutor;
    if (tutor == null) return;
    final chosen = question.choices[question.selectedAnswerIndex];
    final right = question.choices[question.correctAnswerIndex];
    tutor.ask(
      'In the check, "${question.question}" I chose "$chosen", but the '
      'workbook answer is "$right". Please explain why.',
      step: 'feedback',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.lesson.title, overflow: TextOverflow.ellipsis),
          Text(
            '${widget.lesson.moduleTitle} · ${_level.label}',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: AppColors.gray),
          ),
        ],
      ),
      actions: [
        PopupMenuButton<String>(
          key: const ValueKey('lesson-options'),
          tooltip: 'Lesson options',
          onSelected: (value) => setState(() {
            switch (value) {
              case 'easier':
                _level = _level.easier;
              case 'harder':
                _level = _level.harder;
              default:
                _tutor?.language = value;
            }
            _tutor?.level = _level;
          }),
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: 'easier',
              child: TrText('Explain more simply'),
            ),
            const PopupMenuItem(
              value: 'harder',
              child: TrText('Make it harder'),
            ),
            const PopupMenuDivider(),
            for (final language in tutorLanguages)
              CheckedPopupMenuItem(
                value: language,
                checked: _tutor?.language == language,
                enabled: _tutor != null,
                child: Text('Tutor speaks $language'),
              ),
          ],
        ),
      ],
      bottom: weaveAppBarBottom,
    ),
    body: SafeArea(
      child: _finished ? _buildCompletion(context) : _buildLesson(context),
    ),
  );

  Widget _buildLesson(BuildContext context) => Column(
    children: [
      _SectionBar(
        sections: _sections,
        current: _section,
        reached: _reached,
        onSelected: _result == null ? _goTo : null,
      ),
      Expanded(
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            Text(
              'Step ${_section + 1} of ${_sections.length}: ${_current.label}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            _buildSection(context),
            const SizedBox(height: 16),
            _buildTutorPanel(context),
          ],
        ),
      ),
      _buildNavigation(),
    ],
  );

  Widget _buildNavigation() => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        children: [
          if (_section > 0)
            OutlinedButton(
              onPressed: () => _goTo(_section - 1),
              child: const TrText('Back'),
            ),
          const Spacer(),
          if (_current != LessonSection.check)
            FilledButton(
              key: const ValueKey('lesson-next'),
              onPressed: () => _goTo(_section + 1),
              child: Text(
                _section == _sections.length - 2
                    ? 'Start the check'
                    : 'Next: ${_sections[_section + 1].label}',
              ),
            ),
        ],
      ),
    ),
  );

  Widget _buildSection(BuildContext context) {
    final lesson = widget.lesson;
    final words = lesson.entries;
    switch (_current) {
      case LessonSection.introduction:
        return LearnLiteCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TrText(
                'In this lesson you will:',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              for (final objective in lessonObjectives(lesson))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• $objective'),
                ),
              if (words.isNotEmpty) ...[
                const SizedBox(height: 10),
                TrText(
                  'Key meanings',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final word in words)
                      Chip(label: Text(word.english.trim())),
                  ],
                ),
              ] else ...[
                const SizedBox(height: 10),
                FormattedText(lesson.lesson.content, selectable: false),
              ],
            ],
          ),
        );
      case LessonSection.explanation:
        if (words.isEmpty) {
          return LearnLiteCard(
            child: FormattedText(lesson.lesson.content, selectable: false),
          );
        }
        return Column(
          children: [
            for (final word in words)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: LearnLiteCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        word.subanen.trim(),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: AppColors.primary),
                      ),
                      Text('English: ${word.english.trim()}'),
                      if (word.bisaya.trim().isNotEmpty)
                        Text('Cebuano: ${word.bisaya.trim()}'),
                      if (word.notes.trim().isNotEmpty)
                        Text(
                          'Note: ${word.notes.trim()}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      const SizedBox(height: 4),
                      Text(
                        word.reviewStatus.trim().isEmpty
                            ? 'Pending review'
                            : word.reviewStatus.trim(),
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: AppColors.goldDeep),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      case LessonSection.examples:
        final noted = [
          for (final word in words)
            if (word.notes.trim().isNotEmpty) word,
        ];
        return LearnLiteCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TrText(
                'Say each word out loud, then think of a moment you would '
                'use it.',
              ),
              const SizedBox(height: 8),
              for (final word in words.take(6))
                Text(
                  '• "${word.subanen.trim()}" — when you mean '
                  '"${word.english.trim()}".',
                ),
              for (final word in noted)
                Text('• ${word.subanen.trim()}: ${word.notes.trim()}'),
              const SizedBox(height: 8),
              Text(
                _tutor == null
                    ? 'The AI Tutor can give everyday examples when it is '
                          'available.'
                    : 'Ask the Tutor below for everyday examples.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        );
      case LessonSection.guided:
        return _buildGuided(context);
      case LessonSection.summary:
        return LearnLiteCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (words.isEmpty)
                FormattedText(lesson.lesson.content, selectable: false)
              else
                for (final word in words)
                  Text('• ${word.subanen.trim()} = ${word.english.trim()}'),
              const SizedBox(height: 8),
              const TrText(
                'These words come from the LearnLite workbook and are '
                'pending review by a fluent Subanen speaker.',
              ),
            ],
          ),
        );
      case LessonSection.check:
        return _buildCheck(context);
    }
  }

  Widget _buildGuided(BuildContext context) {
    final question = _guided;
    if (question == null) {
      return const LearnLiteCard(
        child: TrText('This lesson has no workbook words to practise.'),
      );
    }
    final check = _guidedCheck;
    return LearnLiteCard(
      key: const ValueKey('guided-practice'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(question.prompt, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          for (var i = 0; i < question.choices.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: AnswerOptionTile(
                index: i,
                label: question.choices[i],
                state: check == null
                    ? (_guidedChoice == i
                          ? AnswerOptionState.selected
                          : AnswerOptionState.idle)
                    : i == question.correctChoice
                    ? AnswerOptionState.correct
                    : i == _guidedChoice
                    ? AnswerOptionState.incorrect
                    : AnswerOptionState.disabled,
                onTap: check == null
                    ? () => setState(() => _guidedChoice = i)
                    : null,
              ),
            ),
          if (_guidedHint && check == null) Text('Hint: ${question.hint()}'),
          // Announced by TalkBack as soon as the answer is checked.
          if (check != null)
            Semantics(
              key: const ValueKey('learning-room-feedback'),
              liveRegion: true,
              child: Text(check.message),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              if (check == null) ...[
                TextButton(
                  onPressed: () => setState(() => _guidedHint = true),
                  child: const TrText('Hint'),
                ),
                FilledButton(
                  key: const ValueKey('guided-check'),
                  onPressed: _guidedChoice == null
                      ? null
                      : () => setState(
                          () => _guidedCheck = checkPracticeAnswer(
                            question,
                            choice: _guidedChoice,
                          ),
                        ),
                  child: const TrText('Check'),
                ),
              ] else
                OutlinedButton(
                  onPressed: () => setState(_newGuidedQuestion),
                  child: const TrText('Another question'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCheck(BuildContext context) {
    final quiz = widget.lesson.lesson.quiz;
    if (quiz.isEmpty) {
      return LearnLiteCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TrText('This lesson has no check questions.'),
            if (_checkError case final error?) Text(error),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _submitting ? null : _finishWithoutCheck,
              child: const TrText('Finish the lesson'),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const TrText(
          'Answer every question. Your answers are checked on this device '
          'against the workbook.',
        ),
        const SizedBox(height: 8),
        for (var q = 0; q < quiz.length; q++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: LearnLiteCard(
              key: ValueKey('check-question-$q'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${q + 1}. ${quiz[q].question}'),
                  const SizedBox(height: 6),
                  for (var i = 0; i < quiz[q].choices.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: AnswerOptionTile(
                        index: i,
                        label: quiz[q].choices[i],
                        state: _answers[q] == i
                            ? AnswerOptionState.selected
                            : AnswerOptionState.idle,
                        onTap: () => setState(() => _answers[q] = i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (_checkError case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(error),
          ),
        FilledButton(
          key: const ValueKey('check-submit'),
          onPressed: _submitting || _answers.any((answer) => answer == null)
              ? null
              : _submitCheck,
          child: Text(_submitting ? 'Checking…' : 'Submit answers'),
        ),
      ],
    );
  }

  Widget _buildCompletion(BuildContext context) {
    final result = _result;
    final after = _after;
    final topic = after?.topics.firstWhere(
      (t) => t.lesson.key == widget.lesson.key,
      orElse: () => after.topics.first,
    );
    final recommendation = after?.next;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      key: const ValueKey('lesson-complete'),
      padding: const EdgeInsets.all(16),
      children: [
        TrText(
          'Lesson complete',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        if (result != null) ...[
          Text(
            'You got ${result.correctAnswers} of ${result.totalQuestions} '
            '(${result.score}%).',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          for (final question in result.questions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: LearnLiteCard(
                backgroundColor:
                    question.selectedAnswerIndex == question.correctAnswerIndex
                    ? AppColors.successSoft
                    : AppColors.lightPink,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(question.question),
                    const SizedBox(height: 4),
                    if (question.selectedAnswerIndex ==
                        question.correctAnswerIndex)
                      Text(
                        'Correct: ${question.choices[question.correctAnswerIndex]}',
                      )
                    else ...[
                      Text(
                        'Your answer: '
                        '${question.choices[question.selectedAnswerIndex]}',
                      ),
                      Text(
                        'Workbook answer: '
                        '${question.choices[question.correctAnswerIndex]}',
                      ),
                      if (_tutor != null)
                        TextButton(
                          onPressed: _tutor.isSending
                              ? null
                              : () => _explainMistake(question),
                          child: const TrText('Ask the Tutor why'),
                        ),
                    ],
                    if (question.explanation case final explanation?)
                      Text(
                        explanation,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
        ],
        if (topic != null)
          Text(
            'Topic status: ${topic.status.label}. '
            '${topic.masteredWords} of ${topic.words.length} words known.',
          ),
        const SizedBox(height: 12),
        if (recommendation != null)
          LearnLiteCard(
            backgroundColor: AppColors.goldSoft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Recommended next: ${recommendation.title}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(recommendation.reason),
              ],
            ),
          ),
        const SizedBox(height: 12),
        if (_tutor != null) _buildTutorPanel(context),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (widget.lesson.entries.isNotEmpty && after != null)
              FilledButton(
                key: const ValueKey('lesson-practice'),
                onPressed: () => Navigator.of(context).pushReplacement(
                  MaterialPageRoute<void>(
                    builder: (_) => PracticeModeScreen(
                      service: widget.service,
                      snapshot: after,
                      level: _level,
                      initialLesson: widget.lesson,
                      focusWords: {
                        for (final word in topic?.weakWords ?? <WordMastery>[])
                          workbookWordKey(word.english, word.subanen),
                      },
                    ),
                  ),
                ),
                child: const TrText('Practise these words'),
              ),
            if (result != null && result.score < 100)
              OutlinedButton(
                onPressed: () => setState(() {
                  _finished = false;
                  _result = null;
                  _answers.fillRange(0, _answers.length, null);
                }),
                child: const TrText('Retry the check'),
              ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const TrText('Back to lessons'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTutorPanel(BuildContext context) {
    final tutor = _tutor;
    if (tutor == null) {
      return LearnLiteCard(
        key: const ValueKey('lesson-tutor-unavailable'),
        backgroundColor: AppColors.lightPink,
        padding: const EdgeInsets.all(12),
        child: Text(
          '${widget.tutorUnavailable ?? ''} You can still study this lesson '
          'from the workbook.',
        ),
      );
    }
    // During the check the Tutor waits, so it cannot give answers away.
    final inCheck = _current == LessonSection.check && !_finished;
    return LearnLiteCard(
      key: const ValueKey('lesson-tutor'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.forum_outlined, color: AppColors.primary),
              const SizedBox(width: 8),
              TrText(
                'Your Tutor',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final entry in tutor.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                entry.fromLearner
                    ? 'You: ${entry.text}'
                    : formattedPlain(entry.text),
                style: entry.isNotice
                    ? Theme.of(context).textTheme.bodySmall
                          ?.copyWith(fontStyle: FontStyle.italic)
                    : entry.fromLearner
                    ? const TextStyle(fontWeight: FontWeight.w600)
                    : null,
              ),
            ),
          if (tutor.isSending && tutor.streamingText.isNotEmpty)
            Text(
              tutor.streamingText,
              key: const ValueKey('lesson-tutor-streaming'),
            )
          else if (tutor.isSending)
            TutorThinkingIndicator(isSlow: tutor.isSlow),
          if (tutor.isSending)
            TextButton.icon(
              onPressed: tutor.stop,
              icon: const Icon(Icons.stop_circle_outlined),
              label: const TrText('Stop'),
            ),
          if (tutor.error case final error? when !tutor.isSending) ...[
            Text(error),
            if (tutor.canRetry)
              TextButton.icon(
                onPressed: tutor.retry,
                icon: const Icon(Icons.refresh),
                label: const TrText('Try again'),
              ),
          ],
          if (inCheck)
            const TrText(
              'The Tutor waits while you take the check. Ask it about your '
              'answers afterwards.',
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (!_finished)
                  FilledButton.tonal(
                    key: const ValueKey('lesson-teach'),
                    onPressed: tutor.isSending ? null : _teach,
                    child: Text('Teach me: ${_current.label}'),
                  ),
                if (tutor.entries.isNotEmpty) ...[
                  OutlinedButton(
                    onPressed: tutor.isSending ? null : () => _quick('simpler'),
                    child: const TrText('Simpler, please'),
                  ),
                  OutlinedButton(
                    onPressed: tutor.isSending ? null : () => _quick('example'),
                    child: const TrText('Another example'),
                  ),
                ],
                if (_current == LessonSection.guided)
                  OutlinedButton(
                    onPressed: tutor.isSending ? null : () => _quick('hint'),
                    child: const TrText('Hint from the Tutor'),
                  ),
                if (tutor.lastReplyTruncated && !tutor.isSending)
                  OutlinedButton(
                    onPressed: () => tutor.ask(
                      continuePrompt(tutor.language),
                      step: 'question',
                    ),
                    child: const TrText('Continue the answer'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: LearnLiteTextField(
                    key: const ValueKey('lesson-question-input'),
                    controller: _questionController,
                    label: 'Ask about this lesson',
                    hint: 'English, Cebuano or Filipino',
                    maxLines: 2,
                    maxLength: 4000,
                    textInputAction: TextInputAction.send,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  key: const ValueKey('lesson-question-send'),
                  tooltip: 'Ask the Tutor',
                  onPressed: tutor.isSending ? null : _askQuestion,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SectionBar extends StatelessWidget {
  const _SectionBar({
    required this.sections,
    required this.current,
    required this.reached,
    required this.onSelected,
  });

  final List<LessonSection> sections;
  final int current;
  final Set<int> reached;
  final ValueChanged<int>? onSelected;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 52,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: sections.length,
      separatorBuilder: (_, _) => const SizedBox(width: 6),
      itemBuilder: (context, index) => ChoiceChip(
        key: ValueKey('lesson-section-$index'),
        avatar: reached.contains(index) && index != current
            ? const Icon(Icons.check, size: 16)
            : null,
        label: Text('${index + 1}. ${sections[index].label}'),
        selected: index == current,
        onSelected: onSelected == null ? null : (_) => onSelected!(index),
      ),
    ),
  );
}
