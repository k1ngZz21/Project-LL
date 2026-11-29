import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/progress_backup_store.dart';
import 'package:learnlite/core/progress_backup_sync.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _uid = 'ana-uid';

/// Tester report: a fresh install or a second login reset the learner to
/// "Create avatar" with no progress. These tests play the three checks the
/// testers will repeat: fresh install, second login, airplane mode.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory folder;
  final opened = <LearningDatabase>[];

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('learnlite_backup_');
  });

  tearDown(() async {
    for (final db in opened) {
      await db.close();
    }
    opened.clear();
    if (await folder.exists()) await folder.delete(recursive: true);
  });

  /// One phone (one install): its own database file, seeded like the app.
  Future<LearningDatabase> phone(String name) async {
    final database = LearningDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(folder.path, '$name.db'),
    );
    opened.add(database);
    final repository = LocalVocabularyRepository();
    await database.seedVocabularyIfChanged(repository);
    await database.seedWorkbookModulesIfChanged(repository);
    await database.ensureLearner(
      uid: _uid,
      email: 'ana@learnlite.test',
      fullName: '',
    );
    return database;
  }

  Future<int> firstModule(LearningDatabase db) async =>
      (await db.modules(uid: _uid)).first['id']! as int;

  /// A learner who set up an avatar and finished two lessons with a quiz.
  Future<void> study(LearningDatabase db) async {
    await db.updateLearner(_uid, {
      'full_name': 'Ana Reyes',
      'nickname': 'Ana',
      'avatar_id': 'weaver',
      'avatar_completed': 1,
    });
    await db.markProfileSaved(_uid);
    final module = await firstModule(db);
    await db.completeLesson(_uid, module, 0);
    await db.completeLesson(_uid, module, 1);
    final quiz = await db.module(module, uid: _uid);
    final questions =
        ((quiz!['lessons'] as List).first as Map)['quiz'] as List? ?? const [];
    if (questions.isNotEmpty) {
      await db.submitQuiz(_uid, module, 0, List.filled(questions.length, 0));
    }
    final words = await db.vocabulary();
    await db.setVocabularyProgress(
      uid: _uid,
      vocabularyId: words.first['id']! as int,
      learned: true,
      bookmarked: false,
    );
  }

  Future<Map<String, Object?>> learner(LearningDatabase db) async =>
      (await db.learner(_uid))!;

  group('store: snapshot and restore', () {
    test(
      'a fresh install restores profile, lessons, quiz, words and XP',
      () async {
        final a = await phone('a');
        await study(a);
        final before = await learner(a);
        final snapshot = jsonDecode(jsonEncode(await a.progressSnapshot(_uid)));

        final b = await phone('b'); // fresh install: empty profile
        expect((await learner(b))['avatar_completed'], 0);
        final result = await b.applyProgressBackup(_uid, snapshot);

        final after = await learner(b);
        expect(result.profileRestored, isTrue);
        expect(
          after['avatar_completed'],
          1,
          reason: 'no "Create avatar" again',
        );
        expect(after['full_name'], 'Ana Reyes');
        expect(after['xp'], before['xp']);
        expect(result.lessonsAdded, 2);
        final module = await firstModule(b);
        final progress = await b.moduleProgress(_uid, module);
        expect(progress!['completed_lesson_indices'], [0, 1]);
        final learned = await b.vocabularyProgress(_uid);
        expect(learned.where((row) => row['is_learned'] == 1), hasLength(1));
      },
    );

    test(
      'an empty fresh profile is never sent, so it cannot replace the real one',
      () async {
        final b = await phone('b');
        final snapshot = await b.progressSnapshot(_uid);
        expect(snapshot.containsKey('profile'), isFalse);
        expect(snapshot['lessons'], isEmpty);
      },
    );

    test('applying the same backup twice changes nothing more', () async {
      final a = await phone('a');
      await study(a);
      final snapshot = jsonDecode(jsonEncode(await a.progressSnapshot(_uid)));
      final b = await phone('b');
      await b.applyProgressBackup(_uid, snapshot);
      final once = await learner(b);
      final again = await b.applyProgressBackup(_uid, snapshot);
      expect(again.lessonsAdded, 0);
      expect((await learner(b))['xp'], once['xp']);
      expect(await b.quizAttempts(_uid, await firstModule(b), 0), hasLength(1));
    });

    test('XP from two phones adds up and survives later syncs', () async {
      final a = await phone('a');
      await study(a);
      final aXp = (await learner(a))['xp']! as int;
      final b = await phone('b');
      await b.applyProgressBackup(
        _uid,
        jsonDecode(jsonEncode(await a.progressSnapshot(_uid))),
      );
      // Phone B earns more on its own.
      await b.completeLesson(_uid, await firstModule(b), 2);
      final bXp = (await learner(b))['xp']! as int;
      expect(bXp, greaterThan(aXp));
      final bSnapshot = await b.progressSnapshot(_uid);
      final ownB = (bSnapshot['xp_by_device']! as Map).values.single as int;
      expect(ownB, bXp - aXp, reason: 'B reports only the XP it earned');
      // A stale backup (only A's XP) must not lower B's total.
      await b.applyProgressBackup(
        _uid,
        jsonDecode(jsonEncode(await a.progressSnapshot(_uid))),
      );
      expect((await learner(b))['xp'], bXp);
    });

    test('a newer local profile is kept over an older backup', () async {
      final a = await phone('a');
      await study(a);
      final old = jsonDecode(jsonEncode(await a.progressSnapshot(_uid)));
      await a.updateLearner(_uid, {'full_name': 'Ana R. Cruz'});
      await a.markProfileSaved(
        _uid,
        at: DateTime.now().add(const Duration(minutes: 1)),
      );
      final result = await a.applyProgressBackup(_uid, old);
      expect(result.profileRestored, isFalse);
      expect((await learner(a))['full_name'], 'Ana R. Cruz');
    });

    test('items for modules not on this phone wait for a later sync', () async {
      final b = await phone('b');
      final result = await b.applyProgressBackup(_uid, {
        'lessons': [
          {
            'module': 'server:99',
            'lesson': 0,
            'completed_at': '2026-11-20T09:00:00Z',
          },
        ],
      });
      expect(result.lessonsAdded, 0);
      expect(result.waitingForContent, 1);
    });

    test('server timestamps are stored in the local text form', () async {
      final a = await phone('a');
      await study(a);
      final snapshot = jsonDecode(
        jsonEncode(await a.progressSnapshot(_uid)),
      ) as Map<String, dynamic>;
      // The server re-serialises as "...:00Z" without fractions.
      for (final lesson in snapshot['lessons'] as List) {
        final at = DateTime.parse(lesson['completed_at'] as String);
        lesson['completed_at'] = '${at.toIso8601String().split('.').first}Z';
      }
      final b = await phone('b');
      await b.applyProgressBackup(_uid, snapshot);
      final db = await b.database;
      final rows = await db.query(
        'lesson_completions',
        where: 'uid = ?',
        whereArgs: [_uid],
      );
      for (final row in rows) {
        expect(row['completed_at'] as String, endsWith('.000Z'));
      }
    });
  });

  group('sync service', () {
    ProgressBackupSync service(
      LearningDatabase db,
      http.Client client, {
      String? Function()? uid,
    }) => ProgressBackupSync(
      database: db,
      endpoint: () => Uri.parse('http://classroom.test/learner/backup'),
      idTokenProvider: () async => 'token',
      uidProvider: uid ?? () => _uid,
      client: client,
      debounce: Duration.zero,
      retryInterval: const Duration(hours: 1),
    );

    test(
      'airplane mode: not synced, nothing reset, sent when back online',
      () async {
        final a = await phone('a');
        await study(a);
        final xp = (await learner(a))['xp'];
        var online = false;
        Map<String, dynamic>? received;
        final client = MockClient((request) async {
          if (!online) throw const SocketException('Network is unreachable');
          received = jsonDecode(request.body) as Map<String, dynamic>;
          expect(request.headers['Authorization'], 'Bearer token');
          return http.Response(
            jsonEncode({'exists': true, 'backup': received}),
            200,
          );
        });
        final sync = service(a, client);
        addTearDown(sync.reset);

        final offline = await sync.sync();
        expect(offline.state, BackupSyncState.notSynced);
        expect(offline.message, contains('Not synced yet'));
        expect(
          (await learner(a))['xp'],
          xp,
          reason: 'offline never resets progress',
        );
        expect((await learner(a))['avatar_completed'], 1);

        online = true;
        final back = await sync.sync();
        expect(back.state, BackupSyncState.synced);
        expect(
          received!['lessons'],
          hasLength(2),
          reason: 'offline lessons were sent',
        );
      },
    );

    test(
      'second login on a fresh install restores the avatar before routing',
      () async {
        final a = await phone('a');
        await study(a);
        final stored = jsonDecode(jsonEncode(await a.progressSnapshot(_uid)));
        final b = await phone('b');
        final client = MockClient(
          (_) async => http.Response(
            jsonEncode({'exists': true, 'backup': stored}),
            200,
          ),
        );
        final sync = service(b, client);
        final result = await sync.sync();
        expect(result.state, BackupSyncState.synced);
        expect(result.restored!.profileRestored, isTrue);
        expect((await learner(b))['avatar_completed'], 1);
      },
    );

    test('a server error is "not synced", never a reset', () async {
      final b = await phone('b');
      final sync = service(
        b,
        MockClient((_) async => http.Response('nope', 500)),
      );
      addTearDown(sync.reset);
      expect((await sync.sync()).state, BackupSyncState.notSynced);
      expect((await learner(b))['avatar_completed'], 0);
    });

    test('guests and builds without a server never sync', () async {
      final b = await phone('b');
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      final guest = service(b, client, uid: () => null);
      expect((await guest.sync()).state, BackupSyncState.unavailable);
      expect(calls, 0);
    });
  });
}
