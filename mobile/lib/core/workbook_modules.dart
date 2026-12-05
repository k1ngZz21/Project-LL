import '../features/content/local_vocabulary.dart';

/// Builds LearnLite's language modules from the bundled workbooks
/// (`LearnLite-Subanen-Vocabulary.xlsx` and the starter list, exported as
/// JSON).
///
/// Nothing here invents language content. Each workbook module becomes a
/// learning module and each of its topics becomes one or more lessons of at
/// most [workbookLessonWordLimit] words, so no lesson is a wall of words. The
/// starter list becomes one more module, "Starter Vocabulary", with a lesson
/// per starter topic. Rows of the workbook's "Still needed" sheet join their
/// numbered module at the end: rows a speaker has given a Subanen form are
/// taught in "More words" lessons, and rows still waiting for one are listed
/// in "Words still needed" lessons (English and Cebuano/Bisaya only, no
/// quiz), so learners see what the module still lacks. Every quiz question is made from that lesson's own rows:
/// the prompt is the row's English meaning, the right answer is the row's
/// Subanen form, and the other choices are Subanen forms from other rows of
/// the same module. The only added text is fixed, factual wording built from
/// the rows (topic, word count, the meanings taught) and each explanation
/// cites its source row.
///
/// Generation is deterministic (no randomness), so the same workbooks always
/// produce the same modules and a content change can be detected.

/// Bump when the way modules, lessons or quizzes are generated changes, so
/// devices regenerate the modules even if the workbook is unchanged.
/// 3: topics split into lessons of at most 8 words; starter-list module;
/// lesson introductions.
/// 4: "Still needed" rows join their module as "More words" and "Words still
/// needed" lessons.
const workbookModulesGeneratorVersion = 4;

/// Words per lesson, at most. Larger topics are split into parts.
const workbookLessonWordLimit = 8;

/// Questions per lesson, at most.
const workbookQuizQuestionLimit = 5;

/// Choices per question, at most (one right answer plus distractors).
const workbookQuizChoiceLimit = 4;

/// The source file of the main workbook.
const workbookSourceFile = 'LearnLite-Subanen-Vocabulary.xlsx';

/// The source file of the starter list.
const starterSourceFile = 'Subanen_Vocabulary_Starter_List.xlsx';

/// Title and key of the module built from the starter list.
const starterModuleTitle = 'Starter Vocabulary';
const starterModuleKey = 'workbook-module-starter';

/// Lesson topic for "Still needed" rows that now have a Subanen form.
const stillNeededFilledTopic = 'More words';

/// Lesson topic for "Still needed" rows still waiting for a Subanen form.
const stillNeededTopic = 'Words still needed';

/// A generated module and the stable key that identifies it on a device.
class WorkbookModuleSeed {
  const WorkbookModuleSeed({required this.key, required this.module});

  /// For example `workbook-module-1`; stays the same when content changes,
  /// so progress (stored by module ID and lesson index) is kept.
  final String key;

  /// A module map in the shape `LearningDatabase.saveModule` accepts.
  final Map<String, dynamic> module;
}

/// "1 · Basic Greetings" → "Basic Greetings". Names without a number prefix
/// are returned trimmed.
String workbookModuleName(String rawModule) {
  final match = RegExp(r'^\s*\d+\s*·\s*(.+)$').firstMatch(rawModule);
  return (match?.group(1) ?? rawModule).trim();
}

/// "1 · Basic Greetings" → 1; `null` when the name has no number prefix.
int? workbookModuleNumber(String rawModule) {
  final match = RegExp(r'^\s*(\d+)\s*·').firstMatch(rawModule);
  return match == null ? null : int.tryParse(match.group(1)!);
}

/// The title of part [part] (1-based) of [parts] of a topic: the topic name
/// alone when it is not split.
String workbookLessonTitle(String topic, int part, int parts) =>
    parts <= 1 ? topic : '$topic (part $part of $parts)';

