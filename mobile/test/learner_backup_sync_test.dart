import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learner_backup.dart';
import 'package:learnlite/core/learner_backup_sync.dart';
import 'package:learnlite/core/learner_cloud_store.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/local_day.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Firestore stand-in: backups as JSON, per account. Reads or writes can be
/// made to fail, as when the phone is offline.
class _FakeCloudStore implements LearnerCloudStore {
  final Map<String, String> backups = {};
  bool failReads = false;
  bool failWrites = false;

  /// The write reaches the store but the phone sees an error (a timeout
  /// after the batch committed).
  bool failAfterWrite = false;

  /// Thrown by every write before anything is stored (as
  /// [FirestoreLearnerCloudStore.write] does for an oversized backup).
  Object? writeError;
  int reads = 0;

  @override
  Future<Map<String, Object?>?> read(String uid) async {
    reads++;
    if (failReads) throw const SocketException('offline');
    final json = backups[uid];
    return json == null
        ? null
        : Map<String, Object?>.from(jsonDecode(json) as Map);
  }

  @override
  Future<void> write(String uid, Map<String, Object?> backup) async {
    if (failWrites) throw const SocketException('offline');
    if (writeError case final error?) throw error;
    backups[uid] = jsonEncode(backup);
    if (failAfterWrite) throw const SocketException('timed out');
  }

  @override
  Future<void> delete(String uid) async => backups.remove(uid);
}

const _moduleKey = 'sync_test_module';

/// A phone: its own database file with the same ten-lesson module (one
/// quiz question per lesson).
Future<LearningDatabase> _phone(
  Directory dir,
  String name, {
  DateTime Function()? clock,
}) async {
  final database = LearningDatabase(
    factory: databaseFactoryFfi,
    databasePath: '${dir.path}/$name.db',
    clock: clock,
  );
  await database.seedBundledModule(
    key: _moduleKey,
    module: {
      'title': 'Greetings',
      'is_published': true,
      'lessons': [
        for (var index = 0; index < 10; index++)
          {
            'title': 'Lesson $index',
            'content': 'Text $index',
            'quiz': [
              {
                'question': 'Question $index',
                'choices': ['Right', 'Wrong'],
                'correct_answer_index': 0,
              },
            ],
          },
      ],
    },
  );
  return database;
}

Future<int> _moduleId(LearningDatabase database) async {
  final rows = await (await database.database).query(
    'app_metadata',
    where: 'key = ?',
    whereArgs: ['bundled_module:$_moduleKey'],
  );
  return int.parse(rows.single['value']! as String);
}

Future<int> _xp(LearningDatabase database, String uid) async =>
    (await database.learner(uid))!['xp']! as int;

Future<int> _historyCount(
  LearningDatabase database,
  String uid,
  String eventType,
) async {
  final rows = await (await database.database).rawQuery(
    'SELECT COUNT(*) AS c FROM learning_history WHERE uid = ? AND event_type = ?',
    [uid, eventType],
  );
  return rows.single['c']! as int;
}

Future<Set<int>> _completed(LearningDatabase database, String uid) async {
  final rows = await (await database.database).query(
    'lesson_completions',
    columns: ['lesson_index'],
    where: 'uid = ?',
    whereArgs: [uid],
  );
  return {for (final row in rows) row['lesson_index']! as int};
}

