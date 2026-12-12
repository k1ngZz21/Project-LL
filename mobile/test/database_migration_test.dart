import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Version 4 adds the Tutor conversation table. Upgrading keeps every
/// learner's progress, and installing an older app build over a newer one
/// (a downgrade) keeps it too.
void main() {
  sqfliteFfiInit();

  late Directory folder;
  late String path;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('learnlite_migration_');
    path = p.join(folder.path, 'learnlite.db');
  });

  tearDown(() async {
    if (await folder.exists()) await folder.delete(recursive: true);
  });

  Future<LearningDatabase> openCurrent() async {
    final database = LearningDatabase(
      factory: databaseFactoryFfi,
      databasePath: path,
    );
    await database.database;
    return database;
  }

  /// Makes the file look like an app build from before version 4: no
  /// Tutor table and user_version 3, with a learner's progress in it.
  Future<void> makeVersionThreeFile() async {
    final database = await openCurrent();
    await database.createLearner(
      uid: 'learner-1',
      email: 'maria@example.com',
      username: 'maria',
      fullName: 'Maria',
      learningPreference: 'Both',
    );
    await database.saveTutorDraft('learner-1', 'ask', 'keep me');
    final db = await database.database;
    await db.execute('DROP TABLE tutor_messages');
    await db.execute('PRAGMA user_version = 3');
    await database.close();
  }

  test('upgrading from version 3 adds the Tutor table and keeps data', () async {
    await makeVersionThreeFile();
    final database = await openCurrent();
    addTearDown(database.close);
    final db = await database.database;
    expect(await db.getVersion(), 4);
    expect((await database.learner('learner-1'))?['username'], 'maria');
    expect(await database.tutorDraft('learner-1', 'ask'), 'keep me');
    await database.addTutorMessage(
      uid: 'learner-1',
      conversation: 'ask',
      role: 'user',
      content: 'Hello',
      status: 'done',
    );
    expect(await database.tutorMessages('learner-1', 'ask'), hasLength(1));
  });

  test('an older build opening the newer file drops nothing', () async {
    final current = await openCurrent();
    await current.createLearner(
      uid: 'learner-1',
      email: 'maria@example.com',
      username: 'maria',
      fullName: 'Maria',
      learningPreference: 'Both',
    );
    await current.addTutorMessage(
      uid: 'learner-1',
      conversation: 'ask',
      role: 'user',
      content: 'Saved before the downgrade',
      status: 'done',
    );
    await current.close();

    // An app build that knows only version 3 (no onDowngrade, as in every
    // build released before version 4).
    final older = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(version: 3),
    );
    expect(await older.getVersion(), 3);
    expect(await older.query('learners'), hasLength(1));
    await older.close();

    // The newer build installed again: upgrade runs again, harmlessly.
    final again = await openCurrent();
    addTearDown(again.close);
    expect(await (await again.database).getVersion(), 4);
    expect((await again.learner('learner-1'))?['username'], 'maria');
    final messages = await again.tutorMessages('learner-1', 'ask');
    expect(messages.single['content'], 'Saved before the downgrade');
  });

  test('this build opening a file from a future version drops nothing',
      () async {
    final current = await openCurrent();
    await current.createLearner(
      uid: 'learner-1',
      email: 'maria@example.com',
      username: 'maria',
      fullName: 'Maria',
      learningPreference: 'Both',
    );
    final db = await current.database;
    await db.execute('PRAGMA user_version = 9');
    await current.close();

    final reopened = await openCurrent();
    addTearDown(reopened.close);
    expect((await reopened.learner('learner-1'))?['username'], 'maria');
    expect(await (await reopened.database).getVersion(), 4);
  });
}