/// The rows taught by the lesson [lessonTitle] of the module [moduleTitle],
/// found by planning the modules from [entries] exactly as
/// [buildWorkbookModules] does; pass the same [stillNeeded] rows too. Empty
/// when no such lesson exists.
List<LocalVocabularyEntry> workbookLessonEntries(
  List<LocalVocabularyEntry> entries, {
  required String moduleTitle,
  required String lessonTitle,
  List<LocalVocabularyEntry> stillNeeded = const [],
}) {
  for (final module in _planModules(entries, stillNeeded)) {
    if (module.title != moduleTitle.trim()) continue;
    for (final lesson in module.lessons) {
      if (lesson.title == lessonTitle.trim()) return lesson.rows;
    }
  }
  return const [];
}

/// Builds the modules: one per numbered workbook module (in number order),
/// then the starter-list module. [entries] may contain rows from any file;
/// rows from the main workbook without a numbered module or a topic, and
/// rows without both an English and a Subanen form, are left to the
/// dictionary and practice screens. [stillNeeded] are the rows of the
/// workbook's "Still needed" sheet; each joins its numbered module (rows
/// without a numbered module or an English meaning are left out).
List<WorkbookModuleSeed> buildWorkbookModules(
  List<LocalVocabularyEntry> entries, {
  List<LocalVocabularyEntry> stillNeeded = const [],
}) => [
  for (final module in _planModules(entries, stillNeeded))
    WorkbookModuleSeed(key: module.key, module: _buildModule(module)),
];

class _LessonPlan {
  _LessonPlan(this.topic, this.part, this.parts, this.rows);

  final String topic;
  final int part;
  final int parts;
  final List<LocalVocabularyEntry> rows;

  String get title => workbookLessonTitle(topic, part, parts);

  /// A lesson listing "Still needed" rows that have no Subanen form yet.
  bool get isStillNeeded => topic == stillNeededTopic;
}

class _ModulePlan {
  _ModulePlan(this.key, this.title, {required this.isStarter});

  final String key;
  final String title;
  final bool isStarter;
  final Map<String, List<LocalVocabularyEntry>> topics = {};
  final List<LocalVocabularyEntry> stillNeededFilled = [];
  final List<LocalVocabularyEntry> stillNeeded = [];
  final List<_LessonPlan> lessons = [];

  List<LocalVocabularyEntry> get all => [
    for (final rows in topics.values) ...rows,
    ...stillNeededFilled,
    ...stillNeeded,
  ];
}

bool _teachable(LocalVocabularyEntry entry) =>
    entry.english.trim().isNotEmpty && entry.subanen.trim().isNotEmpty;

List<_ModulePlan> _planModules(
  List<LocalVocabularyEntry> entries,
  List<LocalVocabularyEntry> stillNeeded,
) {
  final numbered = <int, _ModulePlan>{};
  _ModulePlan numberedModule(int number, String rawModule) =>
      numbered.putIfAbsent(
        number,
        () => _ModulePlan(
          'workbook-module-$number',
          workbookModuleName(rawModule),
          isStarter: false,
        ),
      );
  final starter = _ModulePlan(
    starterModuleKey,
    starterModuleTitle,
    isStarter: true,
  );
  for (final entry in entries) {
    if (!_teachable(entry)) continue;
    if (entry.sourceFile == workbookSourceFile) {
      final number = workbookModuleNumber(entry.module);
      final topic = entry.topic.trim();
      if (number == null || topic.isEmpty) continue;
      numberedModule(number, entry.module).topics
          .putIfAbsent(topic, () => [])
          .add(entry);
    } else if (entry.sourceFile == starterSourceFile) {
      // The starter list's "Module / Topic" column names its topic.
      final topic = entry.module.trim().isNotEmpty
          ? entry.module.trim()
          : entry.topic.trim();
      if (topic.isEmpty) continue;
      starter.topics.putIfAbsent(topic, () => []).add(entry);
    }
  }
  for (final entry in stillNeeded) {
    if (entry.english.trim().isEmpty) continue;
    final number = workbookModuleNumber(entry.module);
    if (number == null) continue;
    final module = numberedModule(number, entry.module);
    (_teachable(entry) ? module.stillNeededFilled : module.stillNeeded).add(
      entry,
    );
  }

  final modules = [
    for (final number in numbered.keys.toList()..sort()) numbered[number]!,
    if (starter.topics.isNotEmpty) starter,
  ];
  for (final module in modules) {
    void addLessons(String topic, List<LocalVocabularyEntry> rows) {
      if (rows.isEmpty) return;
      final parts = _split(rows);
      for (var i = 0; i < parts.length; i++) {
        module.lessons.add(_LessonPlan(topic, i + 1, parts.length, parts[i]));
      }
    }

    for (final topic in module.topics.entries) {
      addLessons(topic.key, topic.value);
    }
    addLessons(stillNeededFilledTopic, module.stillNeededFilled);
    addLessons(stillNeededTopic, module.stillNeeded);
  }
  return modules;
}

