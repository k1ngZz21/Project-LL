import 'dart:math';

import '../content/local_vocabulary.dart';

/// One lesson in the Tutor Classroom: a workbook topic and its words.
class ClassroomTopic {
  const ClassroomTopic({required this.title, required this.entries});

  final String title;

  /// Workbook entries with both an English and a Subanen form, in workbook
  /// order and without duplicates.
  final List<LocalVocabularyEntry> entries;

  /// The words written on the board and sent to the Tutor (the bridge takes
  /// at most 12).
  List<LocalVocabularyEntry> get boardWords => entries.take(12).toList();
}

/// Groups workbook entries into Classroom topics by their category (topic,
/// or module when the topic is blank). Topics keep workbook order; entries
/// missing an English or Subanen form are skipped, and so are topics with
/// fewer than [minimumWords] usable words.
List<ClassroomTopic> buildClassroomTopics(
  Iterable<LocalVocabularyEntry> entries, {
  int minimumWords = 2,
}) {
  final grouped = <String, List<LocalVocabularyEntry>>{};
  final seen = <String>{};
  for (final entry in entries) {
    final english = entry.english.trim();
    final subanen = entry.subanen.trim();
    final category = entry.category;
    if (english.isEmpty || subanen.isEmpty || category.isEmpty) continue;
    final key =
        '${category.toLowerCase()}|${english.toLowerCase()}|'
        '${subanen.toLowerCase()}';
    if (!seen.add(key)) continue;
    grouped.putIfAbsent(category, () => []).add(entry);
  }
  return [
    for (final MapEntry(:key, :value) in grouped.entries)
      if (value.length >= minimumWords)
        ClassroomTopic(title: _cleanTitle(key), entries: value),
  ];
}

/// The workbook writes module names like "1 – Basic Greetings"; the
/// Classroom shows them as they are but trims odd spacing.
String _cleanTitle(String title) =>
    title.replaceAll(RegExp(r'\s+'), ' ').trim();

/// A quick-check question built from workbook data only, so it works
/// offline and never depends on the AI for Subanen words.
class QuickCheckQuestion {
  const QuickCheckQuestion({
    required this.subanen,
    required this.choices,
    required this.correctIndex,
  });

  final String subanen;
  final List<String> choices;
  final int correctIndex;

  String get answer => choices[correctIndex];
}

/// "What does `subanen` mean?" with up to four English choices. Wrong
/// choices come from the same topic first, then from [otherTopics]. Returns
/// null when there are not at least two distinct meanings to choose from.
QuickCheckQuestion? buildQuickCheck(
  ClassroomTopic topic, {
  List<ClassroomTopic> otherTopics = const [],
  Random? random,
  String? avoidSubanen,
}) {
  final rng = random ?? Random();
  final candidates = [
    for (final entry in topic.entries)
      if (entry.subanen.trim() != avoidSubanen) entry,
  ];
  final pool = candidates.isEmpty ? topic.entries : candidates;
  if (pool.isEmpty) return null;
  final target = pool[rng.nextInt(pool.length)];
  final answer = target.english.trim();

  final wrong = <String>{};
  void addFrom(Iterable<LocalVocabularyEntry> entries) {
    final meanings = [
      for (final entry in entries)
        if (entry.english.trim().toLowerCase() != answer.toLowerCase())
          entry.english.trim(),
    ]..shuffle(rng);
    for (final meaning in meanings) {
      if (wrong.length >= 3) return;
      if (!wrong.any((w) => w.toLowerCase() == meaning.toLowerCase())) {
        wrong.add(meaning);
      }
    }
  }

  addFrom(topic.entries);
  for (final other in otherTopics) {
    if (wrong.length >= 3) break;
    if (identical(other, topic)) continue;
    addFrom(other.entries);
  }
  if (wrong.isEmpty) return null;

  final choices = [answer, ...wrong]..shuffle(rng);
  return QuickCheckQuestion(
    subanen: target.subanen.trim(),
    choices: choices,
    correctIndex: choices.indexOf(answer),
  );
}

/// What the learner says when asking the Tutor to teach [topic], in the
/// chosen reply language.
String teachLessonPrompt(String topic, String language) => switch (language) {
  'Cebuano' => 'Palihug tudloi ang among klase sa leksyon nga "$topic".',
  'Filipino' => 'Pakituro po sa aming klase ang aralin na "$topic".',
  _ => 'Please teach our class the lesson "$topic".',
};
