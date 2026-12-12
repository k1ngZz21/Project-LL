import '../../core/vocabulary_context.dart';
import 'learning_engine.dart';

/// Where a lesson passage comes from, sent to the Tutor so it can say how
/// much to trust it.
enum TutorPassageSource {
  /// A lesson published by the teacher on the classroom server.
  lesson,

  /// A lesson built from the bundled workbook or starter list; its Subanen
  /// words are pending review by a fluent speaker.
  workbook;

  String get apiName => name;
}

/// A short piece of one of the learner's lessons, sent with a question so
/// the Tutor answers from LearnLite material instead of guessing.
class TutorPassage {
  const TutorPassage({
    required this.title,
    required this.text,
    required this.source,
  });

  final String title;
  final String text;
  final TutorPassageSource source;

  Map<String, String> toJson() => {
    'title': title,
    'text': text,
    'source': source.apiName,
  };

  @override
  bool operator ==(Object other) =>
      other is TutorPassage &&
      other.title == title &&
      other.text == text &&
      other.source == source;

  @override
  int get hashCode => Object.hash(title, text, source);
}

/// Most passages sent with one question, and their size. Small, so the
/// prompt stays quick to read on a CPU-only classroom computer.
const tutorMaxPassages = 3;
const tutorPassageTitleLength = 80;
const tutorPassageTextLength = 600;

/// The learner's lessons, indexed once per Tutor session so each question
/// is matched in memory without reading the database again.
///
/// Matching is plain word overlap, like the workbook lookup: a word of the
/// question found in a lesson's title or keywords counts more than one found
/// only in its text. Lessons with no usable text are skipped, so a missing
/// or damaged lesson never breaks the conversation.
class TutorKnowledgeIndex {
  TutorKnowledgeIndex(Iterable<TutorLessonRef> lessons)
    : _docs = [for (final lesson in lessons) ?_Doc.from(lesson)];

  static final empty = TutorKnowledgeIndex(const []);

  final List<_Doc> _docs;

  bool get isEmpty => _docs.isEmpty;

  /// The passages that best match [question], best first; empty when no
  /// lesson is about it.
  List<TutorPassage> passagesFor(
    String question, {
    int limit = tutorMaxPassages,
  }) {
    final words = matchWords(question);
    if (words.isEmpty || limit <= 0) return const [];
    final scored = <({_Doc doc, int score, int order})>[];
    for (var order = 0; order < _docs.length; order++) {
      final doc = _docs[order];
      var score = 0;
      for (final word in words) {
        if (doc.titleWords.contains(word)) {
          score += 3;
        } else if (doc.keywordWords.contains(word)) {
          score += 2;
        } else if (doc.textWords.contains(word)) {
          score += 1;
        }
      }
      // One word found only in the text is too weak a match to be useful.
      if (score >= 2) scored.add((doc: doc, score: score, order: order));
    }
    scored.sort(
      (a, b) => a.score != b.score
          ? b.score.compareTo(a.score)
          : a.order.compareTo(b.order),
    );
    return [for (final item in scored.take(limit)) item.doc.passage];
  }
}

class _Doc {
  _Doc(this.passage, this.titleWords, this.keywordWords, this.textWords);

  final TutorPassage passage;
  final Set<String> titleWords;
  final Set<String> keywordWords;
  final Set<String> textWords;

  static _Doc? from(TutorLessonRef ref) {
    final lesson = ref.lesson;
    final title = _clean(lesson.title);
    final parts = [
      _clean(lesson.content),
      if (_clean(lesson.phrase ?? '') case final phrase when phrase.isNotEmpty)
        'Phrase: $phrase',
      if (_clean(lesson.pronunciation ?? '') case final say when say.isNotEmpty)
        'Pronunciation: $say',
      if (_clean(lesson.culturalNote ?? '') case final note
          when note.isNotEmpty)
        'Cultural note: $note',
    ].where((part) => part.isNotEmpty).toList();
    if (title.isEmpty || parts.isEmpty) return null;
    final text = _shorten(parts.join(' '), tutorPassageTextLength);
    final fromWorkbook =
        ref.entries.isNotEmpty ||
        lesson.content.contains('LearnLite workbook') ||
        lesson.content.contains('LearnLite starter list');
    final module = _clean(ref.moduleTitle);
    return _Doc(
      TutorPassage(
        title: _shorten(title, tutorPassageTitleLength),
        text: text,
        source: fromWorkbook
            ? TutorPassageSource.workbook
            : TutorPassageSource.lesson,
      ),
      matchWords('$title $module'),
      matchWords(lesson.keywords.join(' ')),
      matchWords(parts.join(' ')),
    );
  }

  /// One line, no quotes (the Tutor's prompt quotes text with them).
  static String _clean(String text) =>
      text.replaceAll('"', "'").split(RegExp(r'\s+')).join(' ').trim();

  /// At most [max] characters, cut at the end of a sentence when there is
  /// one in the second half.
  static String _shorten(String text, int max) {
    if (text.length <= max) return text;
    final cut = text.substring(0, max);
    final end = cut.lastIndexOf(RegExp(r'[.!?]\s'));
    return end > max ~/ 2 ? cut.substring(0, end + 1) : '${cut.trimRight()}…';
  }
}