/// Splits [rows] into the fewest parts of at most [workbookLessonWordLimit]
/// rows, as even as possible, keeping workbook order.
List<List<LocalVocabularyEntry>> _split(List<LocalVocabularyEntry> rows) {
  final parts = (rows.length / workbookLessonWordLimit).ceil().clamp(1, 1000);
  final base = rows.length ~/ parts;
  final extra = rows.length % parts;
  final result = <List<LocalVocabularyEntry>>[];
  var start = 0;
  for (var i = 0; i < parts; i++) {
    final size = base + (i < extra ? 1 : 0);
    result.add(rows.sublist(start, start + size));
    start += size;
  }
  return result;
}

String _sourceName(bool isStarter) =>
    isStarter ? 'LearnLite starter list' : 'LearnLite workbook';

Map<String, dynamic> _buildModule(_ModulePlan module) {
  final entryCount = module.all.length - module.stillNeeded.length;
  final topicCount =
      module.topics.length + (module.stillNeededFilled.isEmpty ? 0 : 1);
  final waiting = module.stillNeeded.length;
  final waitingNote = waiting == 0
      ? ''
      : ' $waiting more ${waiting == 1 ? 'word is' : 'words are'} still '
            'waiting for a Subanen form.';
  final lessons = <Map<String, dynamic>>[
    for (var i = 0; i < module.lessons.length; i++)
      _buildLesson(i, module.lessons[i], module),
  ];
  final entries = entryCount == 1 ? 'entry' : 'entries';
  final topics = topicCount == 1 ? 'topic' : 'topics';
  return {
    'title': module.title,
    'description': module.isStarter
        ? '$entryCount starter-list $entries across $topicCount $topics, in '
              '${lessons.length} short lessons. Preliminary entries, pending '
              'review by a fluent Subanen speaker.'
        : '$entryCount workbook $entries across $topicCount $topics, in '
              '${lessons.length} short lessons. Pending review by a fluent '
              'Subanen speaker.$waitingNote',
    'is_published': true,
    'lessons': lessons,
  };
}