/// The app version on `main` before XP awards were recorded, completing a
/// lesson at [at] (copied from that version's `_recordLessonCompletion`):
/// lesson, daily and weekly XP go straight into `learners.xp`; the bonuses
/// leave `daily_bonus_awarded` / `weekly_bonus_awarded` events and no
/// award.
Future<void> _oldAppCompleteLesson(
  LearningDatabase database,
  String uid,
  int moduleId,
  int lessonIndex,
  DateTime at,
) async {
  final db = await database.database;
  await db.transaction((txn) async {
    Future<int> count(String sql, List<Object?> args) async =>
        (await txn.rawQuery(sql, args)).single['count']! as int;
    final now = at.toUtc().toIso8601String();
    final inserted = await txn.insert('lesson_completions', {
      'uid': uid,
      'module_id': moduleId,
      'lesson_index': lessonIndex,
      'completed_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await txn.insert('learning_progress', {
      'uid': uid,
      'module_id': moduleId,
      'last_lesson_index': lessonIndex,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (inserted == 0) return;
    var earnedXp = 10;
    final todayKey = localDateKey(at);
    if (await count(
          'SELECT COUNT(*) AS count FROM lesson_completions WHERE uid = ? AND completed_at >= ? AND completed_at < ?',
          [
            uid,
            localDayStart(at).toUtc().toIso8601String(),
            localNextDayStart(at).toUtc().toIso8601String(),
          ],
        ) ==
        1) {
      earnedXp += 5;
      await txn.insert('learning_history', {
        'id': '${uid}_daily_$todayKey',
        'uid': uid,
        'event_type': 'daily_bonus_awarded',
        'entity_id': todayKey,
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    final localWeek = localWeekStart(at);
    final weekKey = dateKeyOf(localWeek);
    if (await count(
          'SELECT COUNT(*) AS count FROM lesson_completions WHERE uid = ? AND completed_at >= ?',
          [uid, localWeek.toUtc().toIso8601String()],
        ) ==
        5) {
      earnedXp += 25;
      await txn.insert('learning_history', {
        'id': '${uid}_weekly_$weekKey',
        'uid': uid,
        'event_type': 'weekly_bonus_awarded',
        'entity_id': weekKey,
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await txn.rawUpdate(
      'UPDATE learners SET xp = xp + ?, updated_at = ? WHERE uid = ?',
      [earnedXp, now, uid],
    );
    await txn.insert('learning_history', {
      'id': '${uid}_${moduleId}_${lessonIndex}_$now',
      'uid': uid,
      'event_type': 'lesson_completed',
      'entity_id': '$moduleId:$lessonIndex',
      'created_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  });
}

/// The same older version merging a backup (the XP, completion and history
/// parts of its `mergeLearnerBackup`): completions and history are combined
/// by key, ignoring duplicates; XP keeps the higher value.
Future<void> _oldAppMerge(
  LearningDatabase database,
  String uid,
  Map<String, Object?> backup,
) async {
  final db = await database.database;
  final moduleId = await _moduleId(database);
  await db.transaction((txn) async {
    for (final item in (backup['lesson_completions'] as List? ?? const [])
        .cast<Map>()) {
      if (item['module'] != 'bundled_module:$_moduleKey') continue;
      await txn.insert('lesson_completions', {
        'uid': uid,
        'module_id': moduleId,
        'lesson_index': item['lesson_index'],
        'completed_at': item['completed_at'],
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final item in (backup['history'] as List? ?? const []).cast<Map>()) {
      await txn.insert('learning_history', {
        'id': item['id'],
        'uid': uid,
        'event_type': item['event_type'],
        'entity_id': item['entity_id'],
        'event_data_json': item['event_data_json'] ?? '{}',
        'created_at': item['created_at'],
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    final cloudXp = (backup['profile'] as Map)['xp'];
    final localXp =
        (await txn.query(
              'learners',
              columns: ['xp'],
              where: 'uid = ?',
              whereArgs: [uid],
            )).single['xp']!
            as int;
    if (cloudXp is int && cloudXp > localXp) {
      await txn.update(
        'learners',
        {'xp': cloudXp},
        where: 'uid = ?',
        whereArgs: [uid],
      );
    }
  });
}

/// A backup as it travels through Firestore (JSON).
Future<Map<String, Object?>> _upload(
  LearningDatabase database,
  String uid,
) async => Map<String, Object?>.from(
  jsonDecode(jsonEncode(await database.exportLearnerBackup(uid))) as Map,
);

/// Recorded XP award IDs of [uid] starting with `<uid>_xp_<kind>_`.
Future<int> _awardCount(
  LearningDatabase database,
  String uid,
  String kind,
) async {
  final rows = await (await database.database).rawQuery(
    'SELECT COUNT(*) AS c FROM learning_history '
    'WHERE uid = ? AND event_type = ? AND id LIKE ?',
    [uid, LearningDatabase.xpAwardEvent, '${uid}_xp_${kind}_%'],
  );
  return rows.single['c']! as int;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const uid = 'learner-a';
  late Directory dir;
  late _FakeCloudStore store;
  late DateTime now;
  final opened = <LearningDatabase>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('learner_sync_');
    store = _FakeCloudStore();
    now = DateTime.utc(2026, 12, 12, 9);
  });

  tearDown(() async {
    for (final database in opened) {
      await database.close();
    }
    opened.clear();
    dir.deleteSync(recursive: true);
  });

  Future<LearningDatabase> phone(
    String name, {
    String owner = uid,
    DateTime Function()? clock,
  }) async {
    final database = await _phone(dir, name, clock: clock);
    opened.add(database);
    await database.ensureLearner(
      uid: owner,
      email: '$owner@example.com',
      fullName: '',
    );
    return database;
  }

  LearnerBackupSync sync(
    LearningDatabase database, {
    String? Function()? signedIn,
  }) => LearnerBackupSync(
    database: database,
    store: store,
    verifiedUid: signedIn ?? () => uid,
    pushDelay: const Duration(hours: 1),
    clock: () => now,
  );

  test('two phones on one account end with the same lessons', () async {
    final phoneA = await phone('a');
    final syncA = sync(phoneA);
    await syncA.restoreOnce();
    final moduleA = await _moduleId(phoneA);
    for (var index = 0; index < 3; index++) {
      await phoneA.completeLesson(uid, moduleA, index);
      syncA.schedulePush();
    }
    await syncA.flush();
    expect(syncA.hasPendingChanges(uid), isFalse);

    final phoneB = await phone('b');
    final syncB = sync(phoneB);
    await syncB.restoreOnce();
    expect(await _completed(phoneB, uid), {0, 1, 2});
    final xpA = (await phoneA.learner(uid))!['xp'];
    expect((await phoneB.learner(uid))!['xp'], xpA);

    await phoneB.completeLesson(uid, await _moduleId(phoneB), 3);
    syncB.schedulePush();
    await syncB.flush();

    // Phone A comes back online without any change of its own.
    now = now.add(const Duration(minutes: 5));
    expect(await syncA.refresh(force: true), isTrue);
    expect(await _completed(phoneA, uid), {0, 1, 2, 3});
    expect(await syncA.refresh(force: true), isFalse);
  });

  test('an upload that failed stays pending and is sent later', () async {
    final database = await phone('a');
    final backup = sync(database);
    await backup.restoreOnce();
    await database.completeLesson(uid, await _moduleId(database), 0);

    store.failWrites = true;
    backup.schedulePush();
    await backup.flush();
    expect(backup.hasPendingChanges(uid), isTrue);

    // Back online: a refresh within the rate limit still runs, because a
    // change is pending.
    store.failWrites = false;
    await backup.refresh();
    expect(backup.hasPendingChanges(uid), isFalse);
    final saved = jsonDecode(store.backups[uid]!) as Map;
    expect(saved['lesson_completions'] as List, hasLength(1));
  });

  test('a backup too large to upload keeps the online one and stays pending',
      () async {
    final database = await phone('a');
    final backup = sync(database);
    await backup.restoreOnce();
    final module = await _moduleId(database);
    await database.completeLesson(uid, module, 0);
    backup.schedulePush();
    await backup.flush();
    final previous = store.backups[uid];
    expect(previous, isNotNull);

    store.writeError =
        const LearnerBackupTooLargeException(parts: 41, characters: 10000001);
    await database.completeLesson(uid, module, 1);
    backup.schedulePush();
    await backup.flush();
    expect(store.backups[uid], previous);
    expect(backup.hasPendingChanges(uid), isTrue);
    expect(await _completed(database, uid), {0, 1});

    // Uploaded once it fits again.
    store.writeError = null;
    await backup.flush();
    expect(backup.hasPendingChanges(uid), isFalse);
    expect(store.backups[uid], isNot(previous));
  });

  test('a failed restore is retried by the next refresh', () async {
    final database = await phone('a');
    final backup = sync(database);
    store.failReads = true;
    await backup.restoreOnce();
    expect(backup.restorePending(uid), isTrue);
    expect(backup.currentRestorePending, isTrue);

    store.failReads = false;
    await backup.refresh();
    expect(backup.restorePending(uid), isFalse);
  });

  test("one account's failed restore does not delay another's", () async {
    const other = 'learner-b';
    var signedIn = uid;
    final database = await phone('shared');
    await database.ensureLearner(
      uid: other,
      email: '$other@example.com',
      fullName: '',
    );
    final backup = sync(database, signedIn: () => signedIn);

    store.failReads = true;
    await backup.restoreOnce();
    expect(backup.restorePending(uid), isTrue);

    // Seconds later, on the same phone, another account signs in online.
    store.failReads = false;
    signedIn = other;
    await backup.restoreOnce();
    expect(backup.restorePending(other), isFalse);
    expect(store.backups.keys, [other]);
  });

  test('refreshes without pending work are rate-limited', () async {
    final database = await phone('a');
    final backup = sync(database);
    await backup.restoreOnce();
    final reads = store.reads;
    expect(await backup.refresh(), isFalse);
    expect(store.reads, reads);
    await backup.refresh(force: true);
    expect(store.reads, reads + 1);
    now = now.add(const Duration(minutes: 1));
    await backup.refresh();
    expect(store.reads, reads + 2);
  });

  test('an account without a verified email never syncs', () async {
    final database = await phone('a');
    final backup = sync(database, signedIn: () => null);
    await backup.restoreOnce();
    backup.schedulePush();
    await backup.flush();
    expect(await backup.refresh(force: true), isFalse);
    expect(store.reads, 0);
    expect(store.backups, isEmpty);
  });

  group('XP from two phones', () {
    /// Both phones signed in to [uid], synced, starting from [legacyXp]
    /// earned before XP awards were recorded.
    Future<(LearningDatabase, LearnerBackupSync, LearningDatabase,
        LearnerBackupSync)> twoPhones({int legacyXp = 30}) async {
      final phoneA = await phone('a');
      await phoneA.updateLearner(uid, {'xp': legacyXp});
      final syncA = sync(phoneA);
      await syncA.restoreOnce();
      final phoneB = await phone('b');
      final syncB = sync(phoneB);
      await syncB.restoreOnce();
      expect(await _xp(phoneB, uid), legacyXp);
      return (phoneA, syncA, phoneB, syncB);
    }

    test('awards earned offline on both phones are all kept, once', () async {
      final (phoneA, syncA, phoneB, syncB) = await twoPhones();

      // Both offline: each earns XP; the uploads fail and stay pending.
      store
        ..failReads = true
        ..failWrites = true;
      await phoneA.awardXp(
        uid: uid,
        amount: 50,
        awardId: '${uid}_xp_test_a',
        reason: 'test',
      );
      syncA.schedulePush();
      await syncA.flush();
      await phoneB.awardXp(
        uid: uid,
        amount: 120,
        awardId: '${uid}_xp_test_b',
        reason: 'test',
      );
      syncB.schedulePush();
      await syncB.flush();
      expect(syncA.hasPendingChanges(uid), isTrue);
      expect(syncB.hasPendingChanges(uid), isTrue);

      // Back online, in turn.
      store
        ..failReads = false
        ..failWrites = false;
      await syncA.refresh(force: true);
      await syncB.refresh(force: true);
      await syncA.refresh(force: true);
      expect(await _xp(phoneA, uid), 30 + 50 + 120);
      expect(await _xp(phoneB, uid), 30 + 50 + 120);

      // Syncing again adds nothing.
      for (var round = 0; round < 3; round++) {
        await syncA.refresh(force: true);
        await syncB.refresh(force: true);
      }
      expect(await _xp(phoneA, uid), 200);
      expect(await _xp(phoneB, uid), 200);
      final saved = jsonDecode(store.backups[uid]!) as Map;
      expect((saved['profile'] as Map)['xp'], 200);
    });

    test('an upload retried after an unclear failure does not add XP twice',
        () async {
      final (phoneA, syncA, phoneB, syncB) = await twoPhones();
      await phoneA.awardXp(
        uid: uid,
        amount: 50,
        awardId: '${uid}_xp_test_a',
        reason: 'test',
      );
      store.failAfterWrite = true;
      syncA.schedulePush();
      await syncA.flush();
      expect(syncA.hasPendingChanges(uid), isTrue);
      store.failAfterWrite = false;
      await syncA.refresh();
      await syncA.refresh(force: true);
      expect(syncA.hasPendingChanges(uid), isFalse);
      expect(await _xp(phoneA, uid), 80);
      await syncB.refresh(force: true);
      expect(await _xp(phoneB, uid), 80);
    });

    test('the same lesson and daily bonus earned on both phones count once',
        () async {
      final (phoneA, syncA, phoneB, syncB) = await twoPhones(legacyXp: 0);
      final moduleA = await _moduleId(phoneA);
      final moduleB = await _moduleId(phoneB);
      // Offline, the same day: lesson 0 on both, lesson 1 only on B.
      await phoneA.completeLesson(uid, moduleA, 0);
      await phoneB.completeLesson(uid, moduleB, 0);
      await phoneB.completeLesson(uid, moduleB, 1);
      expect(await _xp(phoneA, uid), 15);
      expect(await _xp(phoneB, uid), 25);

      await syncA.refresh(force: true);
      await syncB.refresh(force: true);
      await syncA.refresh(force: true);
      // Lesson 0 (10) + lesson 1 (10) + one daily bonus (5).
      expect(await _xp(phoneA, uid), 25);
      expect(await _xp(phoneB, uid), 25);
      // Achievements: both lessons and one daily bonus, on both phones.
      for (final database in [phoneA, phoneB]) {
        expect(await _completed(database, uid), {0, 1});
        expect(
          await _historyCount(database, uid, 'daily_bonus_awarded'),
          1,
        );
      }
    });

    test('XP from before awards were recorded is never lost', () async {
      // An older app's backup: 300 XP and no recorded awards.
      store.backups[uid] = jsonEncode({
        'format': 1,
        'profile': {'xp': 300, 'created_at': '2026-01-01T00:00:00.000Z'},
      });
      final database = await phone('a');
      await database.awardXp(
        uid: uid,
        amount: 15,
        awardId: '${uid}_xp_test_new',
        reason: 'test',
      );
      final backup = sync(database);
      await backup.restoreOnce();
      expect(await _xp(database, uid), 315);

      // A phone whose own older XP is higher keeps it.
      final richer = await phone('b');
      await richer.updateLearner(uid, {'xp': 500});
      await sync(richer).restoreOnce();
      expect(await _xp(richer, uid), 500 + 15);
    });

    test("one account's XP never reaches another account", () async {
      const other = 'learner-b';
      var signedIn = uid;
      final database = await phone('shared');
      await database.ensureLearner(
        uid: other,
        email: '$other@example.com',
        fullName: '',
      );
      await database.updateLearner(other, {'xp': 40});
      final backup = sync(database, signedIn: () => signedIn);
      await backup.restoreOnce();
      await database.awardXp(
        uid: uid,
        amount: 50,
        awardId: '${uid}_xp_test_a',
        reason: 'test',
      );
      backup.schedulePush();
      await backup.flush();

      signedIn = other;
      await backup.restoreOnce();
      await backup.refresh(force: true);
      expect(await _xp(database, uid), 50);
      expect(await _xp(database, other), 40);
      final otherBackup = jsonDecode(store.backups[other]!) as Map;
      expect((otherBackup['profile'] as Map)['xp'], 40);
      expect(
        (otherBackup['history'] as List).where(
          (item) => (item as Map)['event_type'] == 'xp_awarded',
        ),
        isEmpty,
      );
      expect(
        () => database.awardXp(
          uid: other,
          amount: 5,
          awardId: '${uid}_xp_wrong_owner',
          reason: 'test',
        ),
        throwsArgumentError,
      );
    });
  });

  group('weekly bonus after merging', () {
    test('combined lessons reaching five earn the bonus once', () async {
      final phoneA = await phone('a');
      final syncA = sync(phoneA);
      await syncA.restoreOnce();
      final phoneB = await phone('b');
      final syncB = sync(phoneB);
      await syncB.restoreOnce();

      // Offline, the same week: three lessons on each phone, so neither
      // reaches five on its own.
      final moduleA = await _moduleId(phoneA);
      final moduleB = await _moduleId(phoneB);
      for (final index in [0, 1, 2]) {
        await phoneA.completeLesson(uid, moduleA, index);
      }
      for (final index in [3, 4, 5]) {
        await phoneB.completeLesson(uid, moduleB, index);
      }
      expect(await _historyCount(phoneA, uid, 'weekly_bonus_awarded'), 0);
      expect(await _historyCount(phoneB, uid, 'weekly_bonus_awarded'), 0);

      await syncA.refresh(force: true);
      await syncB.refresh(force: true);
      await syncA.refresh(force: true);
      // Six lessons (60) + one daily bonus (5) + one weekly bonus (25).
      for (final database in [phoneA, phoneB]) {
        expect(await _completed(database, uid), {0, 1, 2, 3, 4, 5});
        expect(await _xp(database, uid), 90);
        expect(await _historyCount(database, uid, 'weekly_bonus_awarded'), 1);
      }

      // Both phones may have given it; repeated syncs keep one.
      for (var round = 0; round < 3; round++) {
        await syncA.refresh(force: true);
        await syncB.refresh(force: true);
      }
      expect(await _xp(phoneA, uid), 90);
      expect(await _xp(phoneB, uid), 90);
      expect(await _historyCount(phoneA, uid, 'xp_awarded'),
          await _historyCount(phoneB, uid, 'xp_awarded'));
    });

    test('a week already rewarded before awards were recorded gets no second '
        'bonus', () async {
      final database = await phone('a');
      final module = await _moduleId(database);
      // An older app: five lessons this week, the bonus event, and its XP
      // inside the total (no recorded awards).
      final now = DateTime.now().toUtc();
      final week = dateKeyOf(localWeekStart(now));
      store.backups[uid] = jsonEncode({
        'format': 1,
        'profile': {'xp': 105, 'created_at': '2026-01-01T00:00:00.000Z'},
        'lesson_completions': [
          for (var index = 0; index < 5; index++)
            {
              'module': 'bundled_module:$_moduleKey',
              'lesson_index': index,
              'completed_at': now.add(Duration(seconds: index)).toIso8601String(),
            },
        ],
        'history': [
          {
            'id': '${uid}_weekly_$week',
            'event_type': 'weekly_bonus_awarded',
            'entity_id': week,
            'event_data_json': '{}',
            'created_at': now.toIso8601String(),
          },
        ],
      });
      expect(module, isPositive);
      await sync(database).restoreOnce();
      expect(await _completed(database, uid), {0, 1, 2, 3, 4});
      expect(await _xp(database, uid), 105);
      // That XP is now recorded as awards (five lessons and the bonus):
      // the total is unchanged.
      expect(await _historyCount(database, uid, 'xp_awarded'), 6);
      expect(await _awardCount(database, uid, 'weekly'), 1);
    });

    test('only weeks the merge added lessons to are checked', () async {
      final database = await phone('a');
      final module = await _moduleId(database);
      // Five lessons in one past week on this phone, with no bonus event
      // (for example imported from an older app): not settled by a merge
      // that brings nothing for that week.
      for (var index = 0; index < 5; index++) {
        await (await database.database).insert('lesson_completions', {
          'uid': uid,
          'module_id': module,
          'lesson_index': index,
          'completed_at': '2026-03-0${index + 2}T10:00:00.000Z',
        });
      }
      await database.updateLearner(uid, {'xp': 50});
      // A backup holding none of those lessons (so none of their XP).
      await database.mergeLearnerBackup(uid, {
        'format': 1,
        'profile': {'xp': 0, 'created_at': '2026-01-01T00:00:00.000Z'},
      });
      expect(await _historyCount(database, uid, 'weekly_bonus_awarded'), 0);
      expect(await _xp(database, uid), 50);

      // A phone that gets those five lessons from the backup, where neither
      // phone gave the bonus, gives it once.
      final other = await phone('b');
      final backup = await database.exportLearnerBackup(uid);
      await other.mergeLearnerBackup(uid, backup);
      await other.mergeLearnerBackup(uid, backup);
      expect(await _historyCount(other, uid, 'weekly_bonus_awarded'), 1);
      expect(await _xp(other, uid), 50 + 25);
    });
  });

  group('quiz history from two phones', () {
    test('attempts on both phones are all kept, once', () async {
      final phoneA = await phone('a');
      final syncA = sync(phoneA);
      await syncA.restoreOnce();
      final phoneB = await phone('b');
      final syncB = sync(phoneB);
      await syncB.restoreOnce();

      // Each phone's first quiz result gets local ID 1.
      await phoneA.submitQuiz(uid, await _moduleId(phoneA), 0, [0]);
      await phoneB.submitQuiz(uid, await _moduleId(phoneB), 0, [1]);
      for (var round = 0; round < 3; round++) {
        await syncA.refresh(force: true);
        await syncB.refresh(force: true);
      }
      for (final database in [phoneA, phoneB]) {
        expect(await _historyCount(database, uid, 'quiz_completed'), 2);
        final results = await (await database.database).query(
          'quiz_results',
          where: 'uid = ?',
          whereArgs: [uid],
        );
        expect(results.map((row) => row['score']).toSet(), {100, 0});
      }
      expect(await _xp(phoneA, uid), await _xp(phoneB, uid));
    });

    test('older attempts with the same local ID on two phones are both kept',
        () async {
      // Older apps named quiz events "<uid>_quiz_<local result ID>".
      Map<String, Object?> event(String at, int score) => {
        'id': '${uid}_quiz_1',
        'event_type': 'quiz_completed',
        'entity_id': '1:0',
        'event_data_json': '{"score":$score,"result_id":1}',
        'created_at': at,
      };
      final database = await phone('a');
      await (await database.database).insert('learning_history', {
        ...event('2026-11-01T10:00:00.000Z', 100),
        'uid': uid,
      });
      final otherPhone = {
        'format': 1,
        'history': [event('2026-11-02T10:00:00.000Z', 50)],
      };
      await database.mergeLearnerBackup(uid, otherPhone);
      await database.mergeLearnerBackup(uid, otherPhone);
      expect(await _historyCount(database, uid, 'quiz_completed'), 2);

      // This phone's backup sent back to the other phone adds only the
      // attempt it lacked.
      final other = await phone('b');
      await (await other.database).insert('learning_history', {
        ...event('2026-11-02T10:00:00.000Z', 50),
        'uid': uid,
      });
      final mine = await database.exportLearnerBackup(uid);
      await other.mergeLearnerBackup(uid, mine);
      await other.mergeLearnerBackup(uid, mine);
      expect(await _historyCount(other, uid, 'quiz_completed'), 2);
    });
  });

  group('an older and a newer app version on one account', () {
    // The older version is the one on `main`: it adds lesson and bonus XP to
    // the total without recording awards (see _oldAppCompleteLesson).
    // Lessons happen on Wednesday 9 December 2026, local time, so all are
    // in one local day and week.
    var lessonTime = DateTime(2026, 12, 9, 10);
    DateTime nextLesson() =>
        lessonTime = lessonTime.add(const Duration(minutes: 1));

    setUp(() => lessonTime = DateTime(2026, 12, 9, 10));

    /// Two phones with [startXp] from before (the older version's backup,
    /// restored on the newer phone).
    Future<(LearningDatabase, LearningDatabase)> phones({
      int startXp = 100,
    }) async {
      final oldPhone = await phone('old');
      await oldPhone.updateLearner(uid, {'xp': startXp});
      final newPhone = await phone('new', clock: nextLesson);
      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      expect(await _xp(newPhone, uid), startXp);
      return (oldPhone, newPhone);
    }

    Future<void> oldLessons(LearningDatabase database, Iterable<int> lessons) async {
      final module = await _moduleId(database);
      for (final index in lessons) {
        await _oldAppCompleteLesson(database, uid, module, index, nextLesson());
      }
    }

    Future<void> newLessons(LearningDatabase database, Iterable<int> lessons) async {
      final module = await _moduleId(database);
      for (final index in lessons) {
        expect(await database.completeLesson(uid, module, index), isTrue);
      }
    }

    test('each phone earning the weekly bonus on its own gives it once',
        () async {
      final (oldPhone, newPhone) = await phones();
      // Each phone: five lessons (50), the day's bonus (5), the week's (25).
      await oldLessons(oldPhone, [0, 1, 2, 3, 4]);
      await newLessons(newPhone, [5, 6, 7, 8, 9]);
      expect(await _xp(oldPhone, uid), 180);
      expect(await _xp(newPhone, uid), 180);

      // 100 + ten lessons + one daily + one weekly bonus. Before this fix:
      // 260 (the older phone's 80 was counted again as baseline).
      final fromOld = await _upload(oldPhone, uid);
      await newPhone.mergeLearnerBackup(uid, fromOld);
      expect(await _xp(newPhone, uid), 230);
      expect(await _awardCount(newPhone, uid, 'weekly'), 1);
      expect(await _awardCount(newPhone, uid, 'daily'), 1);
      expect(await _awardCount(newPhone, uid, 'lesson'), 10);
      await newPhone.mergeLearnerBackup(uid, fromOld);
      expect(await _xp(newPhone, uid), 230);

      // The older phone takes the higher XP; nothing more is added back
      // and forth.
      await _oldAppMerge(oldPhone, uid, await _upload(newPhone, uid));
      expect(await _xp(oldPhone, uid), 230);
      expect(await _completed(oldPhone, uid), {0, 1, 2, 3, 4, 5, 6, 7, 8, 9});
      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      expect(await _xp(newPhone, uid), 230);
      await _oldAppMerge(oldPhone, uid, await _upload(newPhone, uid));
      expect(await _xp(oldPhone, uid), 230);
    });

    test('the same lesson on both phones counts once', () async {
      final (oldPhone, newPhone) = await phones();
      await oldLessons(oldPhone, [0]);
      await newLessons(newPhone, [0]);
      expect(await _xp(oldPhone, uid), 115);
      expect(await _xp(newPhone, uid), 115);

      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      expect(await _xp(newPhone, uid), 115);
      await _oldAppMerge(oldPhone, uid, await _upload(newPhone, uid));
      expect(await _xp(oldPhone, uid), 115);
    });

    test('five lessons only together earn the weekly bonus once', () async {
      final (oldPhone, newPhone) = await phones();
      await oldLessons(oldPhone, [0, 1, 2]);
      await newLessons(newPhone, [3, 4]);
      expect(await _xp(oldPhone, uid), 135);
      expect(await _xp(newPhone, uid), 125);

      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      expect(await _xp(newPhone, uid), 180);
      await _oldAppMerge(oldPhone, uid, await _upload(newPhone, uid));
      expect(await _xp(oldPhone, uid), 180);

      // The older phone's next lesson is its sixth this week: no bonus.
      await oldLessons(oldPhone, [5]);
      expect(await _xp(oldPhone, uid), 190);
      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      expect(await _xp(newPhone, uid), 190);
      expect(await _awardCount(newPhone, uid, 'weekly'), 1);
    });

    test('the older phone reaching five after a merge is counted once',
        () async {
      final (oldPhone, newPhone) = await phones();
      await oldLessons(oldPhone, [0, 1, 2]);
      await newLessons(newPhone, [3]);
      await _oldAppMerge(oldPhone, uid, await _upload(newPhone, uid));
      // The older version kept the higher XP (135), not the sum.
      expect(await _xp(oldPhone, uid), 135);
      await oldLessons(oldPhone, [4]); // Its fifth this week: +10 +25.
      expect(await _xp(oldPhone, uid), 170);
      await newLessons(newPhone, [5]);

      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      // 100 + six lessons + one daily + one weekly bonus.
      expect(await _xp(newPhone, uid), 190);
      expect(await _awardCount(newPhone, uid, 'weekly'), 1);
      expect(await _awardCount(newPhone, uid, 'daily'), 1);
    });

    test('a phone updated to the newer version keeps its XP', () async {
      final database = await phone('updated', clock: nextLesson);
      await database.updateLearner(uid, {'xp': 100});
      await oldLessons(database, [0, 1, 2, 3, 4, 5]);
      expect(await _xp(database, uid), 190);
      // The older version's last upload.
      store.backups[uid] = jsonEncode(await database.exportLearnerBackup(uid));

      // Updated: the same database, now synced by the newer version.
      final backup = sync(database);
      await backup.restoreOnce();
      expect(await _xp(database, uid), 190);
      expect(await backup.refresh(force: true), isFalse);
      expect(await _xp(database, uid), 190);

      // Its next lesson is the seventh this week, on the same day.
      await newLessons(database, [6]);
      expect(await _xp(database, uid), 200);
      expect(await _awardCount(database, uid, 'weekly'), 1);
      backup.schedulePush();
      await backup.flush();
      final again = await phone('again');
      await sync(again).restoreOnce();
      expect(await _xp(again, uid), 200);
    });

    test("a newer phone restoring an older phone's backup gets its XP",
        () async {
      final oldPhone = await phone('old');
      await oldPhone.updateLearner(uid, {'xp': 100});
      await oldLessons(oldPhone, [0, 1, 2, 3, 4]);
      final newPhone = await phone('new', clock: nextLesson);
      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      expect(await _xp(newPhone, uid), 180);
      expect(await _completed(newPhone, uid), {0, 1, 2, 3, 4});

      // Sixth lesson of the week and day: lesson XP only.
      await newLessons(newPhone, [5]);
      expect(await _xp(newPhone, uid), 190);
    });

    test('XP without a lesson or bonus behind it is never subtracted',
        () async {
      // Quiz XP and anything else the older version gave stay counted.
      final (oldPhone, newPhone) = await phones(startXp: 300);
      await oldLessons(oldPhone, [0, 1]);
      await oldPhone.updateLearner(uid, {
        'xp': (await _xp(oldPhone, uid)) + 7,
      });
      await newLessons(newPhone, [2]);
      final oldXp = await _xp(oldPhone, uid);
      final newXp = await _xp(newPhone, uid);
      expect(oldXp, 300 + 25 + 7);
      expect(newXp, 300 + 15);

      await newPhone.mergeLearnerBackup(uid, await _upload(oldPhone, uid));
      final merged = await _xp(newPhone, uid);
      expect(merged, 300 + 7 + 30 + 5);
      expect(merged, greaterThanOrEqualTo(oldXp));
      expect(merged, greaterThanOrEqualTo(newXp));
    });
  });
}
