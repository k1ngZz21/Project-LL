import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/tutor/tutor_chat_store.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  Finder input() => find.descendant(
    of: find.byKey(const ValueKey('tutor-message-input')),
    matching: find.byType(TextField),
  );

  Future<void> ask(WidgetTester tester, String text) async {
    await tester.enterText(input(), text);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('tutor-send')));
    await tester.pump();
  }

  OllamaTutorGateway gateway({required bool up, void Function()? onChat}) =>
      OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          if (request.url.path == '/ai/prepare') {
            return http.Response(jsonEncode({'state': 'ready'}), 200);
          }
          onChat?.call();
          if (!up) {
            return http.Response(
              jsonEncode({'detail': 'The Tutor computer is busy.'}),
              503,
            );
          }
          return http.Response(jsonEncode({'response': 'Kumusta!'}), 200);
        }),
      );

  Future<void> open(
    WidgetTester tester,
    TutorChatStore store,
    OllamaTutorGateway gateway,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TutorScreen(gateway: gateway, chatStore: store),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a conversation is saved and comes back after reopening', (
    tester,
  ) async {
    final store = MemoryTutorChatStore();
    final online = gateway(up: true);
    addTearDown(online.close);
    await open(tester, store, online);
    await ask(tester, 'How do I greet?');
    await tester.pumpAndSettle();

    expect(
      store.messages('ask').map((m) => (m.role, m.content, m.status)),
      [
        (TutorMessageRole.user, 'How do I greet?', TutorStoredStatus.done),
        (TutorMessageRole.assistant, 'Kumusta!', TutorStoredStatus.done),
      ],
    );

    // Closed and opened again (another screen, or after a restart).
    await tester.pumpWidget(const SizedBox());
    await open(tester, store, online);
    expect(find.text('How do I greet?'), findsOneWidget);
    expect(find.text('Kumusta!'), findsOneWidget);
  });

  testWidgets('an unanswered question is kept and offered for Retry only', (
    tester,
  ) async {
    final store = MemoryTutorChatStore();
    var chats = 0;
    final offline = gateway(up: false, onChat: () => chats++);
    addTearDown(offline.close);
    await open(tester, store, offline);
    await ask(tester, 'What is "water"?');
    await tester.pumpAndSettle();

    expect(chats, 1);
    expect(store.messages('ask').single.status, TutorStoredStatus.failed);

    await tester.pumpWidget(const SizedBox());
    var laterChats = 0;
    final online = gateway(up: true, onChat: () => laterChats++);
    addTearDown(online.close);
    await open(tester, store, online);

    // Shown with Retry, and not sent again by itself.
    expect(find.text('What is "water"?'), findsOneWidget);
    expect(find.byKey(const ValueKey('tutor-retry')), findsOneWidget);
    expect(laterChats, 0);

    await tester.tap(find.byKey(const ValueKey('tutor-retry')));
    await tester.pumpAndSettle();
    expect(laterChats, 1);
    // The same saved question is answered, not saved a second time.
    expect(
      store.messages('ask').map((m) => (m.role, m.status)),
      [
        (TutorMessageRole.user, TutorStoredStatus.done),
        (TutorMessageRole.assistant, TutorStoredStatus.done),
      ],
    );
  });

  testWidgets('a question pending when the app closed is offered for Retry', (
    tester,
  ) async {
    final store = MemoryTutorChatStore();
    await store.addTutorChatMessage(
      'ask',
      role: TutorMessageRole.user,
      content: 'Unfinished question',
      status: TutorStoredStatus.pending,
    );
    var chats = 0;
    final online = gateway(up: true, onChat: () => chats++);
    addTearDown(online.close);
    await open(tester, store, online);
    expect(find.text('Unfinished question'), findsOneWidget);
    expect(find.byKey(const ValueKey('tutor-retry')), findsOneWidget);
    expect(chats, 0);
  });

  testWidgets('the unsent draft survives closing the screen', (tester) async {
    final store = MemoryTutorChatStore();
    final online = gateway(up: true);
    addTearDown(online.close);
    await open(tester, store, online);
    await tester.enterText(input(), 'Half-typed question');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
    expect(store.drafts['ask'], 'Half-typed question');

    await open(tester, store, online);
    expect(find.text('Half-typed question'), findsOneWidget);

    // Sending clears the draft.
    await tester.tap(find.byKey(const ValueKey('tutor-send')));
    await tester.pumpAndSettle();
    expect(store.drafts['ask'], isNull);
  });

  group('SQLite', () {
    Future<LearningDatabase> phone() async {
      final database = LearningDatabase(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await database.database;
      return database;
    }

    test('messages are saved per learner and conversation', () async {
      final db = await phone();
      addTearDown(db.close);
      final id = await db.addTutorMessage(
        uid: 'a',
        conversation: 'ask',
        role: 'user',
        content: 'Q1',
        status: 'pending',
      );
      await db.addTutorMessage(
        uid: 'b',
        conversation: 'ask',
        role: 'user',
        content: 'Other learner',
        status: 'done',
      );
      await db.updateTutorMessageStatus('a', id, 'done');
      // Another learner cannot change it.
      await db.updateTutorMessageStatus('b', id, 'failed');
      final rows = await db.tutorMessages('a', 'ask');
      expect(rows.single['content'], 'Q1');
      expect(rows.single['status'], 'done');
    });

    test('New conversation archives instead of deleting', () async {
      final db = await phone();
      addTearDown(db.close);
      await db.addTutorMessage(
        uid: 'a',
        conversation: 'ask',
        role: 'user',
        content: 'Old',
        status: 'done',
      );
      await db.archiveTutorConversation('a', 'ask');
      expect(await db.tutorMessages('a', 'ask'), isEmpty);
      final raw = await (await db.database).query('tutor_messages');
      expect(raw.single['archived'], 1);
    });

    test('drafts are saved and an empty draft is removed', () async {
      final db = await phone();
      addTearDown(db.close);
      await db.saveTutorDraft('a', 'ask', 'draft text');
      expect(await db.tutorDraft('a', 'ask'), 'draft text');
      await db.saveTutorDraft('a', 'ask', '  ');
      expect(await db.tutorDraft('a', 'ask'), '');
    });

    test('deleting an account also erases its Tutor messages and drafts',
        () async {
      final db = await phone();
      addTearDown(db.close);
      await db.createLearner(
        uid: 'gone',
        email: 'gone@example.com',
        username: 'gone',
        fullName: 'Gone',
        learningPreference: 'Both',
      );
      await db.addTutorMessage(
        uid: 'gone',
        conversation: 'ask',
        role: 'user',
        content: 'Q',
        status: 'done',
      );
      await db.saveTutorDraft('gone', 'ask', 'draft');
      await db.deleteLearnerData('gone');
      expect(await db.tutorMessages('gone', 'ask'), isEmpty);
      expect(await db.tutorDraft('gone', 'ask'), '');
    });
  });
}
