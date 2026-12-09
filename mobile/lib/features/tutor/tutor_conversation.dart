import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/vocabulary_context.dart';
import '../auth/auth_models.dart';
import '../content/local_vocabulary.dart';
import 'learning_engine.dart';
import 'tutor_gateway.dart';

/// After this long without a finished reply, the screens say the Tutor is
/// still working (a CPU-only classroom computer can take a minute).
const tutorSlowReplyAfter = Duration(seconds: 12);

/// Words of a greeting, thanks or short acknowledgement in English, Cebuano
/// and Filipino (the same list as the bridge's `is_small_talk`).
const _smallTalkWords = {
  'hi', 'hello', 'hey', 'hiya', 'yo', 'good', 'morning', 'afternoon',
  'evening', 'night', 'day', 'bye', 'goodbye', 'thanks', 'thank', 'you', 'ty',
  'ok', 'okay', 'k', 'sure', 'cool', 'nice', 'great', 'awesome', 'yes', 'no',
  'yeah', 'nope', 'salamat', 'kaayo', 'daghang', 'maraming', 'po', 'opo',
  'oo', 'dili', 'sige', 'ayos', 'maayo', 'maayong', 'buntag', 'hapon',
  'gabii', 'udto', 'magandang', 'umaga', 'tanghali', 'gabi', 'kumusta',
  'kamusta', 'musta', 'ka', 'kayo', 'how', 'are', 'doing', "what's", 'up',
  'sir', "ma'am", 'maam', 'teacher', 'everyone', 'there',
};

final _greetingQuestion = RegExp(
  r"\bhow are you\b|\bwhat'?s up\b|\bk[ua]mus?ta\b|\bmusta\b",
);

/// A greeting or thanks, not a question about a lesson. The app then sends
/// no workbook words, so "good morning" gets a friendly reply instead of a
/// dictionary entry.
bool isTutorSmallTalk(String text) {
  final lowered = text.toLowerCase();
  if (lowered.contains('subanen')) return false;
  if (text.contains('?') && !_greetingQuestion.hasMatch(lowered)) return false;
  final words = RegExp(r"[a-z][a-z'-]*")
      .allMatches(lowered)
      .map((match) => match.group(0)!)
      .toList();
  return words.isNotEmpty &&
      words.length <= 5 &&
      words.every(_smallTalkWords.contains);
}

/// Opening words of a question that continues the previous one.
final _followUpStart = RegExp(
  r"^\s*(and|or|but|so|then|also|why|how come|what about|how about|again|"
  r"another|more|same|give me|tell me more|show me another)\b",
);

/// Words that point back at the previous answer ("is it formal?", "use that
/// in a sentence", "give another example").
final _followUpReference = RegExp(
  r"\b(it|its|that|this|those|these|them|they|one|ones|another|again|more|"
  r"else|example|examples|instead|too)\b",
);

/// A short follow-up ("why?", "and at night?", "give another example") that
/// should keep the previous question's workbook words.
///
/// Being short is not enough: "What is a flashcard?" is a new question, and
/// treating it as a follow-up attached the previous question's words to its
/// reply (phone pass 2026-12-05). The question must also refer back.
bool isTutorFollowUp(String text) {
  final words = RegExp(r"[A-Za-z']+").allMatches(text).length;
  if (words == 0 || words > 8 || isTutorSmallTalk(text)) return false;
  final lowered = text.toLowerCase();
  return _followUpStart.hasMatch(lowered) ||
      _followUpReference.hasMatch(lowered);
}

final _confused = RegExp(
  r"\b(i )?(don'?t|do not|didn'?t|did not) (understand|get it|get that)\b"
  r"|\bnot clear\b|\bconfus(ed|ing)\b|\bwhat do you mean\b"
  r"|\bhindi ko (ma)?(gets|naintindihan|maintindihan)\b|\bdi ko gets\b"
  r"|\bwala ko(y)? (ka)?sabot\b|\bwala ko kasabot\b|\blibog\b",
);

/// The learner says they did not understand the last answer ("I don't
/// understand", "hindi ko gets", "wala ko kasabot"). The Tutor then explains
/// the same material again, more simply.
bool isTutorConfused(String text) => _confused.hasMatch(text.toLowerCase());

/// One message in a Learning Room conversation.
class TutorChatEntry {
  const TutorChatEntry({
    required this.fromLearner,
    required this.text,
    this.isNotice = false,
  });

  final bool fromLearner;
  final String text;

  /// A note from the app (stopped, unavailable), not from the Tutor.
  final bool isNotice;
}

/// The Learning Room's conversation with the Tutor about one lesson.
///
/// The lesson's workbook words always go with the request, so follow-up
/// questions keep them, and the request carries the lesson step and the
/// learner's level. Replies stream into [streamingText].
class LessonTutorController extends ChangeNotifier {
  LessonTutorController({
    required this.gateway,
    required this.lessonTitle,
    required this.lessonEntries,
    required this.language,
    required this.level,
  });

  final OllamaTutorGateway gateway;
  final String lessonTitle;
  final List<LocalVocabularyEntry> lessonEntries;

  /// The reply language; the learner can change it.
  String language;
  LearnerLevel level;

  final List<TutorMessage> _history = [];
  final List<TutorChatEntry> entries = [];
  bool isSending = false;
  bool isSlow = false;
  bool lastReplyTruncated = false;
  String streamingText = '';
  String? error;
  ({String prompt, String step, bool visible})? _failed;
  TutorCancellation? _cancellation;
  Timer? _slowTimer;
  bool _disposed = false;

