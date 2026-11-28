import 'dart:math';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/avatar_design.dart';
import '../../core/vocabulary_context.dart';
import '../../widgets/answer_option_tile.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_text_field.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/subanen_avatar.dart';
import '../auth/auth_models.dart';
import '../content/local_vocabulary.dart';
import 'classroom_lessons.dart';
import 'tutor_gateway.dart';

/// The drawn teacher who stands at the Classroom board.
const classroomTeacherDesign = AvatarDesign(
  hairStyle: 1,
  outfitColor: 0,
  pattern: AvatarPattern.diamond,
  background: 1,
  beads: true,
  earrings: true,
  headCloth: true,
);

/// The Tutor Classroom: pick a workbook topic, see its words on the board,
/// have the AI Tutor teach it, raise your hand with a question, and take a
/// quick check.
///
/// The board and the quick check use workbook data only, so they work for
/// guests and without the classroom computer. Only "Teach this lesson" and
/// "Raise your hand" need the AI Tutor.
class ClassroomScreen extends StatefulWidget {
  const ClassroomScreen({
    required this.isGuest,
    required this.loadVocabulary,
    this.idTokenProvider,
    this.onSignIn,
    this.apiBaseUrl,
    this.gateway,
    this.random,
    super.key,
  });

  final bool isGuest;
  final Future<List<LocalVocabularyEntry>> Function() loadVocabulary;
  final Future<String?> Function()? idTokenProvider;
  final VoidCallback? onSignIn;
  final String? apiBaseUrl;

  /// For tests; by default the screen makes its own gateway.
  final OllamaTutorGateway? gateway;
  final Random? random;

  @override
  State<ClassroomScreen> createState() => _ClassroomScreenState();
}

class _ClassroomScreenState extends State<ClassroomScreen> {
  late final OllamaTutorGateway _gateway;
  late final Random _random;
  final _questionController = TextEditingController();
  final _scrollController = ScrollController();

  List<ClassroomTopic>? _topics;
  String? _loadError;
  ClassroomTopic? _topic;
  String _language = 'English';

  final List<TutorMessage> _conversation = [];
  final List<_ClassMessage> _messages = [];
  bool _isAsking = false;
  String? _askError;
  ({String prompt, bool teach})? _failedRequest;

  QuickCheckQuestion? _quiz;
  int? _picked;
  int _correct = 0;
  int _answered = 0;

  bool get _ownsGateway => widget.gateway == null;

  @override
  void initState() {
    super.initState();
    _random = widget.random ?? Random();
    _gateway =
        widget.gateway ??
        OllamaTutorGateway(
          idTokenProvider: widget.idTokenProvider ?? () async => null,
          apiBaseUrl: widget.apiBaseUrl,
        );
    _load();
  }