Map<String, dynamic> _buildLesson(
  int index,
  _LessonPlan lesson,
  _ModulePlan module,
) {
  final meanings = <String>[];
  final seen = <String>{};
  for (final row in lesson.rows) {
    final meaning = row.english.trim();
    if (seen.add(meaning.toLowerCase())) meanings.add(meaning);
  }
  final count = lesson.rows.length;
  final words = count == 1 ? 'word' : 'words';
  final where = lesson.parts > 1
      ? 'Part ${lesson.part} of ${lesson.parts} of "${lesson.topic}", '
            'in the ${module.title} module.'
      : '"${lesson.topic}", in the ${module.title} module.';
  if (lesson.isStillNeeded) {
    final them = count == 1 ? 'it' : 'them';
    return {
      'index': index,
      'title': lesson.title,
      'content':
          'Topic: $where\n\n'
          'These $count ${count == 1 ? 'word or phrase belongs' : 'words and phrases belong'} '
          'to this module, but the workbook has no Subanen form for $them '
          'yet: ${meanings.join(', ')}.\n\n'
          'How to study: read the English and Cebuano/Bisaya meanings on '
          'each word card. If you know a fluent Subanen speaker, ask how '
          'they say $them.\n\n'
          'Source: the "Still needed" sheet of the LearnLite workbook. This '
          'lesson has no quiz until a fluent Subanen speaker gives the '
          'Subanen forms.',
      'keywords': meanings,
      'quiz': const <Map<String, dynamic>>[],
    };
  }
  return {
    'index': index,
    'title': lesson.title,
    'content':
        'Topic: $where\n\n'
        'In this lesson you will learn $count Subanen $words for: '
        '${meanings.join(', ')}.\n\n'
        'How to study: read each word card, say the Subanen word out loud, '
        'cover the meaning and try to remember it, then take the quiz.\n\n'
        'Source: ${_sourceName(module.isStarter)}. These words are pending '
        'review by a fluent Subanen speaker, so treat them as workbook data '
        'rather than verified translations.',
    'keywords': meanings,
    'quiz': _buildQuiz(lesson.rows, module.all, module.isStarter),
  };
}

/// Up to [workbookQuizQuestionLimit] questions, spread evenly over the
/// lesson's rows. Each asks for the Subanen form of an English meaning.
List<Map<String, dynamic>> _buildQuiz(
  List<LocalVocabularyEntry> lessonRows,
  List<LocalVocabularyEntry> moduleRows,
  bool isStarter,
) {
  final candidates = _distinctPairs(lessonRows);
  if (candidates.isEmpty) return const [];
  final picks = <LocalVocabularyEntry>[];
  if (candidates.length <= workbookQuizQuestionLimit) {
    picks.addAll(candidates);
  } else {
    for (var i = 0; i < workbookQuizQuestionLimit; i++) {
      picks.add(
        candidates[(i * candidates.length) ~/ workbookQuizQuestionLimit],
      );
    }
  }

  final source = isStarter ? 'starter list' : 'workbook';
  final rowLabel = isStarter ? 'Starter list row' : 'Workbook row';
  final pool = _distinctPairs(moduleRows);
  final quiz = <Map<String, dynamic>>[];
  for (var position = 0; position < picks.length; position++) {
    final question = picks[position];
    final answer = question.subanen.trim();
    final distractors = <String>[];
    final seen = {answer.toLowerCase()};
    // Rotate the starting point so questions draw different distractors.
    for (var step = 0; step < pool.length; step++) {
      final candidate = pool[(position * 3 + step) % pool.length].subanen
          .trim();
      if (seen.add(candidate.toLowerCase())) distractors.add(candidate);
      if (distractors.length == workbookQuizChoiceLimit - 1) break;
    }
    if (distractors.isEmpty) continue;
    // Place the right answer at a varying position, deterministically.
    final choices = [...distractors];
    final correctIndex = position % (distractors.length + 1);
    choices.insert(correctIndex, answer);
    final status = question.reviewStatus.trim().isEmpty
        ? 'Pending review'
        : question.reviewStatus.trim();
    quiz.add({
      'question':
          'Which Subanen form does the $source give for '
          '"${question.english.trim()}"?',
      'choices': choices,
      'correct_answer_index': correctIndex,
      'explanation':
          '$rowLabel ${question.sourceRow}: "${question.english.trim()}" '
          'is $answer. $status.',
    });
  }
  return quiz;
}

/// Rows that have both an English and a Subanen form, one per Subanen form.
List<LocalVocabularyEntry> _distinctPairs(List<LocalVocabularyEntry> rows) {
  final seen = <String>{};
  return [
    for (final row in rows)
      if (_teachable(row) && seen.add(row.subanen.trim().toLowerCase())) row,
  ];
}
