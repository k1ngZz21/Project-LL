import 'dart:convert';

import 'learning_engine.dart';

/// Where a learner is in one Learning Room lesson.
class LessonPosition {
  const LessonPosition({
    required this.section,
    required this.reached,
    required this.updatedAt,
  });

  /// The section open when the learner left (index into [LessonSection]).
  final int section;

  /// Sections the learner has opened, so they are shown as done and the
  /// lesson resumes past them instead of starting over.
  final Set<int> reached;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => {
    'section': section,
    'reached': (reached.toList()..sort()),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };

  static LessonPosition? fromJson(Object? json) {
    if (json is! Map) return null;
    final section = json['section'];
    if (section is! int ||
        section < 0 ||
        section >= LessonSection.values.length) {
      return null;
    }
    final reached = <int>{section};
    if (json['reached'] case final List list) {
      for (final value in list) {
        if (value is int && value >= 0 && value < LessonSection.values.length) {
          reached.add(value);
        }
      }
    }
    final updated = DateTime.tryParse('${json['updated_at']}');
    return LessonPosition(
      section: section,
      reached: reached,
      updatedAt: updated ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// The Tutor's saved state for one learner: the level they chose and where
/// they are in each unfinished Learning Room lesson.
///
/// Stored as JSON in the existing `app_metadata` table (one row per
/// learner), so no table or migration is added. Unknown or broken values
/// are ignored rather than failing the Tutor.
class TutorProgressState {
  const TutorProgressState({
    this.chosenLevel,
    this.currentLessonKey,
    this.lessons = const {},
  });

  static const empty = TutorProgressState();

  /// A level the learner picked; null follows their results.
  final LearnerLevel? chosenLevel;

  /// The lesson (`moduleId:lessonIndex`) the learner was studying last.
  final String? currentLessonKey;

  /// Positions in unfinished lessons, by lesson key.
  final Map<String, LessonPosition> lessons;

  LessonPosition? positionOf(String lessonKey) => lessons[lessonKey];

  TutorProgressState withLevel(LearnerLevel? level) => TutorProgressState(
    chosenLevel: level,
    currentLessonKey: currentLessonKey,
    lessons: lessons,
  );

  TutorProgressState withPosition(String lessonKey, LessonPosition position) =>
      TutorProgressState(
        chosenLevel: chosenLevel,
        currentLessonKey: lessonKey,
        lessons: {...lessons, lessonKey: position},
      );

  /// After a finished lesson: its position is dropped, so it is no longer
  /// offered as "continue".
  TutorProgressState withoutLesson(String lessonKey) => TutorProgressState(
    chosenLevel: chosenLevel,
    currentLessonKey: currentLessonKey == lessonKey ? null : currentLessonKey,
    lessons: {...lessons}..remove(lessonKey),
  );

  String encode() => jsonEncode({
    'version': 1,
    'level': chosenLevel?.name,
    'current_lesson': currentLessonKey,
    'lessons': {
      for (final MapEntry(:key, :value) in lessons.entries) key: value.toJson(),
    },
  });

  static TutorProgressState decode(String? source) {
    if (source == null || source.trim().isEmpty) return empty;
    Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      return empty;
    }
    if (json is! Map) return empty;
    LearnerLevel? level;
    for (final value in LearnerLevel.values) {
      if (value.name == json['level']) level = value;
    }
    final lessons = <String, LessonPosition>{};
    if (json['lessons'] case final Map map) {
      for (final MapEntry(:key, :value) in map.entries) {
        final position = LessonPosition.fromJson(value);
        if (key is String && position != null) lessons[key] = position;
      }
    }
    final current = json['current_lesson'];
    return TutorProgressState(
      chosenLevel: level,
      currentLessonKey: current is String && lessons.containsKey(current)
          ? current
          : null,
      lessons: lessons,
    );
  }
}

/// Saves the Tutor's state on the device for the signed-in learner (or the
/// offline guest). Implemented by the app's gateway.
abstract interface class TutorStateStore {
  Future<TutorProgressState> readTutorState();
  Future<void> saveTutorState(TutorProgressState state);
}
