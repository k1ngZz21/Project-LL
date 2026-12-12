import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/bundled_learning_content.dart';
import 'package:learnlite/core/learner_backup.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A phone: its own in-memory database with the bundled module installed.
/// [extraModuleFirst] gives the bundled module a different local ID, as on
/// a phone that installed content in another order.
Future<LearningDatabase> _phone({bool extraModuleFirst = false}) async {
  final database = LearningDatabase(
    factory: databaseFactoryFfi,
    databasePath: inMemoryDatabasePath,
  );
  await database.database;
  if (extraModuleFirst) {
    await database.saveModule({
      'title': 'Admin module',
      'is_published': true,
      'lessons': [
        {'title': 'One', 'content': 'Text'},
      ],
    });
  }
  await database.seedBundledModule(
    key: bundledOfflineModuleKey,
    module: bundledOfflineModule,
  );
  await (await database.database).insert('vocabulary', {
    'source_key': 'vocabulary:test.xlsx:2',
    'source_file': 'test.xlsx',
    'source_row': 2,
    'english': 'water',
  });
  return database;
}

Future<int> _bundledModuleId(LearningDatabase database) async {
  final rows = await (await database.database).query(
    'app_metadata',
    where: 'key = ?',
    whereArgs: ['bundled_module:$bundledOfflineModuleKey'],
  );
  return int.parse(rows.single['value']! as String);
}