  bool get canRetry => _failed != null && !isSending;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Asks the Tutor. [prompt] is what the learner sees as their message
  /// when [visible]; app-written prompts ("teach this part") are hidden.
  Future<void> ask(
    String prompt, {
    required String step,
    bool visible = true,
  }) async {
    if (isSending || prompt.trim().isEmpty) return;
    final cancellation = TutorCancellation();
    _cancellation = cancellation;
    isSending = true;
    isSlow = false;
    lastReplyTruncated = false;
    error = null;
    _failed = null;
    if (visible) entries.add(TutorChatEntry(fromLearner: true, text: prompt));
    _notify();
    _slowTimer?.cancel();
    _slowTimer = Timer(tutorSlowReplyAfter, () {
      if (isSending) {
        isSlow = true;
        _notify();
      }
    });

    final history = _history.length > 9
        ? _history.sublist(_history.length - 9)
        : List<TutorMessage>.of(_history);
    final request = [
      ...history,
      TutorMessage(role: TutorMessageRole.user, content: prompt),
    ];
    final related = {
      ...relevantVocabulary(prompt, lessonEntries, limit: 12),
      ...lessonEntries,
    }.take(12).toList();
    try {
      final reply = await gateway.sendMessages(
        request,
        context: tutorContext(related),
        language: language,
        level: level.apiName,
        lesson: TutorLesson(title: lessonTitle, step: step),
        cancellation: cancellation,
        onPartial: (text) {
          if (cancellation.isCancelled) return;
          streamingText = text;
          _notify();
        },
      );
      _history
        ..clear()
        ..addAll(request)
        ..add(
          TutorMessage(role: TutorMessageRole.assistant, content: reply.content),
        );
      entries.add(TutorChatEntry(fromLearner: false, text: reply.content));
      lastReplyTruncated = reply.truncated;
    } on TutorFailure catch (failure) {
      if (failure.kind == TutorFailureKind.cancelled) {
        entries.add(
          const TutorChatEntry(
            fromLearner: false,
            text: 'You stopped this reply.',
            isNotice: true,
          ),
        );
      } else {
        error = failure.message;
        _failed = (prompt: prompt, step: step, visible: visible);
      }
    } on AuthFailure catch (failure) {
      error = failure.message;
      _failed = (prompt: prompt, step: step, visible: visible);
    } finally {
      _slowTimer?.cancel();
      isSending = false;
      isSlow = false;
      streamingText = '';
      _cancellation = null;
      _notify();
    }
  }

  Future<void> retry() async {
    final failed = _failed;
    if (failed == null) return;
    // The learner's message is already shown; do not add it twice.
    if (failed.visible && entries.isNotEmpty && entries.last.fromLearner) {
      entries.removeLast();
    }
    await ask(failed.prompt, step: failed.step, visible: failed.visible);
  }

  void stop() => _cancellation?.cancel();

  @override
  void dispose() {
    _disposed = true;
    _slowTimer?.cancel();
    _cancellation?.cancel();
    super.dispose();
  }
}

/// What the learner "says" to have the Tutor teach a Learning Room section,
/// in the chosen language. The bridge also gets the step itself.
String lessonStepPrompt(String step, String lessonTitle, String language) {
  final english = switch (step) {
    'introduction' => 'Please introduce the lesson "$lessonTitle".',
    'explanation' => 'Please explain the words of "$lessonTitle".',
    'examples' => 'Please give examples of the words in "$lessonTitle".',
    'guided' => 'Please ask me a practice question about "$lessonTitle".',
    'summary' => 'Please summarise the lesson "$lessonTitle".',
    'simpler' => 'Please explain that again in simpler words.',
    'example' => 'Please give me another example.',
    'hint' => 'Can I have a hint?',
    _ => 'Please help me with "$lessonTitle".',
  };
  return switch (language) {
    'Cebuano' => switch (step) {
      'introduction' => 'Palihug ipaila ang leksyon nga "$lessonTitle".',
      'explanation' => 'Palihug ipasabot ang mga pulong sa "$lessonTitle".',
      'examples' => 'Palihug hatagi ko og mga pananglitan sa "$lessonTitle".',
      'guided' => 'Palihug hatagi ko og pangutana bahin sa "$lessonTitle".',
      'summary' => 'Palihug i-summary ang leksyon nga "$lessonTitle".',
      'simpler' => 'Palihug ipasabot pag-usab sa mas simple nga pulong.',
      'example' => 'Palihug hatagi ko og laing pananglitan.',
      'hint' => 'Pwede ko kahatag og timaan?',
      _ => english,
    },
    'Filipino' => switch (step) {
      'introduction' => 'Pakipakilala po ang aralin na "$lessonTitle".',
      'explanation' => 'Pakipaliwanag po ang mga salita sa "$lessonTitle".',
      'examples' => 'Pakibigyan po ako ng mga halimbawa sa "$lessonTitle".',
      'guided' => 'Pakibigyan po ako ng tanong tungkol sa "$lessonTitle".',
      'summary' => 'Pakibuod po ang aralin na "$lessonTitle".',
      'simpler' => 'Pakipaliwanag po ulit sa mas simpleng salita.',
      'example' => 'Pakibigyan po ako ng isa pang halimbawa.',
      'hint' => 'Puwede po ba akong humingi ng pahiwatig?',
      _ => english,
    },
    _ => english,
  };
}

/// Asks the Tutor to go on with a reply that was cut off.
String continuePrompt(String language) => switch (language) {
  'Cebuano' => 'Palihug padayon sa imong tubag.',
  'Filipino' => 'Pakituloy po ang inyong sagot.',
  _ => 'Please continue your answer.',
};
