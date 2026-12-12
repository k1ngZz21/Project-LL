import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../features/content/local_vocabulary.dart';
import 'local_day.dart';
import 'workbook_modules.dart';

/// XP an older app version gave without recording an award (see
/// [LearningDatabase.unrecordedLegacyXpAwards]).
typedef LegacyXpAward = ({String id, int amount, String reason, String at});

class LearningDatabase {
  LearningDatabase({
    this.factory,
    this.databasePath,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  static final instance = LearningDatabase();

  final DatabaseFactory? factory;
  final String? databasePath;

  /// Source of the current time for local-day rewards logic. Tests inject a
  /// fixed clock.
  final DateTime Function() clock;
  Future<Database>? _opening;

  /// Opens the database once and shares the result. A failed open is not
  /// cached, so the next call retries instead of failing forever.
  Future<Database> get database => _opening ??= _open().then(
    (db) => db,
    onError: (Object error, StackTrace stackTrace) {
      _opening = null;
      Error.throwWithStackTrace(error, stackTrace);
    },
  );

  Future<void> close() async {
    final opened = _opening;
    _opening = null;
    if (opened != null) await (await opened).close();
  }

  Future<Database> _open() async {
    final databaseOpener = factory ?? databaseFactory;
    final path =
        databasePath ?? p.join(await getDatabasesPath(), 'learnlite.db');
    return databaseOpener.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await _createVersionOne(db);
          await _createVersionTwo(db);
          await _upgradeToThree(db);
          await _upgradeToFour(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 1 && newVersion >= 1) {
            await _createVersionOne(db);
          }
          if (oldVersion < 2 && newVersion >= 2) {
            await _createVersionTwo(db);
          }
          if (oldVersion < 3 && newVersion >= 3) {
            await _upgradeToThree(db);
          }
          if (oldVersion < 4 && newVersion >= 4) {
            await _upgradeToFour(db);
          }
        },
        // An older app build installed over this one opens a newer
        // database. Every upgrade only adds tables, columns and indexes
        // (all IF NOT EXISTS), so the older build simply ignores what it
        // does not know and nothing is dropped; reinstalling the newer
        // build runs the upgrade again without harm. Never switch this to
        // onDatabaseDowngradeDelete: it would erase the learner's progress.
        onDowngrade: (db, oldVersion, newVersion) async {},
      ),
    );
  }

  Future<void> _createVersionOne(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS learners (
        uid TEXT PRIMARY KEY,
        email TEXT NOT NULL,
        username TEXT NOT NULL COLLATE NOCASE UNIQUE,
        full_name TEXT NOT NULL,
        nickname TEXT,
        avatar_id TEXT,
        outfit_color TEXT,
        avatar_completed INTEGER NOT NULL DEFAULT 0,
        learning_preference TEXT NOT NULL DEFAULT 'both',
        xp INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        last_login TEXT,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vocabulary (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_key TEXT NOT NULL UNIQUE,
        source_file TEXT NOT NULL,
        source_row INTEGER,
        english TEXT NOT NULL DEFAULT '',
        bisaya TEXT NOT NULL DEFAULT '',
        subanen TEXT NOT NULL DEFAULT '',
        module TEXT NOT NULL DEFAULT '',
        topic TEXT NOT NULL DEFAULT '',
        variety TEXT NOT NULL DEFAULT '',
        alternate_forms TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT '',
        review_status TEXT NOT NULL DEFAULT '',
        notes TEXT NOT NULL DEFAULT '',
        pronunciation TEXT,
        audio_url TEXT,
        is_verified INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS learning_modules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        is_published INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS lessons (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        module_id INTEGER NOT NULL REFERENCES learning_modules(id) ON DELETE CASCADE,
        lesson_index INTEGER NOT NULL,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        phrase TEXT,
        pronunciation TEXT,
        audio_url TEXT,
        image_url TEXT,
        cultural_note TEXT,
        keywords_json TEXT NOT NULL DEFAULT '[]',
        UNIQUE (module_id, lesson_index)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS quiz_questions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        lesson_id INTEGER NOT NULL REFERENCES lessons(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        question TEXT NOT NULL,
        correct_answer_index INTEGER NOT NULL,
        explanation TEXT,
        UNIQUE (lesson_id, position)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS quiz_answers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        question_id INTEGER NOT NULL REFERENCES quiz_questions(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        answer_text TEXT NOT NULL,
        UNIQUE (question_id, position)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS quiz_results (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
        module_id INTEGER REFERENCES learning_modules(id) ON DELETE SET NULL,
        lesson_index INTEGER NOT NULL,
        score INTEGER NOT NULL,
        total_questions INTEGER NOT NULL,
        correct_answers INTEGER NOT NULL,
        answers_json TEXT NOT NULL,
        completed_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> _upgradeToThree(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(learners)');
    if (!columns.any((column) => column['name'] == 'last_login')) {
      await db.execute('ALTER TABLE learners ADD COLUMN last_login TEXT');
    }
    await db.execute('''
      UPDATE learners
      SET last_login = COALESCE(last_login, updated_at, created_at)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_quiz_results_owner_attempt
      ON quiz_results(uid, module_id, lesson_index, completed_at DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_learning_history_owner_created
      ON learning_history(uid, created_at DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_dictionary_searches_owner_created
      ON dictionary_searches(uid, created_at DESC)
    ''');
  }

  /// Version 4: the AI Tutor conversation, kept on the phone so a closed
  /// screen, a lost connection or an app restart never loses it. Only
  /// added; nothing existing changes.
  Future<void> _upgradeToFour(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tutor_messages (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL,
        conversation TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('user', 'assistant', 'notice')),
        content TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'done',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        archived INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_tutor_messages_owner_conversation
      ON tutor_messages(uid, conversation, archived, id)
    ''');
  }

  Future<void> _createVersionTwo(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS learning_progress (
        uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
        module_id INTEGER NOT NULL REFERENCES learning_modules(id) ON DELETE CASCADE,
        last_lesson_index INTEGER,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (uid, module_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS lesson_completions (
        uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
        module_id INTEGER NOT NULL REFERENCES learning_modules(id) ON DELETE CASCADE,
        lesson_index INTEGER NOT NULL,
        completed_at TEXT NOT NULL,
        PRIMARY KEY (uid, module_id, lesson_index)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS vocabulary_progress (
        uid TEXT NOT NULL REFERENCES learners(uid) ON DELETE CASCADE,
        vocabulary_id INTEGER NOT NULL REFERENCES vocabulary(id) ON DELETE CASCADE,
        is_learned INTEGER NOT NULL DEFAULT 0,
        is_bookmarked INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (uid, vocabulary_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS learning_history (
        id TEXT PRIMARY KEY,
        uid TEXT,
        event_type TEXT NOT NULL,
        entity_id TEXT,
        event_data_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS dictionary_searches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL,
        query TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS content_packs (
        id TEXT PRIMARY KEY,
        type TEXT NOT NULL,
        title TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        data_json TEXT NOT NULL,
        media_json TEXT NOT NULL DEFAULT '{}',
        downloaded_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_resources (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        media_type TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        module_id INTEGER,
        lesson_index INTEGER,
        vocabulary_id INTEGER,
        bytes BLOB NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
  }

  static const vocabularySeedFingerprintKey = 'vocabulary_seed_fingerprint_v1';
  static const workbookModulesFingerprintKey =
      'workbook_modules_fingerprint_v1';

  /// Imports the bundled vocabulary only when its fingerprint differs from
  /// the one stored at the last import. Returns whether an import ran.
  Future<bool> seedVocabularyIfChanged(
    LocalVocabularyRepository repository,
  ) async {
    final fingerprint = await repository.fingerprint();
    final stored = await (await database).query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [vocabularySeedFingerprintKey],
      limit: 1,
    );
    if (stored.isNotEmpty && stored.single['value'] == fingerprint) {
      return false;
    }
    await seedVocabulary(await repository.load(), fingerprint: fingerprint);
    return true;
  }

  /// Adds new workbook rows and updates existing ones (matched by
  /// `source_key`) so corrected workbooks reach devices that already have
  /// the data. Admin-managed fields — `is_verified`, `is_active`,
  /// `pronunciation`, `audio_url` — are never overwritten, and the review
  /// status of an admin-verified entry is kept.
  Future<void> seedVocabulary(
    LocalVocabularyCatalog catalog, {
    String? fingerprint,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      // One batch per dataset: the dictionary alone has about 15,000 rows,
      // and a database round trip per row made the first import slow. Each
      // row is an UPDATE (no-op for a new row) followed by an INSERT that is
      // ignored when the row already exists (unique `source_key`).
      Future<void> upsertRows(
        List<LocalVocabularyEntry> entries,
        String dataset,
      ) async {
        final batch = txn.batch();
        for (final entry in entries) {
          final sourceKey = '$dataset:${entry.sourceFile}:${entry.sourceRow}';
          batch.rawUpdate(
            'UPDATE vocabulary SET source_file = ?, source_row = ?, '
            'english = ?, bisaya = ?, subanen = ?, module = ?, topic = ?, '
            'variety = ?, alternate_forms = ?, source = ?, notes = ?, '
            'review_status = CASE WHEN is_verified = 1 THEN review_status ELSE ? END '
            'WHERE source_key = ?',
            [
              entry.sourceFile,
              entry.sourceRow,
              entry.english,
              entry.bisaya,
              entry.subanen,
              entry.module,
              entry.topic,
              entry.variety,
              entry.alternateForms,
              entry.source,
              entry.notes,
              entry.reviewStatus,
              sourceKey,
            ],
          );
          batch.insert('vocabulary', {
            'source_key': sourceKey,
            'source_file': entry.sourceFile,
            'source_row': entry.sourceRow,
            'english': entry.english,
            'bisaya': entry.bisaya,
            'subanen': entry.subanen,
            'module': entry.module,
            'topic': entry.topic,
            'variety': entry.variety,
            'alternate_forms': entry.alternateForms,
            'source': entry.source,
            'review_status': entry.reviewStatus,
            'notes': entry.notes,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        await batch.commit(noResult: true);
      }

      await upsertRows(catalog.vocabulary, 'vocabulary');
      await upsertRows(catalog.stillNeeded, 'still-needed');
      await upsertRows(catalog.starterList, 'starter-list');
      await upsertRows(catalog.dictionary, 'dictionary');
      await txn.insert('app_metadata', {
        'key': 'vocabulary_source_row_counts_v1',
        'value': jsonEncode(catalog.sourceRowCounts),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (fingerprint != null) {
        await txn.insert('app_metadata', {
          'key': vocabularySeedFingerprintKey,
          'value': fingerprint,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<LocalVocabularyCatalog> vocabularyCatalog({String? uid}) async {
    final db = await database;
    final rows = await db.query(
      'vocabulary',
      orderBy: 'source_file, source_row, id',
    );
    final progress = uid == null
        ? const <Map<String, Object?>>[]
        : await db.query(
            'vocabulary_progress',
            where: 'uid = ?',
            whereArgs: [uid],
          );
    final progressById = {
      for (final item in progress) item['vocabulary_id']: item,
    };
    final vocabulary = <LocalVocabularyEntry>[];
    final stillNeeded = <LocalVocabularyEntry>[];
    final starterList = <LocalVocabularyEntry>[];
    final dictionary = <LocalVocabularyEntry>[];
    for (final row in rows) {
      // Entries an admin deactivated are hidden everywhere learners look.
      if (row['is_active'] == 0) continue;
      final sourceKey = row['source_key']! as String;
      final kind = sourceKey.split(':').first;
      // Admin-created entries have no workbook row (F11); they are listed
      // with the workbook vocabulary using row 0 ("not from a workbook row").
      // Entries synced from the LearnLite server are treated the same way.
      final sourceRow =
          row['source_row'] ?? (kind == 'admin' || kind == 'server' ? 0 : null);
      if (sourceRow is! int) continue;
      final entryProgress = progressById[row['id']];
      final entry = LocalVocabularyEntry(
        id: row['id']! as int,
        english: row['english']! as String,
        bisaya: row['bisaya']! as String,
        subanen: row['subanen']! as String,
        module: row['module']! as String,
        topic: row['topic']! as String,
        variety: row['variety'] as String? ?? '',
        alternateForms: row['alternate_forms'] as String? ?? '',
        source: row['source'] as String? ?? '',
        reviewStatus: row['review_status'] as String? ?? 'Pending review',
        notes: row['notes'] as String? ?? '',
        sourceFile: row['source_file'] as String? ?? 'LearnLite local entry',
        sourceRow: sourceRow,
        isLearned: entryProgress?['is_learned'] == 1,
        isBookmarked: entryProgress?['is_bookmarked'] == 1,
      );
      switch (kind) {
        case 'vocabulary':
        case 'admin':
        case 'server':
          vocabulary.add(entry);
        case 'still-needed':
          stillNeeded.add(entry);
        case 'starter-list':
          starterList.add(entry);
        case 'dictionary':
          dictionary.add(entry);
      }
    }

    final countRows = await db.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['vocabulary_source_row_counts_v1'],
      limit: 1,
    );
    final decodedCounts = countRows.isEmpty
        ? const <String, dynamic>{}
        : jsonDecode(countRows.single['value']! as String) as Map;
    return LocalVocabularyCatalog(
      vocabulary: vocabulary,
      starterList: starterList,
      stillNeeded: stillNeeded,
      dictionary: dictionary,
      sourceRowCounts: {
        'vocabulary': decodedCounts['vocabulary'] as int? ?? vocabulary.length,
        'still_needed':
            decodedCounts['still_needed'] as int? ?? stillNeeded.length,
        'starter_list':
            decodedCounts['starter_list'] as int? ?? starterList.length,
        'dictionary': decodedCounts['dictionary'] as int? ?? dictionary.length,
      },
    );
  }

  /// Erases one deleted account's records from this phone, in one
  /// transaction: its profile, lesson and quiz progress, word progress,
  /// history, dictionary searches and per-account settings
  /// (`app_metadata` keys ending in `:<uid>`). Other accounts, the guest
  /// profile and the shared lessons and vocabulary are never touched.
  Future<void> deleteLearnerData(String uid) async {
    if (uid.trim().isEmpty || uid == 'offline-guest') {
      throw ArgumentError.value(uid, 'uid', 'not a deletable account');
    }
    final db = await database;
    await db.transaction((txn) async {
      for (final table in const [
        'quiz_results',
        'learning_progress',
        'lesson_completions',
        'vocabulary_progress',
        'learning_history',
        'dictionary_searches',
        'tutor_messages',
      ]) {
        await txn.delete(table, where: 'uid = ?', whereArgs: [uid]);
      }
      await txn.rawDelete(
        "DELETE FROM app_metadata "
        "WHERE substr(key, length(key) - length(?)) = ':' || ?",
        [uid, uid],
      );
      await txn.delete('learners', where: 'uid = ?', whereArgs: [uid]);
    });
  }

  /// Most Tutor messages loaded back into one conversation.
  static const tutorChatLoadLimit = 200;

  static String tutorDraftKey(String uid, String conversation) =>
      'tutor_draft_v1:$conversation:$uid';

  /// The conversation's messages, oldest first (the newest
  /// [tutorChatLoadLimit]). Archived ("New conversation") ones are kept in
  /// the database but not loaded.
  Future<List<Map<String, Object?>>> tutorMessages(
    String uid,
    String conversation,
  ) async {
    final rows = await (await database).query(
      'tutor_messages',
      where: 'uid = ? AND conversation = ? AND archived = 0',
      whereArgs: [uid, conversation],
      orderBy: 'id DESC',
      limit: tutorChatLoadLimit,
    );
    return rows.reversed.toList();
  }

  Future<int> addTutorMessage({
    required String uid,
    required String conversation,
    required String role,
    required String content,
    required String status,
  }) async {
    final now = clock().toUtc().toIso8601String();
    return (await database).insert('tutor_messages', {
      'uid': uid,
      'conversation': conversation,
      'role': role,
      'content': content,
      'status': status,
      'created_at': now,
      'updated_at': now,
    });
  }

  /// Changes a message's status; only the owner's own rows.
  Future<void> updateTutorMessageStatus(
    String uid,
    int id,
    String status,
  ) async {
    await (await database).update(
      'tutor_messages',
      {'status': status, 'updated_at': clock().toUtc().toIso8601String()},
      where: 'id = ? AND uid = ?',
      whereArgs: [id, uid],
    );
  }

  /// "New conversation": hides the messages from the Tutor screen without
  /// deleting them.
  Future<void> archiveTutorConversation(String uid, String conversation) async {
    await (await database).update(
      'tutor_messages',
      {'archived': 1, 'updated_at': clock().toUtc().toIso8601String()},
      where: 'uid = ? AND conversation = ? AND archived = 0',
      whereArgs: [uid, conversation],
    );
  }

  Future<String> tutorDraft(String uid, String conversation) async {
    final rows = await (await database).query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [tutorDraftKey(uid, conversation)],
      limit: 1,
    );
    return rows.isEmpty ? '' : (rows.single['value'] as String? ?? '');
  }

  /// Keeps what the learner typed but has not sent; an empty draft is
  /// removed.
  Future<void> saveTutorDraft(
    String uid,
    String conversation,
    String text,
  ) async {
    final db = await database;
    final key = tutorDraftKey(uid, conversation);
    if (text.trim().isEmpty) {
      await db.delete('app_metadata', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert('app_metadata', {
        'key': key,
        'value': text,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<Map<String, Object?>?> learner(String uid) async {
    final rows = await (await database).query(
      'learners',
      where: 'uid = ?',
      whereArgs: [uid],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// A profile left by a sign-up that was never used: no avatar, no XP and
  /// no finished lesson. Its username is not held against new accounts.
  static const _abandonedProfile =
      'avatar_completed = 0 AND xp = 0 AND NOT EXISTS ('
      'SELECT 1 FROM lesson_completions c WHERE c.uid = learners.uid)';

  Future<bool> usernameAvailable(String username) async {
    final rows = await (await database).query(
      'learners',
      columns: ['uid'],
      where: 'username = ? COLLATE NOCASE AND NOT ($_abandonedProfile)',
      whereArgs: [username.trim()],
      limit: 1,
    );
    return rows.isEmpty;
  }

  /// Renames a never-used profile that holds [username], so a new account
  /// on this phone can take it. The old profile keeps its data and gets a
  /// placeholder name; nothing is deleted.
  Future<void> releaseAbandonedUsername(String username) async {
    final db = await database;
    final rows = await db.query(
      'learners',
      columns: ['uid'],
      where: 'username = ? COLLATE NOCASE AND $_abandonedProfile',
      whereArgs: [username.trim()],
    );
    for (final row in rows) {
      final uid = row['uid']! as String;
      await db.update(
        'learners',
        {
          'username': 'learner_$uid',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'uid = ?',
        whereArgs: [uid],
      );
    }
  }

  /// The email of the account that uses [username] on this phone, so
  /// learners can log in with either. Null when no such profile is saved.
  Future<String?> emailForUsername(String username) async {
    final rows = await (await database).query(
      'learners',
      columns: ['email'],
      where: "username = ? COLLATE NOCASE AND email != ''",
      whereArgs: [username.trim()],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['email'] as String?;
  }

  Future<void> createLearner({
    required String uid,
    required String email,
    required String username,
    required String fullName,
    required String learningPreference,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await (await database).transaction((txn) async {
      final existing = await txn.query(
        'learners',
        columns: ['uid'],
        where: 'uid = ?',
        whereArgs: [uid],
        limit: 1,
      );
      if (existing.isEmpty) {
        await txn.insert('learners', {
          'uid': uid,
          'email': email,
          'username': username.trim(),
          'full_name': fullName.trim(),
          'learning_preference': learningPreference,
          'created_at': now,
          'last_login': now,
          'updated_at': now,
        });
      } else {
        await txn.update(
          'learners',
          {'email': email, 'last_login': now, 'updated_at': now},
          where: 'uid = ?',
          whereArgs: [uid],
        );
      }
      await _initializeLearnerProgress(txn, uid, now);
    });
  }

  Future<void> ensureLearner({
    required String uid,
    required String email,
    required String fullName,
  }) async {
    final baseName = email.split('@').first.trim();
    final now = DateTime.now().toUtc().toIso8601String();
    await (await database).transaction((txn) async {
      final existing = await txn.query(
        'learners',
        columns: ['uid'],
        where: 'uid = ?',
        whereArgs: [uid],
        limit: 1,
      );
      if (existing.isEmpty) {
        var username = baseName.isEmpty ? uid : baseName;
        final duplicate = await txn.query(
          'learners',
          columns: ['uid'],
          where: 'username = ? COLLATE NOCASE',
          whereArgs: [username],
          limit: 1,
        );
        if (duplicate.isNotEmpty) username = 'learner_$uid';

        await txn.insert('learners', {
          'uid': uid,
          'email': email,
          'username': username,
          'full_name': fullName.trim().isEmpty ? username : fullName.trim(),
          'created_at': now,
          'last_login': now,
          'updated_at': now,
        });
      }
      await _initializeLearnerProgress(txn, uid, now);
    });
  }

  Future<void> _initializeLearnerProgress(
    DatabaseExecutor txn,
    String uid,
    String now,
  ) async {
    await txn.rawInsert(
      '''
      INSERT OR IGNORE INTO learning_progress (
        uid, module_id, last_lesson_index, updated_at
      )
      SELECT ?, id, NULL, ?
      FROM learning_modules
      WHERE is_published = 1
      ''',
      [uid, now],
    );
  }

  Future<void> recordLearnerLogin({
    required String uid,
    required String email,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final values = <String, Object?>{'last_login': now, 'updated_at': now};
    if (email.isNotEmpty) values['email'] = email;
    final updated = await (await database).update(
      'learners',
      values,
      where: 'uid = ?',
      whereArgs: [uid],
    );
    if (updated == 0) {
      throw StateError('Cannot record a login for a missing learner profile.');
    }
  }

  Future<void> importLegacyData(Map<String, dynamic> legacy) async {
    final db = await database;
    await db.transaction((txn) async {
      final now = DateTime.now().toUtc().toIso8601String();
      final profiles = legacy['profiles'];
      if (profiles is Map) {
        for (final entry in profiles.entries) {
          if (entry.key is! String || entry.value is! Map) continue;
          final uid = entry.key as String;
          final profile = Map<String, dynamic>.from(entry.value as Map);
          final username = (profile['username'] as String? ?? '').trim();
          await txn.insert('learners', {
            'uid': uid,
            'email': profile['email'] as String? ?? '',
            'username': username.isEmpty ? 'legacy_${uid}_learner' : username,
            'full_name': profile['full_name'] as String? ?? username,
            'nickname': profile['nickname'],
            'avatar_id': profile['avatar_id'],
            'outfit_color': profile['outfit_color'],
            'avatar_completed': profile['avatar_completed'] == true ? 1 : 0,
            'learning_preference': profile['learning_preference'] ?? 'both',
            'xp': profile['xp'] is int ? profile['xp'] : 0,
            'created_at': now,
            'last_login': now,
            'updated_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }

      Future<void> ensureOwner(String uid) async {
        final rows = await txn.query(
          'learners',
          columns: ['uid'],
          where: 'uid = ?',
          whereArgs: [uid],
          limit: 1,
        );
        if (rows.isNotEmpty) return;
        await txn.insert('learners', {
          'uid': uid,
          'email': '',
          'username': 'legacy_${uid}_learner',
          'full_name': 'Learner',
          'created_at': now,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }

      final progressItems = legacy['progress'];
      if (progressItems is List) {
        for (final value in progressItems.whereType<Map>()) {
          final item = Map<String, dynamic>.from(value);
          final uid = item['uid'] as String?;
          final moduleId = item['module_id'] as int?;
          if (uid == null || moduleId == null) continue;
          final module = await txn.query(
            'learning_modules',
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [moduleId],
            limit: 1,
          );
          if (module.isEmpty) continue;
          await ensureOwner(uid);
          await txn.insert('learning_progress', {
            'uid': uid,
            'module_id': moduleId,
            'last_lesson_index': item['last_lesson_index'],
            'updated_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          final completed = item['completed_lesson_indices'];
          if (completed is List) {
            for (final index in completed.whereType<int>().toSet()) {
              await txn.insert('lesson_completions', {
                'uid': uid,
                'module_id': moduleId,
                'lesson_index': index,
                'completed_at': now,
              }, conflictAlgorithm: ConflictAlgorithm.ignore);
            }
          }
        }
      }

      final completionItems = legacy['completions'];
      if (completionItems is List) {
        for (final value in completionItems.whereType<Map>()) {
          final item = Map<String, dynamic>.from(value);
          final uid = item['user_id'] as String? ?? 'legacy';
          final moduleId = item['module_id'] as int?;
          final lessonIndex = item['lesson_index'] as int?;
          if (moduleId == null || lessonIndex == null) continue;
          final module = await txn.query(
            'learning_modules',
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [moduleId],
            limit: 1,
          );
          if (module.isEmpty) continue;
          await ensureOwner(uid);
          await txn.insert('lesson_completions', {
            'uid': uid,
            'module_id': moduleId,
            'lesson_index': lessonIndex,
            'completed_at': item['completed_at'] as String? ?? now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          final eventId = item['event_id'] as String?;
          if (eventId != null) {
            await txn.insert('learning_history', {
              'id': 'legacy:$eventId',
              'uid': uid,
              'event_type': 'lesson_completed',
              'entity_id': '$moduleId:$lessonIndex',
              'created_at': item['completed_at'] as String? ?? now,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }
      }

      final searches = legacy['recent_searches'];
      if (searches is List) {
        for (final value in searches.whereType<Map>()) {
          final query = value['query'];
          if (query is! String || query.trim().isEmpty) continue;
          await ensureOwner('offline-guest');
          await txn.insert('dictionary_searches', {
            'uid': 'offline-guest',
            'query': query.trim(),
            'created_at': now,
          });
        }
      }
    });
  }

  Future<void> updateLearner(String uid, Map<String, Object?> values) async {
    await (await database).update(
      'learners',
      {...values, 'updated_at': DateTime.now().toUtc().toIso8601String()},
      where: 'uid = ?',
      whereArgs: [uid],
    );
  }

  Future<List<Map<String, Object?>>> modules({
    required String? uid,
    String search = '',
    bool includeUnpublished = false,
  }) async {
    final db = await database;
    final conditions = <String>[];
    final args = <Object?>[];
    if (!includeUnpublished) conditions.add('m.is_published = 1');
    if (search.trim().isNotEmpty) {
      conditions.add('(m.title LIKE ? OR m.description LIKE ?)');
      args
        ..add('%${search.trim()}%')
        ..add('%${search.trim()}%');
    }
    final rows = await db.query(
      'learning_modules m',
      where: conditions.isEmpty ? null : conditions.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'm.id',
    );
    final result = <Map<String, Object?>>[];
    for (final row in rows) {
      result.add(await _moduleWithLessons(db, row, uid));
    }
    return result;
  }

  Future<Map<String, Object?>?> module(
    int moduleId, {
    required String? uid,
    bool includeUnpublished = false,
  }) async {
    final db = await database;
    final rows = await db.query(
      'learning_modules',
      where: includeUnpublished ? 'id = ?' : 'id = ? AND is_published = 1',
      whereArgs: [moduleId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _moduleWithLessons(db, rows.first, uid);
  }

  Future<Map<String, Object?>> _moduleWithLessons(
    DatabaseExecutor db,
    Map<String, Object?> row,
    String? uid,
  ) async {
    final moduleId = row['id']! as int;
    final lessonRows = await db.query(
      'lessons',
      where: 'module_id = ?',
      whereArgs: [moduleId],
      orderBy: 'lesson_index',
    );
    final completions = uid == null
        ? const <Map<String, Object?>>[]
        : await db.query(
            'lesson_completions',
            columns: ['lesson_index'],
            where: 'uid = ? AND module_id = ?',
            whereArgs: [uid, moduleId],
          );
    final completed = completions.map((item) => item['lesson_index']).toSet();
    final progress = uid == null
        ? const <Map<String, Object?>>[]
        : await db.query(
            'learning_progress',
            columns: ['last_lesson_index', 'updated_at'],
            where: 'uid = ? AND module_id = ?',
            whereArgs: [uid, moduleId],
            limit: 1,
          );
    final lessons = <Map<String, Object?>>[];
    for (final lesson in lessonRows) {
      final lessonId = lesson['id']! as int;
      final questions = await db.query(
        'quiz_questions',
        where: 'lesson_id = ?',
        whereArgs: [lessonId],
        orderBy: 'position',
      );
      final quiz = <Map<String, Object?>>[];
      for (final question in questions) {
        final answers = await db.query(
          'quiz_answers',
          columns: ['answer_text'],
          where: 'question_id = ?',
          whereArgs: [question['id']],
          orderBy: 'position',
        );
        quiz.add({
          'question': question['question'],
          'choices': answers.map((item) => item['answer_text']).toList(),
          'correct_answer_index': question['correct_answer_index'],
          'explanation': question['explanation'],
        });
      }
      lessons.add({
        'index': lesson['lesson_index'],
        'title': lesson['title'],
        'content': lesson['content'],
        'completed': completed.contains(lesson['lesson_index']),
        'phrase': lesson['phrase'],
        'pronunciation': lesson['pronunciation'],
        'audio_url': lesson['audio_url'],
        'image_url': lesson['image_url'],
        'cultural_note': lesson['cultural_note'],
        'keywords': _decodeList(lesson['keywords_json'] as String?),
        'quiz': quiz,
      });
    }
    return {
      ...row,
      'lesson_count': lessons.length,
      'completed_lessons': completed.length,
      'last_lesson_index': progress.isEmpty
          ? null
          : progress.single['last_lesson_index'],
      // Rows created for a new learner have no lesson yet: no activity.
      'last_activity_at':
          progress.isEmpty || progress.single['last_lesson_index'] == null
          ? null
          : progress.single['updated_at'],
      'lessons': lessons,
    };
  }

  Future<int> saveModule(
    Map<String, dynamic> module, {
    int? moduleId,
    bool importIfMissing = false,
  }) async {
    final db = await database;
    return db.transaction(
      (txn) => _writeModule(
        txn,
        module,
        moduleId: moduleId,
        importIfMissing: importIfMissing,
      ),
    );
  }

  Future<int> seedBundledModule({
    required String key,
    required Map<String, dynamic> module,
  }) async {
    if (key.trim().isEmpty) {
      throw const FormatException('A bundled module key is required.');
    }
    final db = await database;
    return db.transaction((txn) async {
      final metadataKey = 'bundled_module:${key.trim()}';
      final markers = await txn.query(
        'app_metadata',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: [metadataKey],
        limit: 1,
      );
      if (markers.isNotEmpty) {
        final moduleId = int.tryParse(markers.single['value']! as String);
        if (moduleId == null) {
          throw const FormatException(
            'The bundled module installation marker is invalid.',
          );
        }
        return moduleId;
      }

      final moduleId = await _writeModule(txn, module);
      await txn.insert('app_metadata', {
        'key': metadataKey,
        'value': moduleId.toString(),
      });
      return moduleId;
    });
  }

  /// Hides a bundled module that is no longer offered, if this device
  /// installed it. Nothing is deleted: its lessons, completions and quiz
  /// results stay in the database. Returns `true` when a module was hidden.
  Future<bool> retireBundledModule(String key) async {
    final db = await database;
    final markers = await db.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['bundled_module:${key.trim()}'],
      limit: 1,
    );
    if (markers.isEmpty) return false;
    final moduleId = int.tryParse(markers.single['value']! as String);
    if (moduleId == null) return false;
    final updated = await db.update(
      'learning_modules',
      {
        'is_published': 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ? AND is_published = 1',
      whereArgs: [moduleId],
    );
    return updated > 0;
  }

  /// Installs the language modules generated from the bundled workbook, and
  /// regenerates them only when the workbook (or the generator) changes.
  ///
  /// Each module keeps its database ID across updates (it is rewritten in
  /// place), so lesson completions, quiz results and resume positions, which
  /// are stored by module ID and lesson index, are preserved. Returns `true`
  /// when modules were written.
  Future<bool> seedWorkbookModulesIfChanged(
    LocalVocabularyRepository repository,
  ) async {
    final fingerprint =
        'g$workbookModulesGeneratorVersion:${await repository.fingerprint()}';
    final db = await database;
    final stored = await db.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [workbookModulesFingerprintKey],
      limit: 1,
    );
    if (stored.isNotEmpty && stored.single['value'] == fingerprint) {
      return false;
    }
    final catalog = await repository.load(includeDictionary: false);
    final seeds = buildWorkbookModules([
      ...catalog.vocabulary,
      ...catalog.starterList,
    ], stillNeeded: catalog.stillNeeded);
    await seedWorkbookModules(seeds, fingerprint: fingerprint);
    return true;
  }

  /// After a module's lessons are regenerated, moves each learner's progress
  /// (completions, quiz results, resume position) from an old lesson to the
  /// new lesson with the same title, or to part 1 when that topic was split
  /// into parts ("Topic" → "Topic (part 1 of 3)"). Lessons that keep their
  /// position are untouched. Nothing is deleted.
  Future<void> _moveLessonProgress(
    DatabaseExecutor txn,
    int moduleId,
    Map<int, String> oldTitles,
    List<Map<String, dynamic>> newLessons,
  ) async {
    if (oldTitles.isEmpty) return;
    final newIndexByTitle = {
      for (final lesson in newLessons)
        lesson['title'] as String: lesson['index'] as int,
    };
    final moves = <int, int>{};
    oldTitles.forEach((oldIndex, title) {
      var target = newIndexByTitle[title];
      if (target == null) {
        for (final entry in newIndexByTitle.entries) {
          if (entry.key.startsWith('$title (part 1 of ')) {
            target = entry.value;
            break;
          }
        }
      }
      if (target != null && target != oldIndex) moves[oldIndex] = target;
    });
    if (moves.isEmpty) return;

    // Two steps through a parking range, so lessons that swap positions
    // never collide on lesson_completions' primary key.
    const parked = 1000000;
    for (final move in moves.entries) {
      for (final table in const ['lesson_completions', 'quiz_results']) {
        await txn.rawUpdate(
          'UPDATE $table SET lesson_index = ? '
          'WHERE module_id = ? AND lesson_index = ?',
          [parked + move.value, moduleId, move.key],
        );
      }
      await txn.rawUpdate(
        'UPDATE learning_progress SET last_lesson_index = ? '
        'WHERE module_id = ? AND last_lesson_index = ?',
        [parked + move.value, moduleId, move.key],
      );
    }
    for (final table in const ['lesson_completions', 'quiz_results']) {
      await txn.rawUpdate(
        'UPDATE OR IGNORE $table SET lesson_index = lesson_index - ? '
        'WHERE module_id = ? AND lesson_index >= ?',
        [parked, moduleId, parked],
      );
    }
    await txn.rawUpdate(
      'UPDATE learning_progress SET last_lesson_index = last_lesson_index - ? '
      'WHERE module_id = ? AND last_lesson_index >= ?',
      [parked, moduleId, parked],
    );
  }

  /// Writes [seeds]: new modules are inserted, previously installed ones are
  /// updated in place (same module ID). Kept separate for tests.
  Future<void> seedWorkbookModules(
    List<WorkbookModuleSeed> seeds, {
    String? fingerprint,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final seed in seeds) {
        final metadataKey = 'bundled_module:${seed.key}';
        final markers = await txn.query(
          'app_metadata',
          columns: ['value'],
          where: 'key = ?',
          whereArgs: [metadataKey],
          limit: 1,
        );
        final existingId = markers.isEmpty
            ? null
            : int.tryParse(markers.single['value']! as String);
        // Lesson titles before the rewrite, so progress can follow a lesson
        // whose position changes (for example a topic split into parts).
        final oldTitles = existingId == null
            ? const <int, String>{}
            : {
                for (final row in await txn.query(
                  'lessons',
                  columns: ['lesson_index', 'title'],
                  where: 'module_id = ?',
                  whereArgs: [existingId],
                ))
                  row['lesson_index']! as int: row['title']! as String,
              };
        final moduleId = await _writeModule(
          txn,
          seed.module,
          moduleId: existingId,
          // Re-creates the module (same ID) if it was deleted by an admin.
          importIfMissing: existingId != null,
        );
        await _moveLessonProgress(
          txn,
          moduleId,
          oldTitles,
          (seed.module['lessons'] as List).cast<Map<String, dynamic>>(),
        );
        if (existingId == null) {
          await txn.insert('app_metadata', {
            'key': metadataKey,
            'value': moduleId.toString(),
          });
        }
      }
      if (fingerprint != null) {
        await txn.insert('app_metadata', {
          'key': workbookModulesFingerprintKey,
          'value': fingerprint,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static const serverModuleKeyPrefix = 'server_module:';
  static const serverVocabularyKeyPrefix = 'server:';
  static const serverSyncTimeKey = 'server_content_last_sync_v1';

  /// Stores content downloaded from the LearnLite server (`GET
  /// /content/sync`) in one transaction: if any part is invalid, nothing
  /// changes.
  ///
  /// Each server module keeps one local module ID (recorded as
  /// `server_module:<server id>` in `app_metadata`), so lesson completions,
  /// quiz results and resume positions survive updates. A module the server
  /// no longer lists is unpublished on the device, not deleted, so learner
  /// progress is kept and it returns if it is published again. Dictionary
  /// entries are stored with `source_key` `server:<server id>`; entries the
  /// server no longer lists are hidden.
  ///
  /// [media] holds the lesson and dictionary files, keyed by server
  /// resource ID. Files with bytes are stored in `local_resources` as
  /// `server-<id>`; files without bytes are already on the device. Server
  /// URLs (`/resources/<id>`) are rewritten to `local://resource/server-<id>`
  /// so lessons play offline. A URL whose file is not in [media] is dropped,
  /// and stored server files no longer used are deleted.
  Future<ServerSyncCounts> applyServerContent({
    required List<Map<String, dynamic>> modules,
    required List<Map<String, dynamic>> dictionary,
    Map<String, ServerMedia> media = const {},
    DateTime? syncedAt,
  }) async {
    String? localUrl(Object? url) {
      if (url is! String || !url.startsWith('/resources/')) return null;
      final id = url.substring('/resources/'.length);
      return media.containsKey(id)
          ? 'local://resource/$serverMediaPrefix$id'
          : null;
    }

    Map<String, dynamic> withLocalMedia(Map<String, dynamic> module) {
      final lessons = module['lessons'];
      if (lessons is! List) return module;
      return {
        ...module,
        'lessons': [
          for (final lesson in lessons)
            if (lesson is Map)
              {
                ...Map<String, dynamic>.from(lesson),
                'audio_url': localUrl(lesson['audio_url']),
                'image_url': localUrl(lesson['image_url']),
              }
            else
              lesson,
        ],
      };
    }

    final db = await database;
    return db.transaction((txn) async {
      var downloaded = 0;
      for (final item in media.entries) {
        final bytes = item.value.bytes;
        if (bytes == null) continue;
        downloaded++;
        await txn.insert('local_resources', {
          'id': '$serverMediaPrefix${item.key}',
          'name': 'Classroom server file',
          'media_type': item.value.mediaType,
          'size_bytes': bytes.length,
          'bytes': bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      final keepMedia = [for (final id in media.keys) '$serverMediaPrefix$id'];
      final removedMedia = await txn.rawDelete(
        "DELETE FROM local_resources WHERE id LIKE '$serverMediaPrefix%'"
        '${keepMedia.isEmpty ? '' : ' AND id NOT IN (${List.filled(keepMedia.length, '?').join(', ')})'}',
        keepMedia,
      );

      final markers = await txn.query(
        'app_metadata',
        where: 'key LIKE ?',
        whereArgs: ['$serverModuleKeyPrefix%'],
      );
      final localIdByServerId = <int, int>{};
      for (final row in markers) {
        final serverId = int.tryParse(
          (row['key']! as String).substring(serverModuleKeyPrefix.length),
        );
        final localId = int.tryParse(row['value']! as String);
        if (serverId != null && localId != null) {
          localIdByServerId[serverId] = localId;
        }
      }

      final seenModules = <int>{};
      for (final module in modules) {
        final serverId = module['id'];
        if (serverId is! int) {
          throw const FormatException('A server module has no ID.');
        }
        seenModules.add(serverId);
        final existingId = localIdByServerId[serverId];
        final localId = await _writeModule(
          txn,
          {...withLocalMedia(module), 'is_published': true},
          moduleId: existingId,
          // Re-creates the module (same ID) if it was deleted on the device.
          importIfMissing: existingId != null,
        );
        await txn.update(
          'learning_modules',
          {'is_published': 1},
          where: 'id = ?',
          whereArgs: [localId],
        );
        if (existingId == null) {
          await txn.insert('app_metadata', {
            'key': '$serverModuleKeyPrefix$serverId',
            'value': '$localId',
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      var unpublished = 0;
      for (final entry in localIdByServerId.entries) {
        if (seenModules.contains(entry.key)) continue;
        unpublished += await txn.update(
          'learning_modules',
          {
            'is_published': 0,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'id = ? AND is_published = 1',
          whereArgs: [entry.value],
        );
      }

      final seenKeys = <String>[];
      for (final entry in dictionary) {
        final serverId = entry['id'];
        final word = entry['subanen_word'];
        final english = entry['english_translation'];
        if (serverId is! int || word is! String || english is! String) {
          throw const FormatException(
            'A server dictionary entry is incomplete.',
          );
        }
        final key = '$serverVocabularyKeyPrefix$serverId';
        seenKeys.add(key);
        final verified = entry['is_verified'] == true;
        String text(String field) => (entry[field] as String?)?.trim() ?? '';
        final notes = [
          text('definition'),
          if (text('example_sentence').isNotEmpty)
            'Example: ${text('example_sentence')}',
        ].where((part) => part.isNotEmpty).join('\n');
        final row = <String, Object?>{
          'source_file': 'LearnLite server',
          'english': english.trim(),
          'bisaya': text('bisaya_translation'),
          'subanen': word.trim(),
          'module': text('module'),
          'topic': text('topic'),
          'source': text('source'),
          'review_status': verified ? 'Verified' : 'Pending review',
          'notes': notes,
          'pronunciation': text('pronunciation').isEmpty
              ? null
              : text('pronunciation'),
          'audio_url': localUrl(entry['audio_url']),
          'is_verified': verified ? 1 : 0,
          'is_active': 1,
        };
        final updated = await txn.update(
          'vocabulary',
          row,
          where: 'source_key = ?',
          whereArgs: [key],
        );
        if (updated == 0) {
          await txn.insert('vocabulary', {...row, 'source_key': key});
        }
      }
      final hidden = await txn.rawUpdate(
        'UPDATE vocabulary SET is_active = 0 '
        "WHERE source_key LIKE '$serverVocabularyKeyPrefix%' AND is_active = 1"
        '${seenKeys.isEmpty ? '' : ' AND source_key NOT IN (${List.filled(seenKeys.length, '?').join(', ')})'}',
        seenKeys,
      );

      await txn.insert('app_metadata', {
        'key': serverSyncTimeKey,
        'value': (syncedAt ?? DateTime.now()).toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return ServerSyncCounts(
        modules: modules.length,
        entries: dictionary.length,
        unpublishedModules: unpublished,
        hiddenEntries: hidden,
        mediaDownloaded: downloaded,
        mediaRemoved: removedMedia,
      );
    });
  }

  static const serverMediaPrefix = 'server-';

  /// Sizes of server media already stored, keyed by server resource ID.
  Future<Map<String, int>> serverMediaSizes() async {
    final rows = await (await database).query(
      'local_resources',
      columns: ['id', 'size_bytes'],
      where: 'id LIKE ?',
      whereArgs: ['$serverMediaPrefix%'],
    );
    return {
      for (final row in rows)
        (row['id']! as String).substring(serverMediaPrefix.length):
            row['size_bytes']! as int,
    };
  }

  /// The progress summary a signed-in learner's phone sends to the classroom
  /// server (decision D8): totals per published module, quiz averages and the
  /// most-missed vocabulary words. No quiz answers, searches or Tutor text.
  /// The shape matches `ProgressReport` in the backend. [streakDays] comes
  /// from the caller, which already computes it for the dashboard.
  Future<Map<String, Object?>> progressReport(
    String uid, {
    required int streakDays,
  }) async {
    final db = await database;
    final learner = (await db.query(
      'learners',
      where: 'uid = ?',
      whereArgs: [uid],
    )).firstOrNull;

    int count(List<Map<String, Object?>> rows) =>
        (rows.first['n'] as int?) ?? 0;
    final lessonsCompleted = count(
      await db.rawQuery(
        'SELECT COUNT(*) AS n FROM lesson_completions WHERE uid = ?',
        [uid],
      ),
    );
    final quizAttempts = count(
      await db.rawQuery(
        'SELECT COUNT(*) AS n FROM quiz_results WHERE uid = ?',
        [uid],
      ),
    );
    // Average of each lesson's best score: what the learner can do now.
    final average =
        (await db.rawQuery(
              'SELECT AVG(best) AS avg FROM (SELECT MAX(score) AS best FROM quiz_results '
              'WHERE uid = ? GROUP BY module_id, lesson_index)',
              [uid],
            )).first['avg']
            as num?;

    final serverIdByLocal = <int, int>{};
    for (final row in await db.query(
      'app_metadata',
      where: 'key LIKE ?',
      whereArgs: ['$serverModuleKeyPrefix%'],
    )) {
      final serverId = int.tryParse(
        (row['key']! as String).substring(serverModuleKeyPrefix.length),
      );
      final localId = int.tryParse(row['value']! as String);
      if (serverId != null && localId != null) {
        serverIdByLocal[localId] = serverId;
      }
    }
    final modules = await db.rawQuery(
      'SELECT m.id, m.title, '
      '(SELECT COUNT(*) FROM lessons l WHERE l.module_id = m.id) AS total, '
      '(SELECT COUNT(*) FROM lesson_completions c WHERE c.module_id = m.id AND c.uid = ?) AS done, '
      '(SELECT MAX(score) FROM quiz_results q WHERE q.module_id = m.id AND q.uid = ?) AS best '
      'FROM learning_modules m WHERE m.is_published = 1 ORDER BY m.id',
      [uid, uid],
    );

    final vocabularyQuizzes = await db.query(
      'learning_history',
      columns: ['event_data_json'],
      where: 'uid = ? AND event_type = ?',
      whereArgs: [uid, 'vocabulary_quiz_completed'],
    );
    final misses = <(String, String), int>{};
    for (final row in vocabularyQuizzes) {
      Object? data;
      try {
        data = jsonDecode(row['event_data_json']! as String);
      } on FormatException {
        continue;
      }
      final responses = data is Map ? data['responses'] : null;
      if (responses is! List) continue;
      for (final r in responses) {
        if (r is! Map) continue;
        final word = r['english'],
            selected = r['selected_answer'],
            correct = r['correct_answer'];
        if (word is! String || word.trim().isEmpty || correct is! String) {
          continue;
        }
        if (selected == correct) continue;
        final key = (_clip(word, 120), _clip(correct, 120));
        misses[key] = (misses[key] ?? 0) + 1;
      }
    }
    final topMissed = misses.entries.toList()
      ..sort(
        (a, b) => b.value != a.value
            ? b.value - a.value
            : a.key.$1.compareTo(b.key.$1),
      );

    final lastActive =
        (await db.rawQuery(
              'SELECT MAX(created_at) AS at FROM learning_history WHERE uid = ?',
              [uid],
            )).first['at']
            as String? ??
        learner?['last_login'] as String?;

    return {
      'display_name': _clip((learner?['full_name'] as String?) ?? '', 120),
      'username': _clip((learner?['username'] as String?) ?? '', 60),
      'xp': (learner?['xp'] as int?) ?? 0,
      'streak_days': streakDays,
      'lessons_completed': lessonsCompleted,
      'quiz_attempts': quizAttempts,
      'quiz_average_percent': average?.round(),
      'vocabulary_quizzes': vocabularyQuizzes.length,
      'last_active_at': lastActive,
      'modules': [
        for (final m
            in modules
                .where((m) => (m['title']! as String).trim().isNotEmpty)
                .take(200))
          {
            'title': _clip(m['title']! as String, 160),
            'server_module_id': serverIdByLocal[m['id']! as int],
            'lessons_total': ((m['total'] as int?) ?? 0).clamp(0, 500),
            'lessons_completed': ((m['done'] as int?) ?? 0).clamp(0, 500),
            'best_quiz_percent': m['best'] as int?,
          },
      ],
      'missed_words': [
        for (final e in topMissed.take(10))
          {'word': e.key.$1, 'answer': e.key.$2, 'misses': e.value},
      ],
    };
  }

  static String _clip(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);

  /// When content was last downloaded from the server, or null if never.
  Future<DateTime?> lastServerSync() async {
    final rows = await (await database).query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [serverSyncTimeKey],
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : DateTime.tryParse(rows.single['value']! as String)?.toLocal();
  }

  Future<int> _writeModule(
    DatabaseExecutor txn,
    Map<String, dynamic> module, {
    int? moduleId,
    bool importIfMissing = false,
  }) async {
    final title = module['title'];
    final description = module['description'] ?? '';
    final rawLessons = module['lessons'];
    if (title is! String || description is! String || rawLessons is! List) {
      throw const FormatException(
        'Module title, description, and lessons are required.',
      );
    }
    if (rawLessons.isEmpty) {
      throw const FormatException('A module must contain at least one lesson.');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    final existing = moduleId == null
        ? const <Map<String, Object?>>[]
        : await txn.query(
            'learning_modules',
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [moduleId],
            limit: 1,
          );
    final shouldInsert =
        moduleId == null || (importIfMissing && existing.isEmpty);
    final id = shouldInsert
        ? await txn.insert('learning_modules', {
            ...?(moduleId == null ? null : {'id': moduleId}),
            'title': title.trim(),
            'description': description.trim(),
            'is_published': module['is_published'] == true || importIfMissing
                ? 1
                : 0,
            'created_at': now,
            'updated_at': now,
          })
        : moduleId;
    if (moduleId != null && !shouldInsert) {
      final updated = await txn.update(
        'learning_modules',
        {
          'title': title.trim(),
          'description': description.trim(),
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [moduleId],
      );
      if (updated == 0) throw const FormatException('Module not found.');
      await txn.delete('lessons', where: 'module_id = ?', whereArgs: [id]);
    }
    for (var index = 0; index < rawLessons.length; index++) {
      final lesson = Map<String, dynamic>.from(rawLessons[index] as Map);
      final quizQuestions = lesson['quiz'] as List? ?? const [];
      final lessonId = await txn.insert('lessons', {
        'module_id': id,
        'lesson_index': lesson['index'] is int ? lesson['index'] : index,
        'title': (lesson['title'] as String? ?? '').trim(),
        'content': (lesson['content'] as String? ?? '').trim(),
        'phrase': lesson['phrase'],
        'pronunciation': lesson['pronunciation'],
        'audio_url': lesson['audio_url'],
        'image_url': lesson['image_url'],
        'cultural_note': lesson['cultural_note'],
        'keywords_json': jsonEncode(lesson['keywords'] ?? const []),
      });
      for (var position = 0; position < quizQuestions.length; position++) {
        final question = Map<String, dynamic>.from(
          quizQuestions[position] as Map,
        );
        final choices = question['choices'] as List? ?? const [];
        final correct = question['correct_answer_index'];
        if (question['question'] is! String ||
            choices.length < 2 ||
            correct is! int ||
            correct < 0 ||
            correct >= choices.length) {
          throw const FormatException(
            'Quiz questions must have two or more choices and a valid answer.',
          );
        }
        final questionId = await txn.insert('quiz_questions', {
          'lesson_id': lessonId,
          'position': position,
          'question': question['question'],
          'correct_answer_index': correct,
          'explanation': question['explanation'],
        });
        for (var answerIndex = 0; answerIndex < choices.length; answerIndex++) {
          await txn.insert('quiz_answers', {
            'question_id': questionId,
            'position': answerIndex,
            'answer_text': choices[answerIndex] as String,
          });
        }
      }
    }
    return id;
  }

  Future<void> setModulePublished(int moduleId, bool published) async {
    final updated = await (await database).update(
      'learning_modules',
      {
        'is_published': published ? 1 : 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [moduleId],
    );
    if (updated == 0) throw const FormatException('Module not found.');
  }

  Future<void> deleteModule(int moduleId) async {
    await (await database).delete(
      'learning_modules',
      where: 'id = ?',
      whereArgs: [moduleId],
    );
  }

  Future<bool> startLesson(String uid, int moduleId, int lessonIndex) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final db = await database;
    final lesson = await db.query(
      'lessons',
      columns: ['id'],
      where: 'module_id = ? AND lesson_index = ?',
      whereArgs: [moduleId, lessonIndex],
      limit: 1,
    );
    if (lesson.isEmpty) throw const FormatException('Lesson not found.');
    await db.insert('learning_progress', {
      'uid': uid,
      'module_id': moduleId,
      'last_lesson_index': lessonIndex,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return true;
  }

  Future<bool> completeLesson(String uid, int moduleId, int lessonIndex) async {
    final db = await database;
    return db.transaction((txn) async {
      final completion = await _recordLessonCompletion(
        txn,
        uid,
        moduleId,
        lessonIndex,
      );
      return completion.completed;
    });
  }

  Future<({bool completed, int xpAwarded})> _recordLessonCompletion(
    Transaction txn,
    String uid,
    int moduleId,
    int lessonIndex,
  ) async {
    final lessons = await txn.query(
      'lessons',
      columns: ['id'],
      where: 'module_id = ? AND lesson_index = ?',
      whereArgs: [moduleId, lessonIndex],
      limit: 1,
    );
    if (lessons.isEmpty) throw const FormatException('Lesson not found.');
    final nowTime = clock();
    final now = nowTime.toUtc().toIso8601String();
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
    if (inserted == 0) return (completed: false, xpAwarded: 0);

    // Each award has an ID derived from what earned it (stable module
    // reference, not this phone's module ID), so the same lesson or bonus
    // earned on two phones counts once after their backups merge.
    final moduleRef = await _moduleRef(txn, moduleId);
    var earnedXp = await _awardXp(
      txn,
      uid,
      amount: 10,
      awardId: '${uid}_xp_lesson_${moduleRef}_$lessonIndex',
      reason: 'lesson',
      now: now,
    );
    // Day and week boundaries follow the device's local calendar; the stored
    // timestamps remain UTC, so the boundaries are converted to UTC for the
    // comparisons.
    final dayStart = localDayStart(nowTime).toUtc().toIso8601String();
    final nextDayStart = localNextDayStart(nowTime).toUtc().toIso8601String();
    final todayKey = localDateKey(nowTime);
    if (await _count(
          txn,
          'SELECT COUNT(*) AS count FROM lesson_completions WHERE uid = ? AND completed_at >= ? AND completed_at < ?',
          [uid, dayStart, nextDayStart],
        ) ==
        1) {
      earnedXp += await _awardXp(
        txn,
        uid,
        amount: 5,
        awardId: '${uid}_xp_daily_$todayKey',
        reason: 'daily_bonus',
        now: now,
      );
      await txn.insert('learning_history', {
        'id': '${uid}_daily_$todayKey',
        'uid': uid,
        'event_type': 'daily_bonus_awarded',
        'entity_id': todayKey,
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    final localWeek = localWeekStart(nowTime);
    final weekStart = localWeek.toUtc().toIso8601String();
    // At least (not exactly) five: lessons merged from another phone may
    // already have passed five this week without a bonus. Given once.
    if (await _count(
          txn,
          'SELECT COUNT(*) AS count FROM lesson_completions WHERE uid = ? AND completed_at >= ?',
          [uid, weekStart],
        ) >=
        weeklyBonusLessons) {
      earnedXp += await _awardWeeklyBonus(
        txn,
        uid,
        weekKey: dateKeyOf(localWeek),
        at: now,
      );
    }
    await txn.insert('learning_history', {
      'id': '${uid}_${moduleId}_${lessonIndex}_$now',
      'uid': uid,
      'event_type': 'lesson_completed',
      'entity_id': '$moduleId:$lessonIndex',
      'created_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return (completed: true, xpAwarded: earnedXp);
  }

  Future<Map<String, Object?>?> moduleProgress(String uid, int moduleId) async {
    final rows = await (await database).query(
      'learning_progress',
      where: 'uid = ? AND module_id = ?',
      whereArgs: [uid, moduleId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final completed = await (await database).query(
      'lesson_completions',
      columns: ['lesson_index'],
      where: 'uid = ? AND module_id = ?',
      whereArgs: [uid, moduleId],
      orderBy: 'lesson_index',
    );
    return {
      'last_lesson_index': rows.single['last_lesson_index'],
      'completed_lesson_indices': completed
          .map((item) => item['lesson_index'])
          .toList(),
    };
  }

  Future<Map<String, Object?>> submitQuiz(
    String uid,
    int moduleId,
    int lessonIndex,
    List<int> answers,
  ) async {
    final db = await database;
    return db.transaction((txn) async {
      final lessonRows = await txn.query(
        'lessons',
        columns: ['id'],
        where: 'module_id = ? AND lesson_index = ?',
        whereArgs: [moduleId, lessonIndex],
        limit: 1,
      );
      if (lessonRows.isEmpty) throw const FormatException('Lesson not found.');
      final lessonId = lessonRows.single['id']! as int;
      final questions = await txn.query(
        'quiz_questions',
        where: 'lesson_id = ?',
        whereArgs: [lessonId],
        orderBy: 'position',
      );
      if (questions.isEmpty) {
        throw const FormatException('This lesson has no quiz questions.');
      }
      if (answers.length != questions.length) {
        throw const FormatException(
          'Answer every quiz question before submitting.',
        );
      }
      final resultQuestions = <Map<String, dynamic>>[];
      var correctAnswers = 0;
      for (var index = 0; index < questions.length; index++) {
        final question = questions[index];
        final choices = await txn.query(
          'quiz_answers',
          columns: ['answer_text'],
          where: 'question_id = ?',
          whereArgs: [question['id']],
          orderBy: 'position',
        );
        final choiceList = choices
            .map((item) => item['answer_text'] as String)
            .toList();
        final correct = question['correct_answer_index']! as int;
        if (answers[index] < 0 || answers[index] >= choiceList.length) {
          throw const FormatException('A selected quiz answer is invalid.');
        }
        if (answers[index] == correct) correctAnswers++;
        resultQuestions.add({
          'question': question['question'],
          'choices': choiceList,
          'selected_answer_index': answers[index],
          'correct_answer_index': correct,
          'explanation': question['explanation'],
        });
      }
      final now = DateTime.now().toUtc().toIso8601String();
      final previous = await txn.rawQuery(
        'SELECT MAX(score) AS best FROM quiz_results WHERE uid = ? AND module_id = ? AND lesson_index = ?',
        [uid, moduleId, lessonIndex],
      );
      final score = (100 * correctAnswers / questions.length).round();
      final completion = await _recordLessonCompletion(
        txn,
        uid,
        moduleId,
        lessonIndex,
      );
      final xpAwarded = score > ((previous.first['best'] as int?) ?? -1)
          ? correctAnswers
          : 0;
      if (xpAwarded > 0) {
        // Every improved attempt is its own award: a random ID, so attempts
        // on two phones both count and a re-merged attempt does not.
        await _awardXp(
          txn,
          uid,
          amount: xpAwarded,
          awardId: '${uid}_xp_quiz_${const Uuid().v4()}',
          reason: 'quiz',
          now: now,
        );
      }
      final resultId = await txn.insert('quiz_results', {
        'uid': uid,
        'module_id': moduleId,
        'lesson_index': lessonIndex,
        'score': score,
        'total_questions': questions.length,
        'correct_answers': correctAnswers,
        'answers_json': jsonEncode(resultQuestions),
        'completed_at': now,
      });
      await txn.insert('learning_history', {
        // Unique across phones, so merging two phones' histories keeps
        // both attempts (a local result ID repeats on another phone).
        'id': '${uid}_quiz_${const Uuid().v4()}',
        'uid': uid,
        'event_type': 'quiz_completed',
        'entity_id': '$moduleId:$lessonIndex',
        'event_data_json': jsonEncode({'score': score, 'result_id': resultId}),
        'created_at': now,
      });
      return {
        'attempt_id': resultId,
        'score': score,
        'total_questions': questions.length,
        'correct_answers': correctAnswers,
        'incorrect_answers': questions.length - correctAnswers,
        'xp_awarded': xpAwarded,
        'lesson_xp_awarded': completion.xpAwarded,
        'total_xp_awarded': completion.xpAwarded + xpAwarded,
        'completed_at': now,
        'questions': resultQuestions,
      };
    });
  }

  Future<List<Map<String, Object?>>> vocabulary({String query = ''}) async {
    final normalized = query.trim();
    return (await database).query(
      'vocabulary',
      where: normalized.isEmpty ? null : 'english LIKE ? OR bisaya LIKE ? OR subanen LIKE ? OR alternate_forms LIKE ?',
      whereArgs: normalized.isEmpty ? null : List.filled(4, '%$normalized%'),
      orderBy: 'source_file, source_row, id',
    );
  }

  Future<void> setVocabularyProgress({
    required String uid,
    required int vocabularyId,
    required bool learned,
    required bool bookmarked,
  }) async {
    await (await database).insert('vocabulary_progress', {
      'uid': uid,
      'vocabulary_id': vocabularyId,
      'is_learned': learned ? 1 : 0,
      'is_bookmarked': bookmarked ? 1 : 0,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Map<String, Object?>>> vocabularyProgress(String uid) async =>
      (await database).query(
        'vocabulary_progress',
        where: 'uid = ?',
        whereArgs: [uid],
        orderBy: 'vocabulary_id',
      );

  Future<List<Map<String, Object?>>> quizAttempts(
    String uid,
    int moduleId,
    int lessonIndex,
  ) async {
    final rows = await (await database).query(
      'quiz_results',
      where: 'uid = ? AND module_id = ? AND lesson_index = ?',
      whereArgs: [uid, moduleId, lessonIndex],
      orderBy: 'completed_at DESC',
    );
    return rows
        .map(
          (row) => {
            'attempt_id': row['id'],
            'score': row['score'],
            'total_questions': row['total_questions'],
            'correct_answers': row['correct_answers'],
            'incorrect_answers':
                (row['total_questions']! as int) -
                (row['correct_answers']! as int),
            'completed_at': row['completed_at'],
            'questions': _decodeList(row['answers_json'] as String),
          },
        )
        .toList();
  }

  /// Every history row belongs to a learner, so per-UID queries never see
  /// ownerless events.
  Future<void> addHistory({
    required String id,
    required String uid,
    required String eventType,
    String? entityId,
    Map<String, dynamic> eventData = const {},
  }) async {
    if (uid.trim().isEmpty) {
      throw ArgumentError.value(uid, 'uid', 'A history owner is required.');
    }
    await (await database).insert('learning_history', {
      'id': id,
      'uid': uid,
      'event_type': eventType,
      'entity_id': entityId,
      'event_data_json': jsonEncode(eventData),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Runs SQLite's integrity and foreign-key checks and looks for learner
  /// data with no owning learner in the tables that have no foreign key
  /// (`learning_history`, `dictionary_searches`). Returns a description of
  /// each problem; an empty list means the database is consistent.
  Future<List<String>> integrityProblems() async {
    final db = await database;
    final problems = <String>[];
    final integrity = await db.rawQuery('PRAGMA integrity_check');
    for (final row in integrity) {
      final message = row.values.first?.toString() ?? '';
      if (message != 'ok') problems.add('integrity: $message');
    }
    for (final row in await db.rawQuery('PRAGMA foreign_key_check')) {
      problems.add(
        'foreign key: ${row['table']} row ${row['rowid']} → ${row['parent']}',
      );
    }
    for (final table in const ['learning_history', 'dictionary_searches']) {
      final orphans = await _count(
        db,
        'SELECT COUNT(*) AS count FROM $table '
        'WHERE uid IS NULL OR uid NOT IN (SELECT uid FROM learners)',
        const [],
      );
      if (orphans > 0) {
        problems.add('$table: $orphans row(s) without a learner');
      }
    }
    return problems;
  }

  Future<List<Map<String, dynamic>>> historyEvents({
    required String uid,
    required String eventType,
  }) async {
    final rows = await (await database).query(
      'learning_history',
      where: 'uid = ? AND event_type = ?',
      whereArgs: [uid, eventType],
      orderBy: 'created_at DESC',
    );
    return rows
        .map(
          (row) => {
            'id': row['id'],
            'created_at': row['created_at'],
            'event_data': jsonDecode(row['event_data_json']! as String),
          },
        )
        .toList();
  }

  Future<void> savePack(Map<String, dynamic> pack) async {
    final id = pack['id'];
    final type = pack['type'];
    final title = pack['title'];
    final data = pack['data'];
    final media = pack['media'] ?? <String, String>{};
    if (id is! String ||
        type is! String ||
        title is! String ||
        data == null ||
        media is! Map) {
      throw const FormatException('Offline content pack is incomplete.');
    }
    final dataJson = jsonEncode(data);
    final mediaJson = jsonEncode(media);
    await (await database).insert('content_packs', {
      'id': id,
      'type': type,
      'title': title,
      'size_bytes':
          utf8.encode(dataJson).length + utf8.encode(mediaJson).length,
      'data_json': dataJson,
      'media_json': mediaJson,
      'downloaded_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Map<String, dynamic>>> packs() async {
    final rows = await (await database).query(
      'content_packs',
      orderBy: 'title',
    );
    return rows.map((row) {
      return {
        'id': row['id'],
        'type': row['type'],
        'title': row['title'],
        'size_bytes': row['size_bytes'],
        'downloaded_at': row['downloaded_at'],
        'data': jsonDecode(row['data_json']! as String),
        'media': jsonDecode(row['media_json']! as String),
      };
    }).toList();
  }

  Future<Map<String, dynamic>?> pack(String id) async {
    final rows = await (await database).query(
      'content_packs',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return {
      'id': row['id'],
      'type': row['type'],
      'title': row['title'],
      'size_bytes': row['size_bytes'],
      'downloaded_at': row['downloaded_at'],
      'data': jsonDecode(row['data_json']! as String),
      'media': jsonDecode(row['media_json']! as String),
    };
  }

  Future<void> removePack(String id) async {
    await (await database).delete(
      'content_packs',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> addRecentSearch(String uid, String query) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return;
    final db = await database;
    await db.delete(
      'dictionary_searches',
      where: 'uid = ? AND query = ? COLLATE NOCASE',
      whereArgs: [uid, normalized],
    );
    await db.insert('dictionary_searches', {
      'uid': uid,
      'query': normalized,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    await db.rawDelete(
      'DELETE FROM dictionary_searches WHERE uid = ? AND id NOT IN (SELECT id FROM dictionary_searches WHERE uid = ? ORDER BY id DESC LIMIT 10)',
      [uid, uid],
    );
  }

  Future<List<String>> recentSearches(String uid) async {
    final rows = await (await database).query(
      'dictionary_searches',
      columns: ['query'],
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'id DESC',
      limit: 10,
    );
    return rows.map((item) => item['query']! as String).toList();
  }

  /// Searches every active vocabulary entry, verified or not (decision D5).
  /// Verified entries are listed first; callers must label the rest as
  /// pending review.
  Future<List<Map<String, Object?>>> searchVocabulary({
    required String column,
    required String query,
  }) async {
    const columns = {'subanen', 'english', 'bisaya'};
    if (!columns.contains(column)) throw ArgumentError.value(column, 'column');
    return (await database).rawQuery(
      'SELECT * FROM vocabulary WHERE is_active = 1 AND $column LIKE ? COLLATE NOCASE '
      'ORDER BY is_verified DESC, $column LIMIT 50',
      ['%${query.trim()}%'],
    );
  }

  Future<List<Map<String, Object?>>> adminVocabulary({
    String query = '',
  }) async {
    final value = '%${query.trim()}%';
    return (await database).query(
      'vocabulary',
      where: query.trim().isEmpty
          ? null
          : 'subanen LIKE ? OR english LIKE ? OR bisaya LIKE ?',
      whereArgs: query.trim().isEmpty ? null : [value, value, value],
      orderBy: 'source_file, source_row, id',
      limit: 500,
    );
  }

  /// Creates an admin entry, or updates an existing one in place. An update
  /// never changes `source_key`, `source_file` or `source_row`, so an edited
  /// workbook entry keeps its identity: it stays in the offline vocabulary
  /// list and the next workbook import updates it instead of adding a
  /// duplicate.
  Future<int> saveVocabulary(Map<String, dynamic> entry, {int? entryId}) async {
    final row = <String, Object?>{
      'english': entry['english_translation'] ?? '',
      'bisaya': entry['bisaya_translation'] ?? '',
      'subanen': entry['subanen_word'] ?? '',
      'module': entry['module'] ?? '',
      'topic': entry['topic'] ?? '',
      'pronunciation': entry['pronunciation'],
      'audio_url': entry['audio_url'],
      'source': entry['source'] ?? '',
      'review_status': entry['review_status'] ?? 'Pending review',
      'is_verified': entry['is_verified'] == true ? 1 : 0,
      'is_active': entry['is_active'] == false ? 0 : 1,
    };
    final db = await database;
    if (entryId == null) {
      return db.insert('vocabulary', {
        ...row,
        'source_key': 'admin:${const Uuid().v4()}',
        'source_file': entry['source'] ?? 'LearnLite local entry',
      });
    }
    await db.update('vocabulary', row, where: 'id = ?', whereArgs: [entryId]);
    return entryId;
  }

  Future<void> deactivateVocabulary(int entryId) async {
    await (await database).update(
      'vocabulary',
      {'is_active': 0},
      where: 'id = ?',
      whereArgs: [entryId],
    );
  }

  /// Lessons in one local calendar week that earn the weekly bonus.
  static const weeklyBonusLessons = 5;

  /// Gives the weekly bonus for [weekKey] unless the account already has it:
  /// as an XP award, or as a `weekly_bonus_awarded` event from before awards
  /// were recorded (that XP is already in the account's total). Returns the
  /// XP added.
  Future<int> _awardWeeklyBonus(
    DatabaseExecutor txn,
    String uid, {
    required String weekKey,
    required String at,
  }) async {
    final eventId = '${uid}_weekly_$weekKey';
    final given = await txn.query(
      'learning_history',
      columns: ['id'],
      where: 'id IN (?, ?)',
      whereArgs: [eventId, '${uid}_xp_weekly_$weekKey'],
      limit: 1,
    );
    if (given.isNotEmpty) return 0;
    final added = await _awardXp(
      txn,
      uid,
      amount: 25,
      awardId: '${uid}_xp_weekly_$weekKey',
      reason: 'weekly_bonus',
      now: at,
    );
    await txn.insert('learning_history', {
      'id': eventId,
      'uid': uid,
      'event_type': 'weekly_bonus_awarded',
      'entity_id': weekKey,
      'created_at': at,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return added;
  }

  /// After lessons from another phone are merged in: gives the weekly bonus
  /// for every local week whose combined lessons reach
  /// [weeklyBonusLessons] and that has no bonus yet (neither phone reached
  /// five on its own). Run inside the merge's transaction. Repeating it adds
  /// nothing. Only the weeks of [onlyWeeksOf] (the merged lessons' times)
  /// are checked, so lessons from long ago never earn a late bonus. Returns
  /// the XP added.
  Future<int> awardMissingWeeklyBonuses(
    DatabaseExecutor txn,
    String uid, {
    required Iterable<String> onlyWeeksOf,
  }) async {
    final weeks = {
      for (final at in onlyWeeksOf)
        if (DateTime.tryParse(at) case final time?)
          dateKeyOf(localWeekStart(time)),
    };
    if (weeks.isEmpty) return 0;
    final rows = await txn.query(
      'lesson_completions',
      columns: ['completed_at'],
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'completed_at',
    );
    final countByWeek = <String, int>{};
    final reachedAt = <String, String>{};
    for (final row in rows) {
      final at = row['completed_at']! as String;
      final time = DateTime.tryParse(at);
      if (time == null) continue;
      final week = dateKeyOf(localWeekStart(time));
      final count = (countByWeek[week] ?? 0) + 1;
      countByWeek[week] = count;
      // Dated at the lesson that reached five.
      if (count == weeklyBonusLessons && weeks.contains(week)) {
        reachedAt[week] = at;
      }
    }
    var added = 0;
    for (final MapEntry(key: week, value: at) in reachedAt.entries) {
      added += await _awardWeeklyBonus(txn, uid, weekKey: week, at: at);
    }
    return added;
  }

  /// `learning_history` event type of one XP award. Its `event_data_json`
  /// holds `{"amount": n}`.
  static const xpAwardEvent = 'xp_awarded';

  /// Gives [uid] [amount] XP once per [awardId] (which must start with the
  /// UID): the award is recorded in `learning_history`, which the online
  /// backup merges by ID, and `learners.xp` grows by the same amount in the
  /// same transaction. Returns the XP added (0 if this award already
  /// exists).
  ///
  /// `learners.xp` = (XP from before awards were recorded) + every award, so
  /// two phones' XP can be merged without counting an award twice (see
  /// `LearnerBackup`).
  Future<int> _awardXp(
    DatabaseExecutor txn,
    String uid, {
    required int amount,
    required String awardId,
    required String reason,
    required String now,
  }) async {
    if (amount <= 0) return 0;
    final existing = await txn.query(
      'learning_history',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [awardId],
      limit: 1,
    );
    if (existing.isNotEmpty) return 0;
    await txn.insert('learning_history', {
      'id': awardId,
      'uid': uid,
      'event_type': xpAwardEvent,
      'entity_id': reason,
      'event_data_json': jsonEncode({'amount': amount}),
      'created_at': now,
    });
    await txn.rawUpdate(
      'UPDATE learners SET xp = xp + ?, updated_at = ? WHERE uid = ?',
      [amount, now, uid],
    );
    return amount;
  }

  /// Records one XP award (see [_awardXp]) in its own transaction.
  Future<int> awardXp({
    required String uid,
    required int amount,
    required String awardId,
    required String reason,
  }) async {
    if (!awardId.startsWith('${uid}_')) {
      throw ArgumentError.value(awardId, 'awardId', 'must start with the UID');
    }
    final now = clock().toUtc().toIso8601String();
    return (await database).transaction(
      (txn) => _awardXp(
        txn,
        uid,
        amount: amount,
        awardId: awardId,
        reason: reason,
        now: now,
      ),
    );
  }

  /// Sum of [uid]'s recorded XP awards.
  static Future<int> recordedXpAwards(DatabaseExecutor db, String uid) async {
    final rows = await db.query(
      'learning_history',
      columns: ['event_data_json'],
      where: 'uid = ? AND event_type = ?',
      whereArgs: [uid, xpAwardEvent],
    );
    var total = 0;
    for (final row in rows) {
      total += xpAwardAmount(row['event_data_json']);
    }
    return total;
  }

  /// XP that an older app version gave without recording an award: one
  /// award per lesson completion (10), `daily_bonus_awarded` event (5) and
  /// `weekly_bonus_awarded` event (25) that has no award with the ID this
  /// version would have used. That XP is already in the account's total;
  /// recording it as an award (see [recordLegacyXpAward]) lets the same
  /// lesson, day or week earned on a newer phone count once after a merge.
  ///
  /// [completions] are (module reference, lesson index) pairs; [history]
  /// holds `learning_history` rows or backup history items. Keyed by award
  /// ID.
  static Map<String, LegacyXpAward> unrecordedLegacyXpAwards({
    required String uid,
    required Iterable<({String module, Object? lessonIndex, String at})>
    completions,
    required Iterable<Map<String, Object?>> history,
  }) {
    final recorded = {
      for (final item in history)
        if (item['event_type'] == xpAwardEvent && item['id'] is String)
          item['id']! as String,
    };
    final awards = <String, LegacyXpAward>{};
    void add(String id, int amount, String reason, String at) {
      if (!recorded.contains(id)) {
        awards.putIfAbsent(
          id,
          () => (id: id, amount: amount, reason: reason, at: at),
        );
      }
    }

    for (final completion in completions) {
      final index = completion.lessonIndex;
      if (index is! int) continue;
      add(
        '${uid}_xp_lesson_${completion.module}_$index',
        10,
        'lesson',
        completion.at,
      );
    }
    for (final item in history) {
      final key = item['entity_id'];
      final at = item['created_at'];
      if (key is! String || key.isEmpty || at is! String) continue;
      switch (item['event_type']) {
        case 'daily_bonus_awarded':
          add('${uid}_xp_daily_$key', 5, 'daily_bonus', at);
        case 'weekly_bonus_awarded':
          add('${uid}_xp_weekly_$key', 25, 'weekly_bonus', at);
      }
    }
    return awards;
  }

  /// Records [award] (see [unrecordedLegacyXpAwards]) without changing
  /// `learners.xp`: its XP is already counted there. Does nothing when the
  /// award exists.
  static Future<void> recordLegacyXpAward(
    DatabaseExecutor txn,
    String uid,
    LegacyXpAward award,
  ) async {
    await txn.insert('learning_history', {
      'id': award.id,
      'uid': uid,
      'event_type': xpAwardEvent,
      'entity_id': award.reason,
      'event_data_json': jsonEncode({'amount': award.amount, 'legacy': true}),
      'created_at': award.at,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// The amount in one award's `event_data_json`; 0 when unreadable.
  static int xpAwardAmount(Object? eventDataJson) {
    if (eventDataJson is! String) return 0;
    try {
      final data = jsonDecode(eventDataJson);
      final amount = data is Map ? data['amount'] : null;
      return amount is int && amount > 0 ? amount : 0;
    } on FormatException {
      return 0;
    }
  }

  /// A module's reference that is the same on every phone
  /// (`bundled_module:<key>` or `server_module:<id>`), or `local:<id>`.
  Future<String> _moduleRef(DatabaseExecutor txn, int moduleId) async {
    final rows = await txn.query(
      'app_metadata',
      columns: ['key'],
      where: "value = ? AND (key LIKE 'bundled_module:%' OR key LIKE ?)",
      whereArgs: ['$moduleId', '$serverModuleKeyPrefix%'],
      limit: 1,
    );
    return rows.isEmpty ? 'local:$moduleId' : rows.single['key']! as String;
  }

  Future<int> _count(
    DatabaseExecutor db,
    String sql,
    List<Object?> args,
  ) async => (await db.rawQuery(sql, args)).single['count']! as int;

  Future<void> saveResource({
    required String id,
    required String name,
    required String mediaType,
    required List<int> bytes,
    int? moduleId,
    int? lessonIndex,
    int? vocabularyId,
  }) async {
    await (await database).insert('local_resources', {
      'id': id,
      'name': name,
      'media_type': mediaType,
      'size_bytes': bytes.length,
      'module_id': moduleId,
      'lesson_index': lessonIndex,
      'vocabulary_id': vocabularyId,
      'bytes': bytes,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Map<String, Object?>>> resources() async =>
      (await database).query('local_resources', orderBy: 'created_at DESC');

  Future<List<int>?> resourceBytes(String id) async {
    final rows = await (await database).query(
      'local_resources',
      columns: ['bytes'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : (rows.single['bytes']! as List<int>);
  }

  Future<int> storedBytes() async {
    // Downloaded packs plus lesson media synced from the classroom server.
    final rows = await (await database).rawQuery(
      'SELECT (SELECT COALESCE(SUM(size_bytes), 0) FROM content_packs) + '
      "(SELECT COALESCE(SUM(size_bytes), 0) FROM local_resources WHERE id LIKE '$serverMediaPrefix%') "
      'AS size',
    );
    return rows.single['size']! as int;
  }

  List<dynamic> _decodeList(String? json) {
    if (json == null) return const [];
    final decoded = jsonDecode(json);
    if (decoded is! List) {
      throw const FormatException('Saved learning data is invalid.');
    }
    return decoded;
  }
}

/// What one server sync stored on the device.
class ServerSyncCounts {
  const ServerSyncCounts({
    required this.modules,
    required this.entries,
    required this.unpublishedModules,
    required this.hiddenEntries,
    this.mediaDownloaded = 0,
    this.mediaRemoved = 0,
  });

  final int modules;
  final int entries;
  final int unpublishedModules;
  final int hiddenEntries;

  /// Audio and image files downloaded in this sync.
  final int mediaDownloaded;

  /// Stored server files deleted because no content uses them any more.
  final int mediaRemoved;
}

/// One lesson or dictionary file from the server. [bytes] is null when the
/// same file is already stored on the device.
class ServerMedia {
  const ServerMedia({required this.mediaType, this.bytes});
  final String mediaType;
  final List<int>? bytes;
}
