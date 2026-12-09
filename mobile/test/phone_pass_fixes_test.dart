// Regression tests for defects found in the physical-phone pass on
// 2026-12-05 (vivo V2344, Android 14). See PHASE_PROGRESS.md.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/server_content_sync.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/content/offline_content_screen.dart';
import 'package:learnlite/features/tutor/tutor_conversation.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('Tutor follow-up detection', () {
    test('questions that refer back are follow-ups', () {
      for (final text in [
        'And is it formal?',
        'Give me an example',
        'why?',
        'what about at night?',
        'and at night?',
        'give another example',
        'Use that in a sentence',
        'Is it polite?',
      ]) {
        expect(isTutorFollowUp(text), isTrue, reason: text);
      }
    });

    test('short new questions are not follow-ups', () {
      for (final text in [
        'What is a flashcard?',
        'What is a noun?',
        'How do I count to ten?',
        'Who are the Subanen?',
        'Hi',
      ]) {
        expect(isTutorFollowUp(text), isFalse, reason: text);
      }
    });
  });

  testWidgets(
    'a new question that matches no word does not reuse the last question\'s words',
    (tester) async {
      const love = LocalVocabularyEntry(
        id: 1,
        english: 'To love',
        bisaya: 'Higugmaon',
        subanen: 'mekpetail',
        module: 'Everyday Phrases',
        topic: 'Common actions',
        variety: '',
        alternateForms: '',
        source: 'Workbook',
        reviewStatus: 'Pending review',
        notes: '',
        sourceFile: 'test',
        sourceRow: 1,
      );
      final lookups = <String>[];
      final sentContext = <Object?>[];
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          if (request.url.path == '/ai/prepare') {
            return http.Response(jsonEncode({'state': 'ready'}), 200);
          }
          if (request.url.path == '/ai/chat/stream') {
            return http.Response('', 404);
          }
          sentContext.add((jsonDecode(request.body) as Map)['context']);
          return http.Response(jsonEncode({'response': 'Reply.'}), 200);
        }),
      );
      addTearDown(gateway.close);
      await tester.pumpWidget(
        MaterialApp(
          home: TutorScreen(
            gateway: gateway,
            vocabularyLookup: (question) async {
              lookups.add(question);
              return question.toLowerCase().contains('love')
                  ? const [love]
                  : const [];
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> ask(String text) async {
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('tutor-message-input')),
            matching: find.byType(TextField),
          ),
          text,
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('tutor-send')));
        await tester.pumpAndSettle();
      }

      await ask('How do I say love in Subanen?');
      await ask('What is a flashcard?');

      expect(lookups, ['How do I say love in Subanen?', 'What is a flashcard?']);
      final last = sentContext.last;
      expect(last == null || (last as List).isEmpty, isTrue);
      // Only under the "love" reply, not under the flashcard reply.
      expect(find.textContaining('mekpetail = To love'), findsOneWidget);
    },
  );

  group('Offline content: progress note', () {
    late LearningDatabase database;

    setUp(() async {
      database = LearningDatabase(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await database.database;
    });

    tearDown(() => database.close());

    testWidgets(
      'does not claim progress never leaves the phone (online backup exists)',
      (tester) async {
        final sync = ServerContentSync(
          database: database,
          idTokenProvider: () async => null,
          apiBaseUrl: 'https://classroom.example',
          client: MockClient((_) async => http.Response('{}', 404)),
        );
        expect(ServerContentSync.progressReportsEnabled, isFalse);

        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(body: ServerSyncCard(sync: sync)),
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();

        final note = tester.widget<Text>(
          find.byKey(const ValueKey('progress-sharing-note')),
        );
        final text = note.data!;
        expect(text, isNot(contains('not sent anywhere')));
        expect(text, contains('sends nothing to your teacher'));
        expect(text, contains('backed up to your own LearnLite account'));
      },
    );
  });
}
