import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'learning_database.dart';

/// What applying a backup changed on this phone.
class BackupApplyResult {
  const BackupApplyResult({
    required this.profileRestored,
    required this.lessonsAdded,
    required this.waitingForContent,
  });

  /// The learner's saved profile (name, avatar) replaced the local one.
  final bool profileRestored;

  /// Lesson completions this phone did not have yet.
  final int lessonsAdded;

  /// Items for modules this phone has not downloaded yet. They stay in the
  /// server's backup and are applied by a later sync.
  final int waitingForContent;
}

/// The phone side of the classroom-server progress backup
/// (`backend/learnlite_api/progress_backup.py` holds the merge rules).
///
/// Local SQLite stays the record. [progressSnapshot] reads everything worth
/// restoring, keyed by stable module keys and vocabulary `source_key`s,
/// never by local row ids. [applyProgressBackup] merges the server's merged
/// backup back in by the same rules, so it is safe to apply repeatedly.
extension ProgressBackupStore on LearningDatabase {
  static const deviceIdKey = 'backup_device_id';
  static String profileSavedKey(String uid) => 'backup_profile_saved_at:$uid';

  /// XP this phone shows that was earned on other phones (and installs).
  static String otherDevicesXpKey(String uid) => 'backup_other_devices_xp:$uid';

