import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/content/content_gateway.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/content/local_vocabulary_screen.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Offline use with no classroom server: the AI Tutor's unavailable notice,
/// and an optimistic vocabulary change that really lands in SQLite.
void main() {
  sqfliteFfiInit();

  Future<void> settleIo(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }
  }

  /// Lets real I/O run until [finder] matches, so a slow machine (the
  /// catalog holds over 15,000 entries) does not fail the test.
  Future<void> pumpUntilFound(
    WidgetTester tester,
    Finder finder, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (finder.evaluate().isEmpty) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for $finder');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump();
    }
  }

  testWidgets('AI Tutor explains it is unavailable with no server configured', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: TutorScreen(
          apiBaseUrl: '', // offline: no classroom computer configured
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The Tutor says why it is unavailable, and nothing can be sent.
    expect(find.textContaining('not configured'), findsOneWidget);
    final send = tester.widget<IconButton>(
      find.byKey(const ValueKey('tutor-send')),
    );
    expect(send.onPressed, isNull);
  });

  testWidgets('optimistic bookmark is persisted to SQLite offline', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = LearningDatabase(
      factory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
    );
    final gateway = _SqliteGateway(database, uid: 'offline-guest');
    await tester.runAsync(() async {
      await database.seedVocabulary(await LocalVocabularyRepository().load());
      // As the app's gateway does for a guest (_ownerUid).
      await database.ensureLearner(
        uid: 'offline-guest',
        email: '',
        fullName: 'Offline learner',
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LocalVocabularyScreen(gateway: gateway)),
      ),
    );
    await pumpUntilFound(tester, find.byTooltip('Save word'));

    await tester.tap(find.byTooltip('Save word').first);
    await tester.pump();
    // Shown at once, before the database write completes.
    expect(find.byTooltip('Remove saved word'), findsOneWidget);

    // Wait for the write to land, however long it takes on this machine.
    Future<List<LocalVocabularyEntry>> savedEntries() async {
      final catalog = await database.vocabularyCatalog(uid: 'offline-guest');
      return catalog.search('').where((e) => e.isBookmarked).toList();
    }

    var saved = <LocalVocabularyEntry>[];
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (saved.isEmpty && DateTime.now().isBefore(deadline)) {
      await settleIo(tester);
      saved = (await tester.runAsync(savedEntries)) ?? [];
    }
    await settleIo(tester);
    expect(saved, hasLength(1));
    expect(find.byTooltip('Remove saved word'), findsOneWidget);
    await tester.runAsync(database.close);
  });
}

class _SqliteGateway implements DictionaryGateway {
  _SqliteGateway(this.database, {required this.uid});

  final LearningDatabase database;
  final String uid;

  @override
  Future<LocalVocabularyCatalog> localVocabulary() =>
      database.vocabularyCatalog(uid: uid);

  @override
  Future<void> setVocabularyLearningStatus({
    required int vocabularyId,
    required bool learned,
    required bool bookmarked,
  }) => database.setVocabularyProgress(
    uid: uid,
    vocabularyId: vocabularyId,
    learned: learned,
    bookmarked: bookmarked,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
