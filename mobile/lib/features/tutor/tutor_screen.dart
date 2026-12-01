import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../widgets/async_states.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_text_field.dart';
import '../../core/vocabulary_context.dart';
import '../auth/auth_models.dart';
import '../content/local_vocabulary.dart';
import 'learning_engine.dart';
import 'tutor_availability.dart';
import 'tutor_conversation.dart';
import 'tutor_gateway.dart';

/// Ask Your Tutor: a free conversation with the AI Tutor.
///
/// It keeps the conversation (and the current lesson, when opened from the
/// Learning Room) as context, streams replies, can be stopped, and offers
/// to continue a reply that was cut off.
class TutorScreen extends StatefulWidget {
  const TutorScreen({
    required this.isGuest,
    this.idTokenProvider,
    this.onSignIn,
    this.apiBaseUrl,
    this.vocabularyLookup,
    this.gateway,
    this.level,
    this.lessonTitle,
    this.lessonEntries = const [],
    super.key,
  });

  final bool isGuest;
  final Future<String?> Function()? idTokenProvider;
  final VoidCallback? onSignIn;
  final String? apiBaseUrl;

  /// Returns workbook entries related to a question. They are sent to the
  /// Tutor (labelled pending review) and listed under its reply.
  final Future<List<LocalVocabularyEntry>> Function(String question)?
  vocabularyLookup;

  /// For tests; by default the screen makes its own gateway.
  final OllamaTutorGateway? gateway;

  /// How much the Tutor explains; sent with every question.
  final LearnerLevel? level;

  /// The lesson the learner is studying, so questions such as "what does
  /// the second word mean?" stay about it.
  final String? lessonTitle;
  final List<LocalVocabularyEntry> lessonEntries;

  @override
  State<TutorScreen> createState() => _TutorScreenState();
}

/// Questions offered before the learner has typed anything.
const tutorSuggestedPrompts = [
  'How should I study a new lesson?',
  'Explain the difference between Cebuano and Subanen.',
  'Give me a tip for remembering new words.',
];

