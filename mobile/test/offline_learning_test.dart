import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/content/content_gateway.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/content/local_vocabulary_screen.dart';
import 'package:learnlite/features/tutor/classroom_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Offline use with no classroom server: the Classroom board and Quick
/// Check, and an optimistic vocabulary change that really lands in SQLite.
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

  testWidgets(
    'Classroom board and Quick Check work with no server configured',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final catalog = await tester.runAsync(
        () => LocalVocabularyRepository().load(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ClassroomScreen(
            isGuest: false,
            apiBaseUrl: '', // offline: no classroom computer configured
            loadVocabulary: () async => [
              ...catalog!.vocabulary,
              ...catalog.starterList,
            ],
            random: Random(1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('classroom-topic-0')));
      await tester.pumpAndSettle();
      // Real workbook words are on the board.
      expect(find.textContaining('  =  '), findsWidgets);
      // The AI parts explain why they are unavailable; nothing is sent.
      expect(find.byKey(const ValueKey('classroom-teach')), findsNothing);
      expect(find.textContaining('not configured'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('classroom-choice-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('classroom-score')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('classroom-next-question')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('classroom-choice-0')), findsOneWidget);
    },
  );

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
    await settleIo(tester);

    await tester.tap(find.byTooltip('Save word').first);
    await tester.pump();
    // Shown at once, before the database write completes.
    expect(find.byTooltip('Remove saved word'), findsOneWidget);
    await settleIo(tester);

    final saved = await tester.runAsync(() async {
      final catalog = await database.vocabularyCatalog(uid: 'offline-guest');
      return catalog.search('').where((e) => e.isBookmarked).toList();
    });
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