  /// One id per install: a reinstall gets a new one, so XP earned before
  /// the reinstall stays counted under the old id in the backup.
  Future<String> backupDeviceId() async {
    final db = await database;
    final rows = await db.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [deviceIdKey],
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.single['value']! as String;
    final id = const Uuid().v4();
    await db.insert('app_metadata', {
      'key': deviceIdKey,
      'value': id,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return backupDeviceId();
  }

  /// Records that the learner saved their profile now. Only a saved profile
  /// is backed up: the empty one created on a fresh install never is, so it
  /// can never replace the real one.
  Future<void> markProfileSaved(String uid, {DateTime? at}) async {
    await (await database).insert('app_metadata', {
      'key': profileSavedKey(uid),
      'value': (at ?? clock()).toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, Object?>> progressSnapshot(String uid) async {
    final db = await database;
    final deviceId = await backupDeviceId();
    final keyOf = (await _moduleKeys(db)).keyByLocalId;

    final learner = (await db.query(
      'learners',
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    )).firstOrNull;
    final profileSavedAt = await _metadata(db, profileSavedKey(uid));
    final otherXp =
        int.tryParse(await _metadata(db, otherDevicesXpKey(uid)) ?? '') ?? 0;
    final shownXp = (learner?['xp'] as int?) ?? 0;
    final ownXp = shownXp - otherXp < 0 ? 0 : shownXp - otherXp;

    String? key(Object? moduleId) => keyOf[moduleId as int?];

    final lessons = [
      for (final row in await db.query(
        'lesson_completions',
        where: 'uid = ?',
        whereArgs: [uid],
      ))
        if (key(row['module_id']) != null)
          {
            'module': key(row['module_id']),
            'lesson': row['lesson_index'],
            'completed_at': row['completed_at'],
          },
    ];
    final positions = [
      for (final row in await db.query(
        'learning_progress',
        where: 'uid = ? AND last_lesson_index IS NOT NULL',
        whereArgs: [uid],
      ))
        if (key(row['module_id']) != null)
          {
            'module': key(row['module_id']),
            'last_lesson_index': row['last_lesson_index'],
            'updated_at': row['updated_at'],
          },
    ];
    final quizzes = [
      for (final row in await db.query(
        'quiz_results',
        where: 'uid = ?',
        whereArgs: [uid],
      ))
        if (key(row['module_id']) != null)
          {
            'module': key(row['module_id']),
            'lesson': row['lesson_index'],
            'score': row['score'],
            'total': row['total_questions'],
            'correct': row['correct_answers'],
            'completed_at': row['completed_at'],
          },
    ];
    final words = [
      for (final row in await db.rawQuery(
        'SELECT v.source_key, p.is_learned, p.is_bookmarked, p.updated_at '
        'FROM vocabulary_progress p JOIN vocabulary v ON v.id = p.vocabulary_id '
        'WHERE p.uid = ?',
        [uid],
      ))
        {
          'key': row['source_key'],
          'learned': row['is_learned'] == 1,
          'bookmarked': row['is_bookmarked'] == 1,
          'updated_at': row['updated_at'],
        },
    ];
    final bonuses = [
      for (final row in await db.query(
        'learning_history',
        columns: ['event_type', 'entity_id', 'created_at'],
        where: "uid = ? AND event_type IN ('daily_bonus_awarded', 'weekly_bonus_awarded')",
        whereArgs: [uid],
      ))
        {
          'type': row['event_type'],
          'entity': row['entity_id'],
          'created_at': row['created_at'],
        },
    ];

    return {
      'version': 1,
      'device_id': deviceId,
      if (learner != null && profileSavedAt != null)
        'profile': {
          'full_name': learner['full_name'],
          'nickname': learner['nickname'],
          'avatar_id': learner['avatar_id'],
          'outfit_color': learner['outfit_color'],
          'avatar_completed': learner['avatar_completed'] == 1,
          'learning_preference': learner['learning_preference'],
          'updated_at': profileSavedAt,
        },
      'xp_by_device': {deviceId: ownXp},
      'lessons': lessons,
      'positions': positions,
      'quizzes': quizzes,
      'words': words,
      'bonuses': bonuses,
    };
  }

  /// Merges the server's backup into this phone. Never removes anything,
  /// and never lowers XP this phone earned itself.
  Future<BackupApplyResult> applyProgressBackup(
    String uid,
    Map<String, dynamic> backup,
  ) async {
    final db = await database;
    final deviceId = await backupDeviceId();
    final localIdOf = (await _moduleKeys(db)).localIdByKey;
    final now = clock().toUtc().toIso8601String();
    var waiting = 0;
    var lessonsAdded = 0;
    var profileRestored = false;

    await db.transaction((txn) async {
      int? local(Object? key) {
        final id = localIdOf[key];
        if (id == null) waiting++;
        return id;
      }

      // Profile: newest saved wins.
      final profile = backup['profile'];
      if (profile is Map) {
        final remoteAt = DateTime.tryParse('${profile['updated_at']}');
        final localAtText = await _metadata(txn, profileSavedKey(uid));
        final localAt = localAtText == null
            ? null
            : DateTime.tryParse(localAtText);
        if (remoteAt != null &&
            (localAt == null || remoteAt.isAfter(localAt))) {
          final name = '${profile['full_name'] ?? ''}'.trim();
          await txn.update(
            'learners',
            {
              if (name.isNotEmpty) 'full_name': name,
              'nickname': profile['nickname'],
              'avatar_id': profile['avatar_id'],
              'outfit_color': profile['outfit_color'],
              'avatar_completed': profile['avatar_completed'] == true ? 1 : 0,
              if (profile['learning_preference'] is String)
                'learning_preference': profile['learning_preference'],
              'updated_at': now,
            },
            where: 'uid = ?',
            whereArgs: [uid],
          );
          await txn.insert('app_metadata', {
            'key': profileSavedKey(uid),
            'value': remoteAt.toUtc().toIso8601String(),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          profileRestored = true;
        }
      }

      // XP: this phone's own XP plus what every other device earned.
      final xpByDevice = backup['xp_by_device'];
      if (xpByDevice is Map) {
        var others = 0;
        xpByDevice.forEach((device, xp) {
          if (device != deviceId && xp is int && xp > 0) others += xp;
        });
        final learner = (await txn.query(
          'learners',
          columns: ['xp'],
          where: 'uid = ?',
          whereArgs: [uid],
          limit: 1,
        )).firstOrNull;
        if (learner != null) {
          final oldOthers =
              int.tryParse(
                await _metadata(txn, otherDevicesXpKey(uid)) ?? '',
              ) ??
              0;
          final shown = (learner['xp'] as int?) ?? 0;
          final own = shown - oldOthers < 0 ? 0 : shown - oldOthers;
          // Other devices' XP only grows; a stale backup never lowers it.
          final newOthers = others > oldOthers ? others : oldOthers;
          await txn.update(
            'learners',
            {'xp': own + newOthers},
            where: 'uid = ?',
            whereArgs: [uid],
          );
          await txn.insert('app_metadata', {
            'key': otherDevicesXpKey(uid),
            'value': '$newOthers',
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }

      // Lesson completions: union, earliest completion kept.
      for (final item in _items(backup['lessons'])) {
        final moduleId = local(item['module']);
        final lesson = item['lesson'];
        final at = _utc(item['completed_at']);
        if (moduleId == null || lesson is! int || at is! String) continue;
        final lessonExists = await txn.query(
          'lessons',
          columns: ['id'],
          where: 'module_id = ? AND lesson_index = ?',
          whereArgs: [moduleId, lesson],
          limit: 1,
        );
        if (lessonExists.isEmpty) continue;
        final inserted = await txn.insert('lesson_completions', {
          'uid': uid,
          'module_id': moduleId,
          'lesson_index': lesson,
          'completed_at': at,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (inserted != 0) {
          lessonsAdded++;
        } else {
          await txn.update(
            'lesson_completions',
            {'completed_at': at},
            where: 'uid = ? AND module_id = ? AND lesson_index = ? AND completed_at > ?',
            whereArgs: [uid, moduleId, lesson, at],
          );
        }
      }

      // Module positions: newest wins.
      for (final item in _items(backup['positions'])) {
        final moduleId = local(item['module']);
        final at = _utc(item['updated_at']);
        if (moduleId == null || at is! String) continue;
        final existing = (await txn.query(
          'learning_progress',
          columns: ['updated_at', 'last_lesson_index'],
          where: 'uid = ? AND module_id = ?',
          whereArgs: [uid, moduleId],
          limit: 1,
        )).firstOrNull;
        final existingAt = existing == null
            ? null
            : DateTime.tryParse('${existing['updated_at']}');
        final remoteAt = DateTime.tryParse(at);
        if (remoteAt == null) continue;
        if (existing != null &&
            existing['last_lesson_index'] != null &&
            existingAt != null &&
            !remoteAt.isAfter(existingAt)) {
          continue;
        }
        await txn.insert('learning_progress', {
          'uid': uid,
          'module_id': moduleId,
          'last_lesson_index': item['last_lesson_index'],
          'updated_at': at,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }

      // Quiz results: union. Answer details are not backed up.
      for (final item in _items(backup['quizzes'])) {
        final moduleId = local(item['module']);
        final at = _utc(item['completed_at']);
        if (moduleId == null || at is! String) continue;
        final remoteAt = DateTime.tryParse(at);
        if (remoteAt == null) continue;
        final same = await txn.query(
          'quiz_results',
          columns: ['completed_at'],
          where: 'uid = ? AND module_id = ? AND lesson_index = ? AND score = ?',
          whereArgs: [uid, moduleId, item['lesson'], item['score']],
        );
        if (same.any(
          (row) => DateTime.tryParse('${row['completed_at']}') == remoteAt,
        )) {
          continue;
        }
        await txn.insert('quiz_results', {
          'uid': uid,
          'module_id': moduleId,
          'lesson_index': item['lesson'],
          'score': item['score'],
          'total_questions': item['total'],
          'correct_answers': item['correct'],
          'answers_json': '[]',
          'completed_at': at,
        });
      }

      // Word progress: newest wins per word.
      for (final item in _items(backup['words'])) {
        final at = _utc(item['updated_at']);
        if (at is! String) continue;
        final remoteAt = DateTime.tryParse(at);
        final vocabulary = (await txn.query(
          'vocabulary',
          columns: ['id'],
          where: 'source_key = ?',
          whereArgs: [item['key']],
          limit: 1,
        )).firstOrNull;
        if (vocabulary == null || remoteAt == null) {
          waiting++;
          continue;
        }
        final existing = (await txn.query(
          'vocabulary_progress',
          columns: ['updated_at'],
          where: 'uid = ? AND vocabulary_id = ?',
          whereArgs: [uid, vocabulary['id']],
          limit: 1,
        )).firstOrNull;
        final existingAt = existing == null
            ? null
            : DateTime.tryParse('${existing['updated_at']}');
        if (existingAt != null && !remoteAt.isAfter(existingAt)) continue;
        await txn.insert('vocabulary_progress', {
          'uid': uid,
          'vocabulary_id': vocabulary['id'],
          'is_learned': item['learned'] == true ? 1 : 0,
          'is_bookmarked': item['bookmarked'] == true ? 1 : 0,
          'updated_at': at,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }

      // Daily and weekly bonuses: union, same ids as when first awarded.
      for (final item in _items(backup['bonuses'])) {
        final type = item['type'];
        final entity = item['entity'];
        final createdAt = _utc(item['created_at']);
        if (entity is! String || createdAt == null) continue;
        final kind = switch (type) {
          'daily_bonus_awarded' => 'daily',
          'weekly_bonus_awarded' => 'weekly',
          _ => null,
        };
        if (kind == null) continue;
        await txn.insert('learning_history', {
          'id': '${uid}_${kind}_$entity',
          'uid': uid,
          'event_type': type,
          'entity_id': entity,
          'created_at': createdAt,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });

    return BackupApplyResult(
      profileRestored: profileRestored,
      lessonsAdded: lessonsAdded,
      waitingForContent: waiting,
    );
  }

  Future<({Map<int, String> keyByLocalId, Map<String, int> localIdByKey})>
  _moduleKeys(DatabaseExecutor db) async {
    final keyByLocalId = <int, String>{};
    final localIdByKey = <String, int>{};
    final rows = await db.query(
      'app_metadata',
      where: 'key LIKE ? OR key LIKE ?',
      whereArgs: [
        'bundled_module:%',
        '${LearningDatabase.serverModuleKeyPrefix}%',
      ],
    );
    for (final row in rows) {
      final metadataKey = row['key']! as String;
      final localId = int.tryParse(row['value']! as String);
      if (localId == null) continue;
      final String key;
      if (metadataKey.startsWith('bundled_module:')) {
        key = 'bundled:${metadataKey.substring('bundled_module:'.length)}';
      } else {
        key =
            'server:${metadataKey.substring(LearningDatabase.serverModuleKeyPrefix.length)}';
      }
      keyByLocalId[localId] = key;
      localIdByKey[key] = localId;
    }
    return (keyByLocalId: keyByLocalId, localIdByKey: localIdByKey);
  }

  Future<String?> _metadata(DatabaseExecutor db, String key) async {
    final rows = await db.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['value'] as String?;
  }

  /// The server writes `...:00Z`; this database compares timestamps as
  /// text in Dart's `...:00.000Z` form, so stored values use that form.
  String? _utc(Object? value) => value is String
      ? DateTime.tryParse(value)?.toUtc().toIso8601String()
      : null;

  Iterable<Map> _items(Object? value) =>
      value is List ? value.whereType<Map>() : const [];
}