  @override
  void dispose() {
    _questionController.dispose();
    _scrollController.dispose();
    if (_ownsGateway) _gateway.close();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final entries = await widget.loadVocabulary();
      if (!mounted) return;
      setState(() {
        _topics = buildClassroomTopics(entries);
        _loadError = null;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _topics = const [];
        _loadError = 'The workbook lessons could not be opened. Try again.';
      });
    }
  }

  /// Why the AI parts are unavailable, or null when they can be used.
  String? get _tutorUnavailable {
    if (widget.isGuest) {
      return 'Sign in with a verified LearnLite account to hear the AI '
          'Tutor teach. The board and quick check still work.';
    }
    return _gateway.configurationMessage;
  }

  void _enter(ClassroomTopic topic) {
    setState(() {
      _topic = topic;
      _conversation.clear();
      _messages.clear();
      _askError = null;
      _failedRequest = null;
      _correct = 0;
      _answered = 0;
      _nextQuiz(first: true);
    });
  }

  void _leave() {
    if (_isAsking) return;
    setState(() {
      _topic = null;
      _quiz = null;
    });
  }

  void _nextQuiz({bool first = false}) {
    final topic = _topic;
    if (topic == null) return;
    final quiz = buildQuickCheck(
      topic,
      otherTopics: _topics ?? const [],
      random: _random,
      avoidSubanen: first ? null : _quiz?.subanen,
    );
    void apply() {
      _quiz = quiz;
      _picked = null;
    }

    if (first) {
      apply();
    } else {
      setState(apply);
    }
  }

  void _answer(int index) {
    final quiz = _quiz;
    if (quiz == null || _picked != null) return;
    setState(() {
      _picked = index;
      _answered++;
      if (index == quiz.correctIndex) _correct++;
    });
  }

  Future<void> _teach() async {
    final topic = _topic;
    if (topic == null) return;
    await _ask(teachLessonPrompt(topic.title, _language), teach: true);
  }

  Future<void> _raiseHand() async {
    final question = _questionController.text.trim();
    // While the Tutor is answering, the typed question is kept, not sent.
    if (question.isEmpty || _isAsking) return;
    _questionController.clear();
    FocusScope.of(context).unfocus();
    await _ask(question, teach: false);
  }

  Future<void> _retry() async {
    final failed = _failedRequest;
    if (failed == null) return;
    await _ask(failed.prompt, teach: failed.teach, isRetry: true);
  }

  Future<void> _ask(
    String prompt, {
    required bool teach,
    bool isRetry = false,
  }) async {
    final topic = _topic;
    if (topic == null || _isAsking || _tutorUnavailable != null) return;
    setState(() {
      _isAsking = true;
      _askError = null;
      _failedRequest = null;
      if (!isRetry) {
        _messages.add(_ClassMessage(fromTeacher: false, text: prompt));
      }
    });
    _scrollToEnd();

    final history = _conversation.length > 9
        ? _conversation.sublist(_conversation.length - 9)
        : List<TutorMessage>.of(_conversation);
    final request = [
      ...history,
      TutorMessage(role: TutorMessageRole.user, content: prompt),
    ];
    // The topic's board words, with the ones closest to a question first.
    final related = teach
        ? topic.boardWords
        : {
            ...relevantVocabulary(prompt, topic.entries, limit: 12),
            ...topic.boardWords,
          }.take(12).toList();

    try {
      final reply = await _gateway.sendMessages(
        request,
        context: tutorContext(related),
        classroomTopic: topic.title,
        language: _language,
      );
      if (!mounted || _topic != topic) return;
      setState(() {
        _conversation
          ..clear()
          ..addAll(request)
          ..add(
            TutorMessage(
              role: TutorMessageRole.assistant,
              content: reply.content,
            ),
          );
        _messages.add(_ClassMessage(fromTeacher: true, text: reply.content));
      });
    } on TutorFailure catch (error) {
      _fail(error.message, prompt, teach);
    } on AuthFailure catch (error) {
      _fail(error.message, prompt, teach);
    } finally {
      if (mounted) {
        setState(() => _isAsking = false);
        _scrollToEnd();
      }
    }
  }

  void _fail(String message, String prompt, bool teach) {
    if (!mounted) return;
    setState(() {
      _askError = message;
      _failedRequest = (prompt: prompt, teach: teach);
    });
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final topic = _topic;
    return PopScope(
      canPop: topic == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(topic == null ? 'Tutor Classroom' : topic.title),
          leading: topic == null
              ? null
              : IconButton(
                  tooltip: 'Back to lessons',
                  onPressed: _isAsking ? null : _leave,
                  icon: const Icon(Icons.arrow_back),
                ),
          bottom: weaveAppBarBottom,
        ),
        body: SafeArea(
          child: topic == null ? _buildLobby(context) : _buildLesson(context),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- lobby

  Widget _buildLobby(BuildContext context) {
    final topics = _topics;
    if (topics == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: const [
          Skeleton(
            key: ValueKey('classroom-skeleton'),
            label: 'Loading the Classroom',
            child: SkeletonCard(height: 190, maxLines: 4),
          ),
          SizedBox(height: 20),
          SkeletonGrid(label: 'Loading lessons'),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        const _Chalkboard(
          heading: 'Welcome to class!',
          lines: [
            'Pick a lesson from the workbook.',
            'Your Tutor will teach it at the board.',
          ],
          speech: 'Maayong adlaw! Choose a desk and let us begin.',
        ),
        const SizedBox(height: 20),
        Text(
          "Choose today's lesson",
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 10),
        if (_loadError case final error?)
          _Notice(
            icon: Icons.error_outline,
            message: error,
            action: TextButton(
              onPressed: _load,
              child: const Text('Try again'),
            ),
          )
        else if (topics.isEmpty)
          const _Notice(
            icon: Icons.menu_book_outlined,
            message:
                'No workbook lessons with Subanen words are available yet.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 640 ? 3 : 2;
              const gap = 12.0;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final (index, topic) in topics.indexed)
                    SizedBox(
                      width: width,
                      child: _Desk(
                        key: ValueKey('classroom-topic-$index'),
                        number: index + 1,
                        topic: topic,
                        onTap: () => _enter(topic),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  // --------------------------------------------------------------- lesson

  Widget _buildLesson(BuildContext context) {
    final topic = _topic!;
    final unavailable = _tutorUnavailable;
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            children: [
              _Chalkboard(
                heading: topic.title,
                lines: [
                  for (final entry in topic.boardWords)
                    '${entry.subanen.trim()}  =  ${entry.english.trim()}',
                ],
                footnote: 'Workbook words, pending review by a fluent speaker.',
                speech: _messages.isEmpty
                    ? 'Here are the words for today. Shall I teach them?'
                    : null,
              ),
              const SizedBox(height: 14),
              _LanguagePicker(
                value: _language,
                enabled: !_isAsking,
                onChanged: (language) => setState(() => _language = language),
              ),
              const SizedBox(height: 10),
              if (unavailable != null)
                _Notice(
                  icon: Icons.info_outline,
                  message: unavailable,
                  action: widget.isGuest && widget.onSignIn != null
                      ? TextButton(
                          onPressed: widget.onSignIn,
                          child: const Text('Sign in'),
                        )
                      : null,
                )
              else
                FilledButton.icon(
                  key: const ValueKey('classroom-teach'),
                  onPressed: _isAsking ? null : _teach,
                  icon: const Icon(Icons.co_present_rounded),
                  label: Text(
                    _messages.isEmpty ? 'Teach this lesson' : 'Teach it again',
                  ),
                ),
              const SizedBox(height: 16),
              for (final message in _messages) _ClassBubble(message: message),
              if (_isAsking)
                const _TeacherThinking()
              else if (_askError case final error?)
                _Notice(
                  icon: Icons.cloud_off_outlined,
                  message: error,
                  action: _failedRequest == null
                      ? null
                      : TextButton.icon(
                          key: const ValueKey('classroom-retry'),
                          onPressed: _retry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try again'),
                        ),
                ),
              const SizedBox(height: 8),
              _buildQuickCheck(context),
            ],
          ),
        ),
        if (unavailable == null) _buildRaiseHand(context),
      ],
    );
  }

  Widget _buildQuickCheck(BuildContext context) {
    final quiz = _quiz;
    final theme = Theme.of(context);
    return LearnLiteCard(
      key: const ValueKey('classroom-quick-check'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.quiz_outlined, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Quick check', style: theme.textTheme.titleMedium),
              ),
              if (_answered > 0)
                Text(
                  '$_correct / $_answered',
                  key: const ValueKey('classroom-score'),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: AppColors.goldDeep,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (quiz == null)
            const Text('This lesson needs more words for a quick check.')
          else ...[
            Text(
              'What does "${quiz.subanen}" mean?',
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            for (final (index, choice) in quiz.choices.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AnswerOptionTile(
                  key: ValueKey('classroom-choice-$index'),
                  index: index,
                  label: choice,
                  state: _choiceState(quiz, index),
                  onTap: _picked == null ? () => _answer(index) : null,
                ),
              ),
            if (_picked case final picked?) ...[
              Text(
                picked == quiz.correctIndex
                    ? 'Correct! Mahusay!'
                    : 'Not quite. "${quiz.subanen}" means "${quiz.answer}".',
                style: TextStyle(
                  color: picked == quiz.correctIndex
                      ? AppColors.success
                      : AppColors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('classroom-next-question'),
                onPressed: _nextQuiz,
                icon: const Icon(Icons.arrow_forward),
                label: const Text('Next question'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  AnswerOptionState _choiceState(QuickCheckQuestion quiz, int index) {
    final picked = _picked;
    if (picked == null) return AnswerOptionState.idle;
    if (index == quiz.correctIndex) return AnswerOptionState.correct;
    if (index == picked) return AnswerOptionState.incorrect;
    return AnswerOptionState.disabled;
  }

  Widget _buildRaiseHand(BuildContext context) => Material(
    color: AppColors.white,
    elevation: 6,
    shadowColor: AppColors.shadow.withValues(alpha: 0.25),
    borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: LearnLiteTextField(
              key: const ValueKey('classroom-question-input'),
              controller: _questionController,
              label: 'Raise your hand',
              hint: 'Ask about this lesson',
              enabled: true,
              maxLines: 2,
              maxLength: 500,
              textInputAction: TextInputAction.newline,
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            key: const ValueKey('classroom-ask'),
            tooltip: 'Ask the Tutor',
            onPressed: _isAsking ? null : _raiseHand,
            icon: const Icon(Icons.pan_tool_alt_rounded),
          ),
        ],
      ),
    ),
  );
}

// ------------------------------------------------------------- pieces

class _ClassMessage {
  const _ClassMessage({required this.fromTeacher, required this.text});

  final bool fromTeacher;
  final String text;
}

/// The board at the front of the room, with the teacher beside it.
class _Chalkboard extends StatelessWidget {
  const _Chalkboard({
    required this.heading,
    required this.lines,
    this.footnote,
    this.speech,
  });

  final String heading;
  final List<String> lines;
  final String? footnote;
  final String? speech;

  @override
  Widget build(BuildContext context) {
    const chalk = AppColors.cream;
    final theme = Theme.of(context);
    final board = Container(
      decoration: BoxDecoration(
        color: AppColors.charcoal,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.goldDeep, width: 6),
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: theme.textTheme.titleLarge?.copyWith(
              color: AppColors.gold,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Container(height: 2, width: 64, color: AppColors.primary),
          const SizedBox(height: 10),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                line,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: chalk,
                  height: 1.3,
                ),
              ),
            ),
          if (footnote case final note?) ...[
            const SizedBox(height: 6),
            Text(
              note,
              style: theme.textTheme.labelSmall?.copyWith(
                color: chalk.withValues(alpha: 0.7),
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
        ],
      ),
    );
    return Semantics(
      container: true,
      label: 'Classroom board',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          board,
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const SubanenAvatar(design: classroomTeacherDesign, size: 72),
              const SizedBox(width: 10),
              if (speech case final words?)
                Flexible(child: _SpeechBubble(text: words))
              else
                Text(
                  'Your Tutor',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: AppColors.inkSoft,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SpeechBubble extends StatelessWidget {
  const _SpeechBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 18),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.goldSoft,
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(18),
        topRight: Radius.circular(18),
        bottomRight: Radius.circular(18),
        bottomLeft: Radius.circular(4),
      ),
      border: Border.all(color: AppColors.gold),
    ),
    child: Text(text),
  );
}

class _Desk extends StatelessWidget {
  const _Desk({
    required this.number,
    required this.topic,
    required this.onTap,
    super.key,
  });

  final int number;
  final ClassroomTopic topic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LearnLiteCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.white,
                child: Text(
                  '$number',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Spacer(),
              const Icon(Icons.chair_alt_outlined, color: AppColors.goldDeep),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            topic.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            '${topic.entries.length} words',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.inkSoft,
            ),
          ),
        ],
      ),
    );
  }
}

class _LanguagePicker extends StatelessWidget {
  const _LanguagePicker({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String value;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text('Teach in:', style: Theme.of(context).textTheme.labelLarge),
      for (final language in tutorLanguages)
        ChoiceChip(
          key: ValueKey('classroom-language-$language'),
          label: Text(language),
          selected: value == language,
          onSelected: enabled ? (_) => onChanged(language) : null,
        ),
    ],
  );
}

class _ClassBubble extends StatelessWidget {
  const _ClassBubble({required this.message});

  final _ClassMessage message;

  @override
  Widget build(BuildContext context) {
    if (!message.fromTeacher) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 480),
          margin: const EdgeInsets.only(bottom: 12, left: 40),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.pan_tool_alt_rounded,
                size: 18,
                color: AppColors.gold,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message.text,
                  style: const TextStyle(color: AppColors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SubanenAvatar(design: classroomTeacherDesign, size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.borderSoft),
                boxShadow: AppShadows.card,
              ),
              child: SelectableText(
                message.text,
                style: const TextStyle(color: AppColors.ink, height: 1.45),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TeacherThinking extends StatelessWidget {
  const _TeacherThinking();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        SubanenAvatar(design: classroomTeacherDesign, size: 40),
        SizedBox(width: 10),
        SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.primary,
          ),
        ),
        SizedBox(width: 10),
        Flexible(child: Text('Your Tutor is preparing the lesson…')),
      ],
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.message, this.action});

  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: LearnLiteCard(
      backgroundColor: AppColors.lightPink,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
            ],
          ),
          if (action case final button?) ...[const SizedBox(height: 6), button],
        ],
      ),
    ),
  );
}