Future<int> _count(LearningDatabase database, String table, String uid) async {
  final rows = await (await database.database).rawQuery(
    'SELECT COUNT(*) AS c FROM $table WHERE uid = ?',
    [uid],
  );
  return rows.single['c']! as int;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  const uid = 'learner-1';

  /// The first phone: an account with an avatar, a finished lesson, a quiz,
  /// a learned word and a tutor setting. Returns its backup.
  Future<Map<String, Object?>> firstPhoneBackup() async {
    final phone = await _phone();
    await phone.createLearner(
      uid: uid,
      email: 'maria@example.com',
      username: 'maria',
      fullName: 'Maria Santos',
      learningPreference: 'both',
    );
    await phone.updateLearner(uid, {
      'nickname': 'Mia',
      'avatar_id': 'avatar_3',
      'outfit_color': 'green',
      'avatar_completed': 1,
    });
    final moduleId = await _bundledModuleId(phone);
    await phone.startLesson(uid, moduleId, 0);
    await phone.submitQuiz(uid, moduleId, 0, [0]);
    final word = await (await phone.database).query('vocabulary');
    await phone.setVocabularyProgress(
      uid: uid,
      vocabularyId: word.single['id']! as int,
      learned: true,
      bookmarked: false,
    );
    await (await phone.database).insert('app_metadata', {
      'key': 'tutor_state_v1:$uid',
      'value': '{"level":"beginner"}',
    });
    final backup = await phone.exportLearnerBackup(uid);
    await phone.close();
    // What Firestore returns: the JSON round trip.
    return Map<String, Object?>.from(jsonDecode(jsonEncode(backup)) as Map);
  }

  test('a reinstalled phone gets the profile and progress back', () async {
    final backup = await firstPhoneBackup();
    await Future<void>.delayed(const Duration(milliseconds: 5));

    final phone = await _phone(extraModuleFirst: true);
    // Signing in after a reinstall makes a fresh profile from the email.
    await phone.ensureLearner(
      uid: uid,
      email: 'maria@example.com',
      fullName: '',
    );
    await phone.mergeLearnerBackup(uid, backup);

    final learner = (await phone.learner(uid))!;
    expect(learner['username'], 'maria');
    expect(learner['full_name'], 'Maria Santos');
    expect(learner['nickname'], 'Mia');
    expect(learner['avatar_id'], 'avatar_3');
    expect(learner['avatar_completed'], 1);
    expect(learner['xp'], (backup['profile']! as Map)['xp']);
    expect(learner['xp'], greaterThan(0));
    expect(learner['created_at'], (backup['profile']! as Map)['created_at']);

    // The module has another local ID here; progress follows it.
    final moduleId = await _bundledModuleId(phone);
    final completions = await (await phone.database).query(
      'lesson_completions',
      where: 'uid = ?',
      whereArgs: [uid],
    );
    expect(completions.single['module_id'], moduleId);
    final resume = await phone.moduleProgress(uid, moduleId);
    expect(resume?['last_lesson_index'], 0);
    expect(await _count(phone, 'quiz_results', uid), 1);
    expect(
      await _count(phone, 'learning_history', uid),
      (backup['history']! as List).length,
    );
    final words = await phone.vocabularyProgress(uid);
    expect(words.single['is_learned'], 1);
    final tutor = await (await phone.database).query(
      'app_metadata',
      where: 'key = ?',
      whereArgs: ['tutor_state_v1:$uid'],
    );
    expect(tutor.single['value'], '{"level":"beginner"}');

    // A new quiz after the restore does not clash with restored history.
    await phone.submitQuiz(uid, moduleId, 0, [0]);
    expect(await _count(phone, 'quiz_results', uid), 2);
    await phone.close();
  });

  test('merging the same backup twice adds nothing', () async {
    final backup = await firstPhoneBackup();
    final phone = await _phone();
    await phone.ensureLearner(uid: uid, email: 'maria@example.com', fullName: '');
    await phone.mergeLearnerBackup(uid, backup);
    final once = await phone.exportLearnerBackup(uid);
    await phone.mergeLearnerBackup(uid, backup);
    await phone.mergeLearnerBackup(uid, once);
    final twice = await phone.exportLearnerBackup(uid);
    expect(jsonEncode(twice), jsonEncode(once));
    await phone.close();
  });

  test('the original phone keeps its own newer profile', () async {
    final phone = await _phone();
    await phone.createLearner(
      uid: uid,
      email: 'maria@example.com',
      username: 'maria',
      fullName: 'Maria Santos',
      learningPreference: 'both',
    );
    final older = await phone.exportLearnerBackup(uid);
    await phone.updateLearner(uid, {
      'full_name': 'Maria S.',
      'avatar_id': 'avatar_1',
      'avatar_completed': 1,
    });
    await phone.mergeLearnerBackup(
      uid,
      Map<String, Object?>.from(jsonDecode(jsonEncode(older)) as Map),
    );
    final learner = (await phone.learner(uid))!;
    expect(learner['full_name'], 'Maria S.');
    expect(learner['avatar_id'], 'avatar_1');
    await phone.close();
  });

  test('progress in a module this phone lacks is kept for later', () async {
    final phone = await _phone();
    await phone.ensureLearner(uid: uid, email: 'maria@example.com', fullName: '');
    final missing = {
      'module': 'server_module:999',
      'lesson_index': 2,
      'completed_at': '2026-11-01T10:00:00.000Z',
    };
    await phone.mergeLearnerBackup(uid, {
      'format': learnerBackupFormat,
      'lesson_completions': [missing],
    });
    expect(await _count(phone, 'lesson_completions', uid), 0);
    final backup = await phone.exportLearnerBackup(uid);
    expect(backup['lesson_completions'], [missing]);
    await phone.close();
  });

  test('progress on a word this phone lacks is kept for later', () async {
    // A new phone restores before it downloads the server dictionary.
    final phone = await _phone();
    await phone.ensureLearner(uid: uid, email: 'maria@example.com', fullName: '');
    final missing = {
      'word': 'server:42',
      'is_learned': 1,
      'is_bookmarked': 0,
      'updated_at': '2026-11-01T10:00:00.000Z',
    };
    await phone.mergeLearnerBackup(uid, {
      'format': learnerBackupFormat,
      'words': [missing],
    });
    expect(await _count(phone, 'vocabulary_progress', uid), 0);
    expect((await phone.exportLearnerBackup(uid))['words'], [missing]);

    // The word arrives with the server dictionary: the next merge places it.
    await (await phone.database).insert('vocabulary', {
      'source_key': 'server:42',
      'source_file': 'server',
      'english': 'river',
    });
    await phone.mergeLearnerBackup(uid, {
      'format': learnerBackupFormat,
      'words': [missing],
    });
    expect(await _count(phone, 'vocabulary_progress', uid), 1);
    expect((await phone.exportLearnerBackup(uid))['words'], [missing]);
    await phone.close();
  });

  test('a kept word is sent once after this phone records it', () async {
    final phone = await _phone();
    await phone.ensureLearner(uid: uid, email: 'maria@example.com', fullName: '');
    await phone.mergeLearnerBackup(uid, {
      'format': learnerBackupFormat,
      'words': [
        {
          'word': 'server:42',
          'is_learned': 1,
          'is_bookmarked': 0,
          'updated_at': '2026-11-01T10:00:00.000Z',
        },
      ],
    });
    final id = await (await phone.database).insert('vocabulary', {
      'source_key': 'server:42',
      'source_file': 'server',
      'english': 'river',
    });
    await phone.setVocabularyProgress(
      uid: uid,
      vocabularyId: id,
      learned: false,
      bookmarked: true,
    );
    final words = (await phone.exportLearnerBackup(uid))['words']! as List;
    expect(words, hasLength(1));
    expect((words.single as Map)['is_bookmarked'], 1);
    await phone.close();
  });

  test('a backup from a newer app version is refused', () async {
    final phone = await _phone();
    await phone.ensureLearner(uid: uid, email: 'maria@example.com', fullName: '');
    expect(
      () => phone.mergeLearnerBackup(uid, {'format': learnerBackupFormat + 1}),
      throwsFormatException,
    );
    await phone.close();
  });
}