class _TutorScreenState extends State<TutorScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  late final OllamaTutorGateway _gateway;
  final List<TutorMessage> _conversation = [];
  final List<_DisplayedMessage> _displayedMessages = [];
  bool _isSending = false;
  String? _errorMessage;
  String? _failedPrompt;
  String? _modelName;

  /// The reply as it streams in, shown until the final checked reply arrives.
  String _streamingText = '';

  /// Stops the reply being written.
  TutorCancellation? _cancellation;

  /// Shown when a reply takes long, so the learner knows it is still coming.
  Timer? _slowTimer;
  bool _isSlow = false;

  /// The last reply stopped at the Tutor's length limit.
  bool _lastReplyTruncated = false;

  /// The language of the last reply, so "continue" keeps it.
  String _lastLanguage = 'English';

  /// Workbook entries of the previous question, reused for a follow-up that
  /// names no word itself.
  List<LocalVocabularyEntry> _lastRelated = const [];

  @override
  void initState() {
    super.initState();
    _gateway =
        widget.gateway ??
        OllamaTutorGateway(
          idTokenProvider: widget.idTokenProvider ?? () async => null,
          apiBaseUrl: widget.apiBaseUrl,
        );
    // Gets the classroom computer's AI ready while this screen is open.
    if (!widget.isGuest && _gateway.configurationMessage == null) {
      _availability = TutorAvailabilityController.of(_gateway)..attach();
    }
  }

  /// Null for guests and an unconfigured Tutor (the notices say why).
  TutorAvailabilityController? _availability;

  @override
  void dispose() {
    _availability?.detach();
    _slowTimer?.cancel();
    _cancellation?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    if (widget.gateway == null) _gateway.close();
    super.dispose();
  }

  bool get _canAsk =>
      !_isSending && !widget.isGuest && _gateway.configurationMessage == null;

  Future<void> _send() async {
    final prompt = _inputController.text.trim();
    if (prompt.isEmpty || !_canAsk) return;
    _inputController.clear();
    await _sendPrompt(prompt, addVisibleMessage: true);
  }

  Future<void> _sendSuggestion(String prompt) async {
    if (!_canAsk) return;
    await _sendPrompt(prompt, addVisibleMessage: true);
  }

  void _stop() => _cancellation?.cancel();

  /// Looks up workbook entries for [prompt]: the question itself, then with
  /// the learner's earlier questions, then the previous question's entries
  /// for a short follow-up, then the open lesson's words. A greeting gets
  /// none, so "good morning" is answered as a greeting, not a dictionary
  /// entry.
  Future<List<LocalVocabularyEntry>> _relatedEntries(
    String prompt,
    List<TutorMessage> history,
  ) async {
    if (isTutorSmallTalk(prompt)) return const [];
    var related = const <LocalVocabularyEntry>[];
    final lookup = widget.vocabularyLookup;
    if (lookup != null) {
      try {
        related = await lookup(prompt);
        // A follow-up such as "what about at night?" names no word itself;
        // look again with the learner's last two questions as well.
        if (related.isEmpty) {
          final earlier = [
            for (final message in history)
              if (message.role == TutorMessageRole.user) message.content,
          ];
          if (earlier.isNotEmpty) {
            related = await lookup(
              [...earlier.skip(max(0, earlier.length - 2)), prompt].join(' '),
            );
          }
        }
      } on Exception {
        related = const [];
      }
    }
    if (related.isEmpty && isTutorFollowUp(prompt)) related = _lastRelated;
    if (widget.lessonEntries.isNotEmpty) {
      related = {
        ...related,
        ...relevantVocabulary(prompt, widget.lessonEntries, limit: 12),
        ...widget.lessonEntries,
      }.take(12).toList();
    }
    return related;
  }

  Future<void> _retry() async {
    final prompt = _failedPrompt;
    if (prompt == null || _isSending) return;
    await _sendPrompt(prompt, addVisibleMessage: false);
  }

  Future<void> _sendPrompt(
    String prompt, {
    required bool addVisibleMessage,
  }) async {
    final cancellation = TutorCancellation();
    setState(() {
      _isSending = true;
      _isSlow = false;
      _lastReplyTruncated = false;
      _cancellation = cancellation;
      _errorMessage = null;
      _failedPrompt = null;
      if (addVisibleMessage) {
        _displayedMessages.add(
          _DisplayedMessage(role: TutorMessageRole.user, content: prompt),
        );
      }
    });
    _slowTimer?.cancel();
    _slowTimer = Timer(tutorSlowReplyAfter, () {
      if (mounted && _isSending) setState(() => _isSlow = true);
    });
    _scrollToEnd();

    final history = _conversation.length > 9
        ? _conversation.skip(_conversation.length - 9).toList()
        : List<TutorMessage>.of(_conversation);
    final requestMessages = [
      ...history,
      TutorMessage(role: TutorMessageRole.user, content: prompt),
    ];

    final related = await _relatedEntries(prompt, history);
    final lessonTitle = widget.lessonTitle?.trim();

    try {
      final reply = await _gateway.sendMessages(
        requestMessages,
        context: tutorContext(related),
        level: widget.level?.apiName,
        lesson: lessonTitle == null || lessonTitle.isEmpty
            ? null
            : TutorLesson(title: lessonTitle),
        cancellation: cancellation,
        onPartial: (text) {
          if (!mounted || cancellation.isCancelled) return;
          setState(() => _streamingText = text);
          _scrollToEnd();
        },
      );
      _availability?.noteAnswered();
      if (!mounted) return;
      setState(() {
        _conversation
          ..clear()
          ..addAll(requestMessages)
          ..add(
            TutorMessage(
              role: TutorMessageRole.assistant,
              content: reply.content,
            ),
          );
        _displayedMessages.add(
          _DisplayedMessage(
            role: TutorMessageRole.assistant,
            content: reply.content,
            sharedEntries: [
              for (final entry in related)
                '${entry.subanen.trim()} = ${entry.english.trim()}',
            ],
          ),
        );
        _modelName = reply.model;
        _lastReplyTruncated = reply.truncated;
        _lastLanguage = reply.language ?? _lastLanguage;
        _lastRelated = related;
      });
    } on TutorFailure catch (error) {
      if (mounted) {
        setState(() {
          if (error.kind == TutorFailureKind.cancelled) {
            // A stopped reply is not an error, and it is not kept in the
            // conversation, so the next question starts cleanly.
            _displayedMessages.add(
              const _DisplayedMessage(
                role: TutorMessageRole.assistant,
                content: 'You stopped this reply.',
                isNotice: true,
              ),
            );
          } else {
            _errorMessage = error.message;
            _failedPrompt = prompt;
          }
        });
      }
    } on AuthFailure catch (error) {
      if (mounted) {
        setState(() {
          _errorMessage = error.message;
          _failedPrompt = prompt;
        });
      }
    } finally {
      _slowTimer?.cancel();
      if (mounted) {
        setState(() {
          _isSending = false;
          _isSlow = false;
          _streamingText = '';
          _cancellation = null;
        });
        _scrollToEnd();
      }
    }
  }

  void _clearConversation() {
    setState(() {
      _conversation.clear();
      _displayedMessages.clear();
      _errorMessage = null;
      _failedPrompt = null;
      _modelName = null;
      _lastReplyTruncated = false;
      _lastRelated = const [];
    });
  }

  List<String> get _suggestions {
    final lesson = widget.lessonTitle?.trim();
    if (lesson == null || lesson.isEmpty) return tutorSuggestedPrompts;
    return [
      'What is the lesson "$lesson" about?',
      'Explain the words of "$lesson" in simple words.',
      'When do I use these words?',
    ];
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Ask Your Tutor'),
          if (widget.lessonTitle case final lesson? when lesson.isNotEmpty)
            Text(
              'About: $lesson',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: AppColors.gray),
            )
          else if (_modelName case final model?)
            Text(
              model,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: AppColors.gray),
            ),
        ],
      ),
      actions: [
        if (_displayedMessages.isNotEmpty)
          IconButton(
            tooltip: 'Clear conversation',
            onPressed: _isSending ? null : _clearConversation,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
      ],
      bottom: weaveAppBarBottom,
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (_gateway.configurationMessage case final message?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _ServiceNotice(message: message),
            ),
          if (_availability case final availability?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TutorAvailabilityBanner(controller: availability),
            ),
          Expanded(
            child: _displayedMessages.isEmpty
                ? _buildWelcome()
                : ListView(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                    children: [
                      for (final message in _displayedMessages)
                        _MessageBubble(message: message),
                      if (_isSending && _streamingText.isNotEmpty)
                        _MessageBubble(
                          key: const ValueKey('tutor-streaming-reply'),
                          message: _DisplayedMessage(
                            role: TutorMessageRole.assistant,
                            content: _streamingText,
                          ),
                        )
                      else if (_isSending)
                        _ThinkingIndicator(isSlow: _isSlow),
                      if (_isSending)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const ValueKey('tutor-stop'),
                            onPressed: _stop,
                            icon: const Icon(Icons.stop_circle_outlined),
                            label: const Text('Stop'),
                          ),
                        )
                      else if (_errorMessage != null)
                        _RequestFailure(
                          message: _errorMessage!,
                          canRetry: _failedPrompt != null,
                          onRetry: _retry,
                        )
                      else if (_lastReplyTruncated)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            key: const ValueKey('tutor-continue'),
                            onPressed: _canAsk
                                ? () => _sendPrompt(
                                    continuePrompt(_lastLanguage),
                                    addVisibleMessage: true,
                                  )
                                : null,
                            icon: const Icon(Icons.more_horiz),
                            label: const Text('Continue the answer'),
                          ),
                        ),
                    ],
                  ),
          ),
          _buildComposer(context),
        ],
      ),
    ),
  );

  Widget _buildWelcome() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const IconBadge(
              icon: Icons.auto_awesome_rounded,
              tone: IconBadgeTone.dark,
              size: 72,
            ),
            const SizedBox(height: 18),
            Text(
              'Learn with the AI Tutor',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 10),
            Text(
              'Ask for help understanding a lesson or planning how to study, '
              'in English, Cebuano or Filipino. The tutor answers in the same '
              'language, runs on LearnLite\'s own local AI and never invents '
              'Subanen words or dictionary entries.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (!widget.isGuest) ...[
              const SizedBox(height: 18),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final prompt in _suggestions)
                    ActionChip(
                      key: ValueKey('tutor-suggestion-$prompt'),
                      label: Text(prompt),
                      onPressed: _canAsk ? () => _sendSuggestion(prompt) : null,
                    ),
                ],
              ),
            ],
            if (widget.isGuest) ...[
              const SizedBox(height: 18),
              const Text(
                'Sign in with a verified LearnLite account to use the AI Tutor.',
                textAlign: TextAlign.center,
              ),
              if (widget.onSignIn != null) ...[
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: widget.onSignIn,
                  child: const Text('Sign in'),
                ),
              ],
            ],
          ],
        ),
      ),
    ),
  );

  Widget _buildComposer(BuildContext context) => SafeArea(
    top: false,
    child: Material(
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
                key: const ValueKey('tutor-message-input'),
                controller: _inputController,
                label: 'Ask a question',
                hint: widget.isGuest
                    ? 'Sign in to use the AI Tutor'
                    : 'English, Cebuano or Filipino',
                // Stays usable while the Tutor thinks, so the next question
                // can be typed; the send button blocks a second send.
                enabled: !widget.isGuest,
                maxLines: 3,
                maxLength: 4000,
                textInputAction: TextInputAction.newline,
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              key: const ValueKey('tutor-send'),
              tooltip: 'Send question',
              // Disabled while the Tutor is unavailable, so the button never
              // looks usable when it cannot work.
              onPressed:
                  widget.isGuest ||
                      _isSending ||
                      _gateway.configurationMessage != null
                  ? null
                  : _send,
              icon: _isSending
                  ? const InlineSpinner(
                      size: 20,
                      color: AppColors.white,
                      label: 'Waiting for the Tutor',
                    )
                  : const Icon(Icons.send),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DisplayedMessage {
  const _DisplayedMessage({
    required this.role,
    required this.content,
    this.sharedEntries = const [],
    this.isNotice = false,
  });

  final TutorMessageRole role;
  final String content;

  /// A note from the app (such as "You stopped this reply"), shown quietly.
  final bool isNotice;

  /// Workbook entries sent with the question, shown under the reply.
  final List<String> sharedEntries;
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, super.key});

  final _DisplayedMessage message;

  @override
  Widget build(BuildContext context) {
    final isLearner = message.role == TutorMessageRole.user;
    if (message.isNotice) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          message.content,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: AppColors.gray, fontStyle: FontStyle.italic),
        ),
      );
    }
    return Align(
      alignment: isLearner ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isLearner ? AppColors.primary : AppColors.white,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(20),
              topRight: const Radius.circular(20),
              bottomLeft: Radius.circular(isLearner ? 20 : 6),
              bottomRight: Radius.circular(isLearner ? 6 : 20),
            ),
            border: isLearner ? null : Border.all(color: AppColors.borderSoft),
            boxShadow: AppShadows.card,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                message.content,
                style: TextStyle(
                  color: isLearner ? AppColors.white : AppColors.darkBackground,
                  height: 1.45,
                ),
              ),
              if (message.sharedEntries.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Divider(),
                const SizedBox(height: 6),
                Text(
                  'Workbook entries shared with the Tutor (pending review):',
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: AppColors.goldDeep),
                ),
                const SizedBox(height: 4),
                Text(
                  message.sharedEntries.join(' · '),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: AppColors.inkSoft),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceNotice extends StatelessWidget {
  const _ServiceNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => LearnLiteCard(
    backgroundColor: AppColors.lightPink,
    padding: const EdgeInsets.all(12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, color: AppColors.primary),
        const SizedBox(width: 10),
        Expanded(child: Text(message)),
      ],
    ),
  );
}

class _ThinkingIndicator extends StatelessWidget {
  const _ThinkingIndicator({this.isSlow = false});

  final bool isSlow;

  @override
  Widget build(BuildContext context) => TutorThinkingIndicator(isSlow: isSlow);
}

/// "Waiting for the local Tutor service…", and after a while a note that a
/// slow classroom computer can take up to a minute.
class TutorThinkingIndicator extends StatelessWidget {
  const TutorThinkingIndicator({this.isSlow = false, super.key});

  final bool isSlow;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.primary,
                ),
              ),
              SizedBox(width: 10),
              Flexible(child: Text('Waiting for the local Tutor service…')),
            ],
          ),
          if (isSlow)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Still working. The classroom computer can take up to a '
                'minute for a long answer.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: AppColors.inkSoft),
              ),
            ),
        ],
      ),
    ),
  );
}

class _RequestFailure extends StatelessWidget {
  const _RequestFailure({
    required this.message,
    required this.canRetry,
    required this.onRetry,
  });

  final String message;
  final bool canRetry;
  final VoidCallback onRetry;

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
              const Icon(Icons.cloud_off_outlined, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(message)),
            ],
          ),
          if (canRetry) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              key: const ValueKey('tutor-retry'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ],
      ),
    ),
  );
}
