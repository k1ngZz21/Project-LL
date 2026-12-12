import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'learning_database.dart';

/// Version of the snapshot written by [LearnerBackup.exportLearnerBackup].
/// A snapshot with a higher number came from a newer app and is not merged.
const learnerBackupFormat = 1;

/// `app_metadata` key holding cloud rows this phone could not place yet (for
/// example progress in a module, or a word, that has not been downloaded
/// here: a new phone restores before it fetches server content). They
/// are kept and sent back with the next backup, so nothing is dropped.
String learnerBackupLeftoversKey(String uid) => 'cloud_backup_unrestored:$uid';

const _leftoverLists = [
  'module_progress',
  'lesson_completions',
  'quiz_results',
  'words',
];

/// One learner's profile and progress as a JSON snapshot, so an account gets
/// its data back after the app is reinstalled or used on another phone.
///
/// Modules are named by a stable reference (`bundled_module:<key>` or
/// `server_module:<id>`) and words by their `source_key`, because database
/// IDs differ between installs.
extension LearnerBackup on LearningDatabase {
  Future<Map<String, Object?>> exportLearnerBackup(String uid) async {
    final db = await database;
    final learners = await db.query(
      'learners',
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    );
    if (learners.isEmpty) {
      throw StateError('Cannot back up a missing learner profile.');
    }
    final learner = learners.single;
    final refById = await _moduleRefs(db);
    String moduleRef(int id) => refById[id] ?? 'local:$id';
    final leftovers = await _readLeftovers(db, uid);

    final progress = await db.query(
      'learning_progress',
      where: 'uid = ? AND last_lesson_index IS NOT NULL',
      whereArgs: [uid],
      orderBy: 'module_id',
    );
    final completions = await db.query(
      'lesson_completions',
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'module_id, lesson_index',
    );
    final quizzes = await db.query(
      'quiz_results',
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'id',
    );
    final words = await db.rawQuery(
      '''
      SELECT v.source_key, p.is_learned, p.is_bookmarked, p.updated_at
      FROM vocabulary_progress p
      JOIN vocabulary v ON v.id = p.vocabulary_id
      WHERE p.uid = ?
      ORDER BY v.source_key
      ''',
      [uid],
    );
    final localWords = {for (final row in words) row['source_key']};
    final history = await db.query(
      'learning_history',
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'created_at, id',
    );
    final suffix = ':$uid';
    final settings = await db.rawQuery(
      'SELECT key, value FROM app_metadata '
      'WHERE substr(key, length(key) - length(?)) = ? AND key != ? '
      'ORDER BY key',
      [uid, suffix, learnerBackupLeftoversKey(uid)],
    );

    return {
      'format': learnerBackupFormat,
      'profile': {
        'email': learner['email'],
        'username': learner['username'],
        'full_name': learner['full_name'],
        'nickname': learner['nickname'],
        'avatar_id': learner['avatar_id'],
        'outfit_color': learner['outfit_color'],
        'avatar_completed': learner['avatar_completed'],
        'learning_preference': learner['learning_preference'],
        'xp': learner['xp'],
        'created_at': learner['created_at'],
      },
      'module_progress': [
        ...?leftovers['module_progress'],
        for (final row in progress)
          {
            'module': moduleRef(row['module_id']! as int),
            'last_lesson_index': row['last_lesson_index'],
            'updated_at': row['updated_at'],
          },
      ],
      'lesson_completions': [
        ...?leftovers['lesson_completions'],
        for (final row in completions)
          {
            'module': moduleRef(row['module_id']! as int),
            'lesson_index': row['lesson_index'],
            'completed_at': row['completed_at'],
          },
      ],
      'quiz_results': [
        ...?leftovers['quiz_results'],
        for (final row in quizzes)
          {
            'id': row['id'],
            'module': row['module_id'] == null
                ? null
                : moduleRef(row['module_id']! as int),
            'lesson_index': row['lesson_index'],
            'score': row['score'],
            'total_questions': row['total_questions'],
            'correct_answers': row['correct_answers'],
            'answers_json': row['answers_json'],
            'completed_at': row['completed_at'],
          },
      ],
      'words': [
        // A word restored here since the leftovers were stored is sent
        // from this phone's own record instead.
        for (final item in leftovers['words'] ?? const [])
          if (!localWords.contains(item['word'])) item,
        for (final row in words)
          {
            'word': row['source_key'],
            'is_learned': row['is_learned'],
            'is_bookmarked': row['is_bookmarked'],
            'updated_at': row['updated_at'],
          },
      ],
      'history': [
        for (final row in history)
          {
            'id': row['id'],
            'event_type': row['event_type'],
            'entity_id': row['entity_id'],
            'event_data_json': row['event_data_json'],
            'created_at': row['created_at'],
          },
      ],
      'settings': {
        for (final row in settings)
          (row['key']! as String).substring(
            0,
            (row['key']! as String).length - suffix.length,
          ): row['value'],
      },
    };
  }

