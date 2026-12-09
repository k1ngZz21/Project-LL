import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/info_note.dart';
import '../../core/app_log.dart';
import '../../core/vocabulary_context.dart';
import '../auth/auth_models.dart';
import '../content/local_vocabulary.dart';
import 'learning_engine.dart';
import 'tutor_availability.dart';
import 'tutor_conversation.dart';
import 'tutor_chat_store.dart';
import 'tutor_gateway.dart';
import 'tutor_knowledge.dart';
import '../../widgets/formatted_text.dart';
import '../../core/localization/app_language.dart';

/// Ask Your Tutor: a free conversation with the AI Tutor.
///
/// It keeps the conversation (and the current lesson, when opened from the
/// Learning Room) as context, streams replies, can be stopped, and offers
/// to continue a reply that was cut off.
class TutorScreen extends StatefulWidget {
  const TutorScreen({
    this.idTokenProvider,
    this.apiBaseUrl,
    this.vocabularyLookup,
    this.gateway,
    this.level,
    this.lessonTitle,
    this.lessonEntries = const [],
    this.lessons = const [],
    this.title = 'Ask Your Tutor',
    this.actions = const [],
    this.menuEntries = const [],
    this.shortcuts = const [],
    this.chatStore,
    this.conversationKey = 'ask',
    super.key,
  });

  final Future<String?> Function()? idTokenProvider;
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

  /// The learner's lessons. The Tutor looks through them for every question
  /// and answers from the ones that match, without the learner opening them.
  final List<TutorLessonRef> lessons;

  /// The app bar title; the AI Tutor's home uses its own name.
  final String title;

  /// Extra app bar buttons, before the menu (the home's Learning Room and
  /// Practice Mode).
  final List<Widget> actions;

  /// Extra menu entries, after "New conversation".
  final List<TutorMenuEntry> menuEntries;

  /// Ways back into the learner's lessons, offered only while the
  /// conversation is empty. They work offline, so they stay enabled when the
  /// AI cannot answer.
  final List<TutorShortcut> shortcuts;

  /// Keeps the conversation and the unsent draft on the phone. Null keeps
  /// them for this screen only.
  final TutorChatStore? chatStore;

  /// Which saved conversation this screen shows.
  final String conversationKey;

  @override
  State<TutorScreen> createState() => _TutorScreenState();
}

/// A menu entry added by the screen that hosts the conversation.
class TutorMenuEntry {
  const TutorMenuEntry({
    required this.key,
    required this.icon,
    required this.label,
    required this.onSelected,
  });

  final Key key;
  final IconData icon;
  final String label;
  final VoidCallback onSelected;
}

/// A lesson the learner can go back to, offered on an empty conversation:
/// a small [label] ("Continue"), the [title], and an optional [detail].
class TutorShortcut {
  const TutorShortcut({
    required this.key,
    required this.label,
    required this.title,
    required this.onTap,
    this.detail,
  });

  final Key key;
  final String label;
  final String title;
  final String? detail;
  final VoidCallback onTap;
}

/// Questions offered on an empty conversation: explain, practise, translate.
const tutorSuggestedPrompts = [
  'Explain how to greet someone politely.',
  'Give me a short practice question.',
  'How do I say "thank you" in Subanen?',
];

/// The composer shows a character count only this close to the limit.
const _messageLimit = 4000;
const _counterFrom = 3600;

/// Widest reading column, so long answers stay comfortable on tablets.
const _readingWidth = 720.0;

class _TutorScreenState extends State<TutorScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  late final OllamaTutorGateway _gateway;
  final List<TutorMessage> _conversation = [];
  final List<_DisplayedMessage> _displayedMessages = [];
  bool _isSending = false;
  String? _errorMessage;
  String? _failedPrompt;

  /// The saved row of [_failedPrompt], so Retry updates it instead of
  /// saving the question twice.
  int? _failedMessageId;
  String? _modelName;

  /// Saves the draft a moment after the learner stops typing.
  Timer? _draftTimer;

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

  /// The learner's lessons, indexed once for this conversation.
  late final TutorKnowledgeIndex _knowledge = TutorKnowledgeIndex(
    widget.lessons,
  );

  /// Lesson passages of the previous question, reused for a follow-up or
  /// "I don't understand".
  List<TutorPassage> _lastPassages = const [];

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
    if (_gateway.configurationMessage == null) {
      _availability = TutorAvailabilityController.of(_gateway)..attach();
    }
    if (widget.chatStore != null) {
      unawaited(_restoreConversation());
      _inputController.addListener(_scheduleDraftSave);
    }
  }

  /// Shows the saved conversation and draft. A question saved as pending
  /// was never answered (the app closed while waiting): it is offered for
  /// Retry, never sent again by itself.
  Future<void> _restoreConversation() async {
    final store = widget.chatStore!;
    final List<TutorStoredMessage> saved;
    final String draft;
    try {
      saved = await store.loadTutorChat(widget.conversationKey);
      draft = await store.readTutorDraft(widget.conversationKey);
    } on Object catch (error) {
      appLog(
        'LearnLite: saved Tutor conversation not loaded (${error.runtimeType})',
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      // Anything already on screen (a question sent while loading) stays
      // after the saved messages.
      final onScreen = List.of(_displayedMessages);
      _displayedMessages
        ..clear()
        ..addAll([
          for (final message in saved)
            _DisplayedMessage(
              role: message.role,
              content: message.content,
              isNotice: message.isNotice,
            ),
          ...onScreen,
        ]);
      _conversation.clear();
      for (var i = 0; i < saved.length; i++) {
        final message = saved[i];
        if (message.isNotice || message.status != TutorStoredStatus.done) {
          continue;
        }
        _conversation.add(
          TutorMessage(role: message.role, content: message.content),
        );
      }
      final last = saved.isEmpty ? null : saved.last;
      if (!_isSending &&
          last != null &&
          last.role == TutorMessageRole.user &&
          (last.status == TutorStoredStatus.failed ||
              last.status == TutorStoredStatus.pending)) {
        _failedPrompt = last.content;
        _failedMessageId = last.id;
        _errorMessage = last.status == TutorStoredStatus.pending
            ? 'This question was not answered before LearnLite closed. Tap Retry to ask again.'
            : 'This question was not answered. Tap Retry to ask again.';
      }
      if (_inputController.text.isEmpty && draft.isNotEmpty) {
        _inputController.text = draft;
      }
    });
    _scrollToEnd();
  }

  void _scheduleDraftSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 400), _saveDraft);
  }

  void _saveDraft() {
    final store = widget.chatStore;
    if (store == null) return;
    unawaited(
      store
          .saveTutorDraft(widget.conversationKey, _inputController.text)
          .catchError((Object error) {
            appLog('LearnLite: Tutor draft not saved (${error.runtimeType})');
          }),
    );
  }

  /// Saves without letting a database problem stop the conversation.
  Future<T?> _store<T>(Future<T> Function(TutorChatStore store) action) async {
    final store = widget.chatStore;
    if (store == null) return null;
    try {
      return await action(store);
    } on Object catch (error) {
      appLog('LearnLite: Tutor conversation not saved (${error.runtimeType})');
      return null;
    }
  }

  /// Null for an unconfigured Tutor (the notices say why).
  TutorAvailabilityController? _availability;

  @override
  void dispose() {
    _availability?.detach();
    if (widget.chatStore != null) {
      _draftTimer?.cancel();
      _saveDraft();
    }
    _slowTimer?.cancel();
    _cancellation?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    if (widget.gateway == null) _gateway.close();
    super.dispose();
  }

  bool get _canAsk => !_isSending && _gateway.configurationMessage == null;

  Future<void> _send() async {
    final prompt = _inputController.text.trim();
    if (prompt.isEmpty || !_canAsk) return;
    _inputController.clear();
    _draftTimer?.cancel();
    _saveDraft();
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
        // look again with the learner's last two questions as well. Only for
        // a real follow-up: a new question that matches no word must not
        // pick up the previous question's words.
        if (related.isEmpty &&
            (isTutorFollowUp(prompt) || isTutorConfused(prompt))) {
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

  /// Lesson passages for [prompt]: the question itself, then (for a short
  /// follow-up or "I don't understand") with the learner's earlier questions,
  /// then the previous question's passages. Small talk gets none.
  List<TutorPassage> _passagesFor(String prompt, List<TutorMessage> history) {
    if (_knowledge.isEmpty || isTutorSmallTalk(prompt)) return const [];
    var passages = _knowledge.passagesFor(prompt);
    final followUp = isTutorFollowUp(prompt) || isTutorConfused(prompt);
    if (passages.isEmpty && followUp) {
      final earlier = [
        for (final message in history)
          if (message.role == TutorMessageRole.user) message.content,
      ];
      if (earlier.isNotEmpty) {
        passages = _knowledge.passagesFor(
          [...earlier.skip(max(0, earlier.length - 2)), prompt].join(' '),
        );
      }
      if (passages.isEmpty) passages = _lastPassages;
    }
    return passages;
  }

  Future<void> _retry() async {
    final prompt = _failedPrompt;
    if (prompt == null || _isSending) return;
    // Only after the learner's tap: the app never resends by itself.
    await _sendPrompt(
      prompt,
      addVisibleMessage: false,
      storedId: _failedMessageId,
    );
  }

  Future<void> _sendPrompt(
    String prompt, {
    required bool addVisibleMessage,
    int? storedId,
  }) async {
    final cancellation = TutorCancellation();
    setState(() {
      _isSending = true;
      _isSlow = false;
      _lastReplyTruncated = false;
      _cancellation = cancellation;
      _errorMessage = null;
      _failedPrompt = null;
      _failedMessageId = null;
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

    // Saved before it is sent, so it survives the app closing mid-reply.
    final messageId = storedId != null
        ? await _store((store) async {
            await store.setTutorChatStatus(storedId, TutorStoredStatus.pending);
            return storedId;
          })
        : await _store(
            (store) => store.addTutorChatMessage(
              widget.conversationKey,
              role: TutorMessageRole.user,
              content: prompt,
              status: TutorStoredStatus.pending,
            ),
          );

    final history = _conversation.length > 9
        ? _conversation.skip(_conversation.length - 9).toList()
        : List<TutorMessage>.of(_conversation);
    final requestMessages = [
      ...history,
      TutorMessage(role: TutorMessageRole.user, content: prompt),
    ];

    final related = await _relatedEntries(prompt, history);
    final passages = _passagesFor(prompt, history);
    final lessonTitle = widget.lessonTitle?.trim();

    try {
      final reply = await _gateway.sendMessages(
        requestMessages,
        context: tutorContext(related),
        passages: [for (final passage in passages) passage.toJson()],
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
      if (messageId != null) {
        await _store(
          (store) =>
              store.setTutorChatStatus(messageId, TutorStoredStatus.done),
        );
      }
      await _store(
        (store) => store.addTutorChatMessage(
          widget.conversationKey,
          role: TutorMessageRole.assistant,
          content: reply.content,
          status: TutorStoredStatus.done,
        ),
      );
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
            passages: passages,
            // Nothing from LearnLite was used: say the answer is general.
            isGeneral:
                related.isEmpty &&
                passages.isEmpty &&
                !isTutorSmallTalk(prompt),
          ),
        );
        _modelName = reply.model;
        _lastReplyTruncated = reply.truncated;
        _lastLanguage = reply.language ?? _lastLanguage;
        _lastRelated = related;
        _lastPassages = passages;
      });
    } on TutorFailure catch (error) {
      final stopped = error.kind == TutorFailureKind.cancelled;
      if (messageId != null) {
        await _store(
          (store) => store.setTutorChatStatus(
            messageId,
            stopped ? TutorStoredStatus.cancelled : TutorStoredStatus.failed,
          ),
        );
      }
      if (stopped) {
        await _store(
          (store) => store.addTutorChatMessage(
            widget.conversationKey,
            role: TutorMessageRole.assistant,
            content: 'You stopped this reply.',
            status: TutorStoredStatus.done,
            isNotice: true,
          ),
        );
      }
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
            _failedMessageId = messageId;
          }
        });
      }
    } on AuthFailure catch (error) {
      if (messageId != null) {
        await _store(
          (store) =>
              store.setTutorChatStatus(messageId, TutorStoredStatus.failed),
        );
      }
      if (mounted) {
        setState(() {
          _errorMessage = error.message;
          _failedPrompt = prompt;
          _failedMessageId = messageId;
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
    // Kept in the database, only no longer shown.
    unawaited(
      _store((store) => store.archiveTutorChat(widget.conversationKey)),
    );
    setState(() {
      _conversation.clear();
      _displayedMessages.clear();
      _errorMessage = null;
      _failedPrompt = null;
      _failedMessageId = null;
      _modelName = null;
      _lastReplyTruncated = false;
      _lastRelated = const [];
      _lastPassages = const [];
    });
  }

  /// In the interface language: the Tutor answers questions in English,
  /// Cebuano or Filipino, so a suggestion is sent as it is shown.
  List<String> get _suggestions {
    final lesson = widget.lessonTitle?.trim();
    if (lesson == null || lesson.isEmpty) {
      return [for (final prompt in tutorSuggestedPrompts) context.tr(prompt)];
    }
    return [
      context.tr('What is the lesson "{lesson}" about?', {'lesson': lesson}),
      context.tr('Explain the words of "{lesson}" in simple words.', {
        'lesson': lesson,
      }),
      context.tr('When do I use these words?'),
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
          TrText(widget.title),
          if (_availability case final availability?)
            _StatusLine(controller: availability)
          else if (widget.lessonTitle case final lesson? when lesson.isNotEmpty)
            Text(
              context.tr('About: {lesson}', {'lesson': lesson}),
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: AppColors.gray),
            ),
        ],
      ),
      actions: [...widget.actions, _buildMenu()],
      bottom: weaveAppBarBottom,
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            Expanded(
              child: _displayedMessages.isEmpty
                  ? _buildWelcome(context)
                  : _buildConversation(context),
            ),
            // With the keyboard open on a small phone, or with large text,
            // the notices scroll instead of pushing the composer off screen.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * 0.3,
              ),
              child: SingleChildScrollView(child: _buildNotices()),
            ),
            _buildComposer(context),
          ],
        ),
      ),
    ),
  );

  /// Secondary actions, kept out of the way of the conversation.
  Widget _buildMenu() => PopupMenuButton<VoidCallback>(
    key: const ValueKey('tutor-menu'),
    tooltip: context.tr('More options'),
    icon: const Icon(Icons.more_vert),
    onSelected: (action) => action(),
    itemBuilder: (context) => [
      PopupMenuItem(
        key: const ValueKey('tutor-new-conversation'),
        value: _clearConversation,
        enabled: _displayedMessages.isNotEmpty && !_isSending,
        child: const ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.edit_outlined),
          title: TrText('New conversation'),
        ),
      ),
      for (final entry in widget.menuEntries)
        PopupMenuItem(
          key: entry.key,
          value: entry.onSelected,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(entry.icon),
            title: TrText(entry.label),
          ),
        ),
      if (_modelName case final model?)
        PopupMenuItem<VoidCallback>(
          enabled: false,
          child: Text(
            context.tr('Model: {model}', {'model': model}),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: AppColors.gray),
          ),
        ),
    ],
  );

  Widget _buildConversation(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Centre a reading column on wide screens; the list (and its
      // scrollbar) still spans the whole width.
      final side = max(AppSpace.lg, (constraints.maxWidth - _readingWidth) / 2);
      return ListView(
        controller: _scrollController,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(side, AppSpace.lg, side, AppSpace.md),
        children: [
          for (final message in _displayedMessages)
            _MessageView(message: message),
          if (_isSending && _streamingText.isNotEmpty)
            _MessageView(
              key: const ValueKey('tutor-streaming-reply'),
              message: _DisplayedMessage(
                role: TutorMessageRole.assistant,
                content: _streamingText,
              ),
            )
          else if (_isSending)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.lg),
              child: TutorThinkingIndicator(isSlow: _isSlow),
            ),
          if (!_isSending && _errorMessage != null)
            _RequestFailure(
              message: _errorMessage!,
              canRetry: _failedPrompt != null,
              onRetry: _retry,
            )
          else if (!_isSending && _lastReplyTruncated)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('tutor-continue'),
                onPressed: _canAsk
                    ? () => _sendPrompt(
                        continuePrompt(_lastLanguage),
                        addVisibleMessage: true,
                      )
                    : null,
                icon: const Icon(Icons.more_horiz),
                label: const TrText('Continue the answer'),
              ),
            ),
        ],
      );
    },
  );

  /// Shown only when the Tutor cannot answer: not set up in this build, or
  /// the classroom computer's AI is unavailable (with Retry).
  Widget _buildNotices() {
    final children = <Widget>[
      if (_gateway.configurationMessage case final message?)
        InfoNote(
          key: const ValueKey('tutor-config-notice'),
          icon: Icons.info_outline,
          tone: InfoNoteTone.danger,
          message: message,
        ),
      if (_availability case final availability?)
        ListenableBuilder(
          listenable: availability,
          builder: (context, _) {
            if (!TutorAvailabilityBanner.isFailure(
              availability.availability.state,
            )) {
              return const SizedBox.shrink();
            }
            return Semantics(
              liveRegion: true,
              child: InfoNote(
                key: const ValueKey('tutor-service-status'),
                icon: Icons.cloud_off_outlined,
                tone: InfoNoteTone.danger,
                message: TutorAvailabilityBanner.detailFor(availability),
                action: TextButton(
                  key: const ValueKey('tutor-service-retry'),
                  onPressed: availability.retry,
                  child: const TrText('Retry'),
                ),
              ),
            );
          },
        ),
    ];
    if (children.isEmpty) return const SizedBox.shrink();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _readingWidth + 32),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            0,
            AppSpace.lg,
            AppSpace.sm,
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }

  Widget _buildWelcome(BuildContext context) {
    final theme = Theme.of(context);
    final lesson = widget.lessonTitle?.trim();
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.xl),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                lesson == null || lesson.isEmpty
                    ? context.tr('What would you like to learn?')
                    : context.tr('Questions about "{lesson}"', {
                        'lesson': lesson,
                      }),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: AppSpace.sm),
              TrText(
                'Ask in English, Cebuano or Filipino. Answers come from '
                "LearnLite's local AI, which never invents Subanen words.",
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.inkSoft,
                ),
              ),
              const SizedBox(height: AppSpace.xl),
              for (final prompt in _suggestions)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.sm),
                  child: _Suggestion(
                    key: ValueKey('tutor-suggestion-$prompt'),
                    text: prompt,
                    onTap: _canAsk ? () => _sendSuggestion(prompt) : null,
                  ),
                ),
              if (widget.shortcuts.isNotEmpty) ...[
                const SizedBox(height: AppSpace.lg),
                TrText(
                  'From your lessons · works offline',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: AppColors.gray,
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                for (final shortcut in widget.shortcuts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpace.sm),
                    child: _Suggestion(
                      key: shortcut.key,
                      label: shortcut.label,
                      text: shortcut.title,
                      detail: shortcut.detail,
                      onTap: shortcut.onTap,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildComposer(BuildContext context) {
    final theme = Theme.of(context);
    final configured = _gateway.configurationMessage == null;
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          borderSide: BorderSide(color: color, width: width),
        );
    return Material(
      color: AppColors.cream,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _readingWidth + 32),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.md,
              AppSpace.xs,
              AppSpace.md,
              AppSpace.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: const ValueKey('tutor-message-input'),
                    // Stays usable while the Tutor thinks, so the next
                    // question can be typed; only sending waits.
                    child: TextField(
                      controller: _inputController,
                      minLines: 1,
                      maxLines: 6,
                      maxLength: _messageLimit,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      textCapitalization: TextCapitalization.sentences,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: AppColors.ink,
                      ),
                      buildCounter:
                          (
                            context, {
                            required currentLength,
                            required isFocused,
                            required maxLength,
                          }) => currentLength < _counterFrom
                          ? null
                          : Text(
                              '$currentLength / $maxLength',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: currentLength >= _messageLimit
                                    ? AppColors.danger
                                    : AppColors.gray,
                              ),
                            ),
                      decoration: InputDecoration(
                        hintText: context.tr('Ask the Tutor'),
                        filled: true,
                        fillColor: AppColors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.lg,
                          vertical: AppSpace.md,
                        ),
                        border: border(AppColors.border),
                        enabledBorder: border(AppColors.border),
                        disabledBorder: border(AppColors.borderSoft),
                        focusedBorder: border(AppColors.gray, 1.2),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: _isSending
                      ? IconButton.filled(
                          key: const ValueKey('tutor-stop'),
                          tooltip: context.tr('Stop the reply'),
                          onPressed: _stop,
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.ink,
                            foregroundColor: AppColors.white,
                          ),
                          icon: const Icon(Icons.stop_rounded),
                        )
                      : ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _inputController,
                          builder: (context, value, _) => IconButton.filled(
                            key: const ValueKey('tutor-send'),
                            tooltip: context.tr('Send question'),
                            // Disabled while empty or while the Tutor is not
                            // set up, so it never looks usable when it
                            // cannot work.
                            onPressed:
                                configured && value.text.trim().isNotEmpty
                                ? _send
                                : null,
                            icon: const Icon(Icons.arrow_upward_rounded),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DisplayedMessage {
  const _DisplayedMessage({
    required this.role,
    required this.content,
    this.sharedEntries = const [],
    this.passages = const [],
    this.isGeneral = false,
    this.isNotice = false,
  });

  final TutorMessageRole role;
  final String content;

  /// A note from the app (such as "You stopped this reply"), shown quietly.
  final bool isNotice;

  /// Workbook entries sent with the question, shown under the reply.
  final List<String> sharedEntries;

  /// Lesson passages the reply was based on, named under it.
  final List<TutorPassage> passages;

  /// No LearnLite material matched: the reply is a general explanation.
  final bool isGeneral;
}

/// One turn of the conversation. The learner's question is a short tinted
/// bubble on the right; the Tutor's answer is plain text across the reading
/// column, with no card around it, so long explanations read like notes.
class _MessageView extends StatelessWidget {
  const _MessageView({required this.message, super.key});

  final _DisplayedMessage message;

  /// Quiet lines under a reply saying what it was based on, so learners can
  /// tell LearnLite material from a general explanation.
  static List<String> _sources(
    BuildContext context,
    _DisplayedMessage message,
  ) {
    final passages = message.passages;
    final pending = passages.any(
      (passage) => passage.source == TutorPassageSource.workbook,
    );
    return [
      if (passages.isNotEmpty)
        context.tr(
          pending
              ? 'From your lessons: {titles} (workbook, pending review)'
              : 'From your lessons: {titles}',
          {'titles': passages.map((passage) => passage.title).join(' · ')},
        ),
      if (message.sharedEntries.isNotEmpty)
        context.tr('Workbook words used (pending review): {words}', {
          'words': message.sharedEntries.join(' · '),
        }),
      if (message.isGeneral)
        context.tr('General explanation, not from your LearnLite lessons.'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (message.isNotice) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.lg),
        child: Text(
          context.tr(message.content),
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.gray,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    }
    final body = theme.textTheme.bodyLarge?.copyWith(
      color: AppColors.ink,
      height: 1.5,
    );
    if (message.role == TutorMessageRole.user) {
      return Padding(
        padding: const EdgeInsets.only(left: 48, bottom: AppSpace.lg + 4),
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.lightPink,
                borderRadius: BorderRadius.circular(AppRadius.lg + 4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.lg,
                  vertical: AppSpace.sm + 2,
                ),
                child: SelectableText(message.content, style: body),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.lg + 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FormattedText(message.content, style: body),
          for (final source in _sources(context, message))
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.sm),
              child: Text(
                source,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.gray,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A suggested first question, or a lesson to go back to: a quiet
/// full-width row, so long text wraps instead of being cut off.
class _Suggestion extends StatelessWidget {
  const _Suggestion({
    required this.text,
    required this.onTap,
    this.label,
    this.detail,
    super.key,
  });

  final String text;
  final VoidCallback? onTap;

  /// A small line above [text], such as "Continue".
  final String? label;

  /// A quiet line under [text], such as the saved step.
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final main = Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: onTap == null ? AppColors.gray : AppColors.ink,
      ),
    );
    return _frame(
      context,
      label == null && detail == null
          ? main
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (label case final label?)
                  TrText(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: AppColors.goldDeep,
                    ),
                  ),
                main,
                if (detail case final detail?)
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.gray,
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _frame(BuildContext context, Widget content) => Material(
    color: AppColors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      side: const BorderSide(color: AppColors.border),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          child: Row(
            children: [
              Expanded(child: content),
              const SizedBox(width: AppSpace.sm),
              const ExcludeSemantics(
                child: Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: AppColors.gray,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The Tutor's state under its name: a small dot and one short line.
/// Details and Retry appear above the composer only when it fails.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.controller});

  final TutorAvailabilityController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final state = controller.availability.state;
      if (state == TutorServiceState.unknown) return const SizedBox.shrink();
      final failed = TutorAvailabilityBanner.isFailure(state);
      final color = switch (state) {
        TutorServiceState.ready => AppColors.success,
        _ when failed => AppColors.danger,
        _ => AppColors.goldDeep,
      };
      // Still getting ready: a small spinner instead of the dot.
      final working = state != TutorServiceState.ready && !failed;
      return Semantics(
        liveRegion: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: working
                  ? SizedBox.square(
                      dimension: 10,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: color,
                      ),
                    )
                  : Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                context.tr(TutorAvailabilityBanner.titleFor(state)),
                key: const ValueKey('tutor-service-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: AppColors.gray),
              ),
            ),
          ],
        ),
      );
    },
  );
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
              Flexible(child: TrText('Waiting for the local Tutor service…')),
            ],
          ),
          if (isSlow)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TrText(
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

/// A failed request, shown inline in the conversation with Try again.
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
    padding: const EdgeInsets.only(bottom: AppSpace.lg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                Icons.error_outline,
                size: 20,
                color: AppColors.danger,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: TrText(
                message,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: AppColors.ink),
              ),
            ),
          ],
        ),
        if (canRetry)
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: TextButton.icon(
              key: const ValueKey('tutor-retry'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const TrText('Try again'),
            ),
          ),
      ],
    ),
  );
}