  /// Merges a cloud snapshot into the learner's local records, in one
  /// transaction. Nothing local is deleted:
  /// - completions, quiz results and history are combined;
  /// - resume positions and word progress keep the newer value;
  /// - XP: each XP award is a history event with a unique ID, so awards
  ///   from both sides are combined once; XP from before awards were
  ///   recorded (the baseline: XP minus recorded awards) keeps the higher
  ///   side's value. XP = baseline + all awards, never less than before.
  ///   Lesson, daily and weekly XP that an older app version gave without
  ///   an award is first recorded as one (under the same ID this version
  ///   uses), so the same lesson, day or week counts once;
  /// - the profile (username, name, avatar) comes from the cloud when this
  ///   phone's profile is a fresh one (created after the cloud's), and the
  ///   avatar also when only the cloud has one.
  ///
  /// The learner row must already exist (see `ensureLearner`).
  Future<void> mergeLearnerBackup(
    String uid,
    Map<String, Object?> backup,
  ) async {
    final format = backup['format'];
    if (format is! int || format > learnerBackupFormat) {
      throw FormatException('Unsupported learner backup format: $format');
    }
    final db = await database;
    await db.transaction((txn) async {
      final learners = await txn.query(
        'learners',
        where: 'uid = ?',
        whereArgs: [uid],
        limit: 1,
      );
      if (learners.isEmpty) {
        throw StateError('Cannot restore into a missing learner profile.');
      }
      final cloudProfile = _map(backup['profile']);
      final refById = await _moduleRefs(txn);
      // XP an older app version gave on either side without recording an
      // award (it is in that side's total). Recorded now, under the IDs this
      // version uses, so a lesson, day or week earned on both an older and
      // a newer phone counts once.
      final localLegacy = LearningDatabase.unrecordedLegacyXpAwards(
        uid: uid,
        completions: [
          for (final row in await txn.query(
            'lesson_completions',
            columns: ['module_id', 'lesson_index', 'completed_at'],
            where: 'uid = ?',
            whereArgs: [uid],
          ))
            (
              module:
                  refById[row['module_id']! as int] ??
                  'local:${row['module_id']}',
              lessonIndex: row['lesson_index'],
              at: row['completed_at']! as String,
            ),
        ],
        history: await txn.query(
          'learning_history',
          columns: ['id', 'event_type', 'entity_id', 'created_at'],
          where: 'uid = ?',
          whereArgs: [uid],
        ),
      );
      final cloudLegacy = LearningDatabase.unrecordedLegacyXpAwards(
        uid: uid,
        completions: [
          for (final item in _list(backup['lesson_completions']))
            if (item['module'] case final String module)
              if (item['completed_at'] case final String at)
                (module: module, lessonIndex: item['lesson_index'], at: at),
        ],
        history: _list(backup['history']),
      );
      int sum(Map<String, LegacyXpAward> awards) =>
          awards.values.fold(0, (total, award) => total + award.amount);

      // XP not covered by awards, on each side, before merging.
      final localXp = (learners.single['xp'] as int?) ?? 0;
      final localBaseline =
          localXp -
          await LearningDatabase.recordedXpAwards(txn, uid) -
          sum(localLegacy);
      final cloudXp = cloudProfile['xp'];
      final cloudBaseline = cloudXp is int
          ? cloudXp - _backupXpAwards(backup['history']) - sum(cloudLegacy)
          : null;
      for (final award in {...localLegacy, ...cloudLegacy}.values) {
        await LearningDatabase.recordLegacyXpAward(txn, uid, award);
      }
      await _mergeProfile(txn, uid, learners.single, cloudProfile);

      final idByRef = {
        for (final entry in refById.entries) entry.value: entry.key,
      };
      final existingModules = {
        for (final row in await txn.query('learning_modules', columns: ['id']))
          row['id']! as int,
      };
      int? moduleId(Object? ref) {
        if (ref is! String) return null;
        final mapped = idByRef[ref];
        if (mapped != null) return mapped;
        if (ref.startsWith('local:')) {
          final id = int.tryParse(ref.substring('local:'.length));
          if (id != null && existingModules.contains(id)) return id;
        }
        return null;
      }

      final leftovers = <String, List<Map<String, Object?>>>{
        for (final name in _leftoverLists) name: [],
      };

      for (final item in _list(backup['module_progress'])) {
        final id = moduleId(item['module']);
        final index = item['last_lesson_index'];
        final updatedAt = item['updated_at'];
        if (index is! int || updatedAt is! String) continue;
        if (id == null) {
          leftovers['module_progress']!.add(item);
          continue;
        }
        final local = await txn.query(
          'learning_progress',
          where: 'uid = ? AND module_id = ?',
          whereArgs: [uid, id],
          limit: 1,
        );
        if (local.isEmpty) {
          await txn.insert('learning_progress', {
            'uid': uid,
            'module_id': id,
            'last_lesson_index': index,
            'updated_at': updatedAt,
          });
        } else if (local.single['last_lesson_index'] == null ||
            updatedAt.compareTo(local.single['updated_at']! as String) > 0) {
          await txn.update(
            'learning_progress',
            {'last_lesson_index': index, 'updated_at': updatedAt},
            where: 'uid = ? AND module_id = ?',
            whereArgs: [uid, id],
          );
        }
      }

      // Lessons this merge adds, so only their weeks are checked for a
      // weekly bonus (older weeks were settled when they happened).
      final addedCompletions = <String>[];
      for (final item in _list(backup['lesson_completions'])) {
        final id = moduleId(item['module']);
        final index = item['lesson_index'];
        final completedAt = item['completed_at'];
        if (index is! int || completedAt is! String) continue;
        if (id == null) {
          leftovers['lesson_completions']!.add(item);
          continue;
        }
        final existing = await txn.query(
          'lesson_completions',
          columns: ['uid'],
          where: 'uid = ? AND module_id = ? AND lesson_index = ?',
          whereArgs: [uid, id, index],
          limit: 1,
        );
        if (existing.isNotEmpty) continue;
        await txn.insert('lesson_completions', {
          'uid': uid,
          'module_id': id,
          'lesson_index': index,
          'completed_at': completedAt,
        });
        addedCompletions.add(completedAt);
      }

      var highestQuizId = 0;
      for (final item in _list(backup['quiz_results'])) {
        final ref = item['module'];
        final id = ref == null ? null : moduleId(ref);
        final index = item['lesson_index'];
        final completedAt = item['completed_at'];
        if (index is! int || completedAt is! String) continue;
        if (ref != null && id == null) {
          leftovers['quiz_results']!.add(item);
          continue;
        }
        final duplicate = await txn.rawQuery(
          'SELECT 1 FROM quiz_results WHERE uid = ? AND module_id IS ? '
          'AND lesson_index = ? AND completed_at = ? LIMIT 1',
          [uid, id, index, completedAt],
        );
        if (duplicate.isNotEmpty) continue;
        // Keep the original ID when it is free: older history events name
        // quiz results by ID ("<uid>_quiz_<id>", "result_id").
        final originalId = item['id'];
        var keepId = false;
        if (originalId is int) {
          if (originalId > highestQuizId) highestQuizId = originalId;
          keepId = (await txn.query(
            'quiz_results',
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [originalId],
            limit: 1,
          )).isEmpty;
        }
        await txn.insert('quiz_results', {
          if (keepId) 'id': originalId,
          'uid': uid,
          'module_id': id,
          'lesson_index': index,
          'score': item['score'] ?? 0,
          'total_questions': item['total_questions'] ?? 0,
          'correct_answers': item['correct_answers'] ?? 0,
          'answers_json': item['answers_json'] ?? '[]',
          'completed_at': completedAt,
        });
      }
      if (highestQuizId > 0) {
        // New quiz results must not reuse an ID already named by a restored
        // history event.
        final updated = await txn.rawUpdate(
          'UPDATE sqlite_sequence SET seq = MAX(seq, ?) '
          "WHERE name = 'quiz_results'",
          [highestQuizId],
        );
        if (updated == 0) {
          await txn.rawInsert(
            "INSERT INTO sqlite_sequence (name, seq) VALUES ('quiz_results', ?)",
            [highestQuizId],
          );
        }
      }

      for (final item in _list(backup['words'])) {
        final word = item['word'];
        final updatedAt = item['updated_at'];
        if (word is! String || updatedAt is! String) continue;
        final vocabulary = await txn.query(
          'vocabulary',
          columns: ['id'],
          where: 'source_key = ?',
          whereArgs: [word],
          limit: 1,
        );
        if (vocabulary.isEmpty) {
          leftovers['words']!.add(item);
          continue;
        }
        final vocabularyId = vocabulary.single['id']! as int;
        final local = await txn.query(
          'vocabulary_progress',
          columns: ['updated_at'],
          where: 'uid = ? AND vocabulary_id = ?',
          whereArgs: [uid, vocabularyId],
          limit: 1,
        );
        if (local.isNotEmpty &&
            updatedAt.compareTo(local.single['updated_at']! as String) <= 0) {
          continue;
        }
        await txn.insert('vocabulary_progress', {
          'uid': uid,
          'vocabulary_id': vocabularyId,
          'is_learned': item['is_learned'] == 1 ? 1 : 0,
          'is_bookmarked': item['is_bookmarked'] == 1 ? 1 : 0,
          'updated_at': updatedAt,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }

      for (final item in _list(backup['history'])) {
        final id = item['id'];
        final type = item['event_type'];
        final createdAt = item['created_at'];
        if (id is! String || type is! String || createdAt is! String) continue;
        var insertId = id;
        if (type == 'quiz_completed') {
          // Older apps named quiz events by this phone's result ID, which
          // another phone may use for a different attempt. The same attempt
          // is the same event wherever it is stored (same time, lesson and
          // data); a different attempt under a taken ID gets its own ID.
          final data = item['event_data_json'] ?? '{}';
          final same = await txn.query(
            'learning_history',
            columns: ['id'],
            where:
                'uid = ? AND event_type = ? AND created_at = ? '
                'AND entity_id IS ? AND event_data_json = ?',
            whereArgs: [uid, type, createdAt, item['entity_id'], data],
            limit: 1,
          );
          if (same.isNotEmpty) continue;
          final taken = await txn.query(
            'learning_history',
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [id],
            limit: 1,
          );
          if (taken.isNotEmpty) insertId = '$id@$createdAt';
        }
        await txn.insert('learning_history', {
          'id': insertId,
          'uid': uid,
          'event_type': type,
          'entity_id': item['entity_id'],
          'event_data_json': item['event_data_json'] ?? '{}',
          'created_at': createdAt,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }

      // Combined lessons may reach five in a week that neither phone
      // rewarded on its own.
      await awardMissingWeeklyBonuses(
        txn,
        uid,
        onlyWeeksOf: addedCompletions,
      );

      // Awards are now combined in learning_history: XP follows them.
      final baseline =
          cloudBaseline != null && cloudBaseline > localBaseline
          ? cloudBaseline
          : localBaseline;
      final mergedXp =
          baseline + await LearningDatabase.recordedXpAwards(txn, uid);
      final current =
          ((await txn.query(
                    'learners',
                    columns: ['xp'],
                    where: 'uid = ?',
                    whereArgs: [uid],
                  )).single['xp']
                  as int?) ??
          0;
      if (mergedXp > current) {
        await txn.update(
          'learners',
          {'xp': mergedXp},
          where: 'uid = ?',
          whereArgs: [uid],
        );
      }

      final settings = _map(backup['settings']);
      for (final entry in settings.entries) {
        if (entry.value is! String) continue;
        await txn.insert('app_metadata', {
          'key': '${entry.key}:$uid',
          'value': entry.value,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }

      if (leftovers.values.every((items) => items.isEmpty)) {
        await txn.delete(
          'app_metadata',
          where: 'key = ?',
          whereArgs: [learnerBackupLeftoversKey(uid)],
        );
      } else {
        await txn.insert('app_metadata', {
          'key': learnerBackupLeftoversKey(uid),
          'value': jsonEncode(leftovers),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> _mergeProfile(
    Transaction txn,
    String uid,
    Map<String, Object?> local,
    Map<String, Object?> cloud,
  ) async {
    if (cloud.isEmpty) return;
    final updates = <String, Object?>{};
    final cloudCreated = DateTime.tryParse('${cloud['created_at']}');
    final localCreated = DateTime.tryParse('${local['created_at']}');
    final localIsNewer =
        cloudCreated != null &&
        localCreated != null &&
        cloudCreated.isBefore(localCreated);
    final cloudHasAvatar = cloud['avatar_completed'] == 1;

    if (localIsNewer) {
      // This phone's profile was made after the account's first one: the
      // app was reinstalled (or this is another phone). The cloud profile
      // is the learner's real one.
      final username = cloud['username'];
      if (username is String &&
          username.trim().isNotEmpty &&
          username != local['username']) {
        final taken = await txn.query(
          'learners',
          columns: ['uid'],
          where: 'username = ? COLLATE NOCASE AND uid != ?',
          whereArgs: [username, uid],
          limit: 1,
        );
        if (taken.isEmpty) updates['username'] = username;
      }
      for (final field in const ['full_name', 'learning_preference']) {
        final value = cloud[field];
        if (value is String && value.trim().isNotEmpty) updates[field] = value;
      }
      updates['created_at'] = cloud['created_at'];
    }
    if (cloudHasAvatar && (localIsNewer || local['avatar_completed'] != 1)) {
      updates
        ..['nickname'] = cloud['nickname']
        ..['avatar_id'] = cloud['avatar_id']
        ..['outfit_color'] = cloud['outfit_color']
        ..['avatar_completed'] = 1;
    }
    if (updates.isEmpty) return;
    await txn.update(
      'learners',
      updates,
      where: 'uid = ?',
      whereArgs: [uid],
    );
  }

  /// Local module ID → stable reference, from the install markers written
  /// when bundled and server modules are stored.
  Future<Map<int, String>> _moduleRefs(DatabaseExecutor db) async {
    final rows = await db.query(
      'app_metadata',
      where: 'key LIKE ? OR key LIKE ?',
      whereArgs: ['bundled_module:%', '${LearningDatabase.serverModuleKeyPrefix}%'],
    );
    final refs = <int, String>{};
    for (final row in rows) {
      final id = int.tryParse(row['value']! as String);
      if (id != null) refs[id] = row['key']! as String;
    }
    return refs;
  }

  Future<Map<String, List<Map<String, Object?>>>> _readLeftovers(
    DatabaseExecutor db,
    String uid,
  ) async {
    final rows = await db.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [learnerBackupLeftoversKey(uid)],
      limit: 1,
    );
    if (rows.isEmpty) return const {};
    try {
      final decoded = _map(jsonDecode(rows.single['value']! as String));
      return {for (final name in _leftoverLists) name: _list(decoded[name])};
    } on FormatException {
      return const {};
    }
  }
}

/// Sum of the XP awards in a backup's history (each ID counted once).
int _backupXpAwards(Object? history) {
  final amounts = <String, int>{};
  for (final item in _list(history)) {
    final id = item['id'];
    if (id is! String || item['event_type'] != LearningDatabase.xpAwardEvent) {
      continue;
    }
    amounts[id] = LearningDatabase.xpAwardAmount(item['event_data_json']);
  }
  return amounts.values.fold(0, (sum, amount) => sum + amount);
}

Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const {};

List<Map<String, Object?>> _list(Object? value) => value is List
    ? [for (final item in value) if (item is Map) Map<String, Object?>.from(item)]
    : const [];
