import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/tutor/learning_engine.dart';
import 'package:learnlite/features/tutor/learning_room_screen.dart';
import 'package:learnlite/features/tutor/practice_mode_screen.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_home_screen.dart';
import 'package:learnlite/features/tutor/tutor_learning_service.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';
import 'package:learnlite/widgets/answer_option_tile.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The AI Tutor's three experiences on a real (in-memory) SQLite database
/// with the bundled workbook, as a guest with no classroom computer unless a
/// test gives the Tutor a mock bridge.
void main() {
  sqfliteFfiInit();

  late LearningDatabase database;
  late FirebaseAuthGateway gateway;
  late TutorLearningService service;

  /// Lets real SQLite work finish. With [until], waits (up to 10 s) for it
  /// to appear, so a busy test machine does not fail the test.
  Future<void> settle(WidgetTester tester, {Finder? until}) async {
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (until == null ? i >= 5 : until.evaluate().isNotEmpty) return;
    }
  }

  Future<void> setUpData(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      database = LearningDatabase(
        factory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      final repository = LocalVocabularyRepository();
      await database.seedVocabularyIfChanged(repository);
      await database.seedWorkbookModulesIfChanged(repository);
      gateway = FirebaseAuthGateway(database: database, testOwnerUid: 'offline-guest');
      service = TutorLearningService(auth: gateway, dictionary: gateway);
    });
    addTearDown(() => tester.runAsync(database.close));
  }

  Future<TutorLearningSnapshot> load(WidgetTester tester) async =>
      (await tester.runAsync(service.load))!;

  OllamaTutorGateway unconfigured() =>
      OllamaTutorGateway(idTokenProvider: () async => null, apiBaseUrl: '');

  testWidgets('the Tutor opens on the conversation, Learning Room and Practice hidden', (
    tester,
  ) async {
    await setUpData(tester);
    final tutor = unconfigured();
    addTearDown(tutor.close);
    await tester.pumpWidget(
      MaterialApp(
        home: TutorHomeScreen(service: service, gateway: tutor),
      ),
    );
    await settle(
      tester,
      until: find.byKey(const ValueKey('tutor-message-input')),
    );

    // The chat is the screen. The Learning Room and Practice Mode are not
    // offered: their lessons are the Tutor's reference only.
    expect(find.byKey(const ValueKey('tutor-message-input')), findsOneWidget);
    expect(find.byKey(const ValueKey('tutor-learning-room')), findsNothing);
    expect(find.byKey(const ValueKey('tutor-practice')), findsNothing);
    expect(find.byKey(const ValueKey('tutor-recommendation')), findsNothing);
    expect(find.byKey(const ValueKey('tutor-resume')), findsNothing);
    expect(find.byKey(const ValueKey('tutor-ask')), findsNothing);
    expect(find.byKey(const ValueKey('tutor-progress')), findsNothing);
    // The Tutor opens directly: no learner-facing classroom entry.
    expect(find.byKey(const ValueKey('tutor-enter-classroom')), findsNothing);
    expect(find.textContaining('Enter the Classroom'), findsNothing);
    // It says honestly that the AI is not available.
    expect(find.textContaining('not configured'), findsOneWidget);

    // Level and progress sit behind the menu.
    await tester.tap(find.byKey(const ValueKey('tutor-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tutor-level-progress')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tutor-progress')), findsOneWidget);
    expect(find.text('Based on your quiz and practice results: Beginner. '
        '${LearnerLevel.beginner.description}'), findsOneWidget);
  });

  testWidgets('Practice Mode checks answers offline and saves the round', (
    tester,
  ) async {
    await setUpData(tester);
    final snapshot = await load(tester);
    final lesson = snapshot.lessons.first;
    await tester.pumpWidget(
      MaterialApp(
        home: PracticeModeScreen(
          service: service,
          snapshot: snapshot,
          level: LearnerLevel.beginner,
          initialLesson: lesson,
          random: Random(7),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Question 1 of 5 · Multiple choice'), findsOneWidget);
    // No answer is marked before submitting.
    expect(find.byKey(const ValueKey('practice-feedback')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('practice-hint-button')));
    await tester.pump();
    expect(find.byKey(const ValueKey('practice-hint')), findsOneWidget);

    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byType(AnswerOptionTile).first);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('practice-submit')));
      await tester.pump();
      expect(find.byKey(const ValueKey('practice-feedback')), findsOneWidget);
      // TalkBack announces each result (live region), and it says which.
      final feedbackText = find.descendant(
        of: find.byKey(const ValueKey('practice-feedback')),
        matching: find.textContaining(RegExp(r'^(Correct!|Not quite\.)')),
      );
      expect(feedbackText, findsOneWidget);
      expect(
        tester.getSemantics(feedbackText),
        isSemantics(isLiveRegion: true),
      );
      await tester.tap(find.byKey(const ValueKey('practice-next')));
      await tester.pump();
    }
    await settle(tester, until: find.text('Saved on this device.'));

    expect(find.byKey(const ValueKey('practice-results')), findsOneWidget);
    expect(find.text('Saved on this device.'), findsOneWidget);
    final attempts = await tester.runAsync(gateway.fetchVocabularyQuizAttempts);
    expect(attempts, isNotEmpty);
    expect(
      attempts!.every((a) => a.category.startsWith(practiceCategoryPrefix)),
      isTrue,
    );
    expect(attempts.fold<int>(0, (sum, a) => sum + a.totalQuestions), 5);
  });

  testWidgets('a Learning Room lesson is taught in sections and checked', (
    tester,
  ) async {
    await setUpData(tester);
    final snapshot = await load(tester);
    final lesson = snapshot.lessons.first;
    final tutor = unconfigured();
    addTearDown(tutor.close);
    await tester.pumpWidget(
      MaterialApp(
        home: LessonSessionScreen(
          service: service,
          snapshot: snapshot,
          lesson: lesson,
          gateway: tutor,
          level: LearnerLevel.beginner,
          tutorUnavailable: tutor.configurationMessage,
          random: Random(3),
        ),
      ),
    );
    await settle(tester);

    expect(find.text('Step 1 of 6: Introduction'), findsOneWidget);
    expect(find.text('In this lesson you will:'), findsOneWidget);
    // Without the AI the lesson still works, and says why the Tutor is off.
    expect(find.byKey(const ValueKey('lesson-tutor-unavailable')), findsOneWidget);
    expect(find.textContaining('not configured'), findsOneWidget);

    // Opening the lesson records it for "resume".
    final module = await tester.runAsync(
      () => gateway.fetchModule(lesson.moduleId),
    );
    expect(module!.lastLessonIndex, lesson.lessonIndex);

    await tester.tap(find.byKey(const ValueKey('lesson-next')));
    await tester.pump();
    expect(find.text('Step 2 of 6: Explanation'), findsOneWidget);
    expect(find.text(lesson.entries.first.subanen.trim()), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('lesson-next')));
    await tester.tap(find.byKey(const ValueKey('lesson-next')));
    await tester.pump();
    expect(find.byKey(const ValueKey('guided-practice')), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('guided-practice')),
        matching: find.byType(AnswerOptionTile),
      ).first,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('guided-check')));
    await tester.pump();
    expect(find.text('Another question'), findsOneWidget);
    // TalkBack announces the result (live region), and it says which.
    final guidedFeedback = find.byKey(const ValueKey('learning-room-feedback'));
    expect(
      tester.getSemantics(guidedFeedback),
      isSemantics(isLiveRegion: true),
    );
    expect(
      find.descendant(
        of: guidedFeedback,
        matching: find.textContaining(RegExp(r'^(Correct!|Not quite\.)')),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('lesson-next')));
    await tester.tap(find.byKey(const ValueKey('lesson-next')));
    await tester.pump();
    expect(find.text('Step 6 of 6: Comprehension check'), findsOneWidget);

    final quiz = lesson.lesson.quiz;
    for (var q = 0; q < quiz.length; q++) {
      final option = find.descendant(
        of: find.byKey(ValueKey('check-question-$q')),
        matching: find.byType(AnswerOptionTile),
      );
      await tester.ensureVisible(option.first);
      await tester.tap(option.first);
      await tester.pump();
    }
    await tester.ensureVisible(find.byKey(const ValueKey('check-submit')));
    await tester.tap(find.byKey(const ValueKey('check-submit')));
    await settle(tester, until: find.byKey(const ValueKey('lesson-complete')));

    expect(find.byKey(const ValueKey('lesson-complete')), findsOneWidget);
    expect(find.textContaining('You got '), findsOneWidget);
    expect(find.textContaining('Recommended next:'), findsOneWidget);
    final attempts = await tester.runAsync(
      () => gateway.fetchLessonQuizAttempts(lesson.moduleId, lesson.lessonIndex),
    );
    expect(attempts, hasLength(1));
  });

  testWidgets('a lesson reopens at its saved step and saves each step', (
    tester,
  ) async {
    await setUpData(tester);
    final lesson = (await load(tester)).lessons.first;
    await tester.runAsync(() => service.savePosition(lesson, 2, {0, 1}));
    final snapshot = await load(tester);
    final tutor = unconfigured();
    addTearDown(tutor.close);
    await tester.pumpWidget(
      MaterialApp(
        home: LearningRoomScreen(
          service: service,
          snapshot: snapshot,
          gateway: tutor,
          level: snapshot.level,
          tutorUnavailable: tutor.configurationMessage,
          initialLesson: snapshot.resume!.lesson,
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Step 3 of 6: Examples'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('lesson-next')));
    await settle(tester);
    final state = await tester.runAsync(gateway.readTutorState);
    expect(state!.positionOf(lesson.key)!.section, 3);
    expect(state.positionOf(lesson.key)!.reached, {0, 1, 2, 3});
    expect(state.currentLessonKey, lesson.key);
  });

  testWidgets('home keeps the saved lesson and level without a Continue card', (
    tester,
  ) async {
    await setUpData(tester);
    final lesson = (await load(tester)).lessons.first;
    await tester.runAsync(() async {
      await service.savePosition(lesson, 4, {0, 1, 2, 3});
      await service.saveLevel(LearnerLevel.intermediate);
    });
    final tutor = unconfigured();
    addTearDown(tutor.close);
    await tester.pumpWidget(
      MaterialApp(
        home: TutorHomeScreen(service: service, gateway: tutor),
      ),
    );
    await settle(
      tester,
      until: find.byKey(const ValueKey('tutor-message-input')),
    );
    expect(find.byKey(const ValueKey('tutor-resume')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tutor-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tutor-level-progress')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('You chose Intermediate. Your results suggest Beginner.'),
      findsOneWidget,
    );

    // Picking the suggested level again goes back to following results.
    await tester.ensureVisible(find.text('Beginner'));
    await tester.tap(find.text('Beginner'));
    await settle(tester);
    final state = await tester.runAsync(gateway.readTutorState);
    expect(state!.chosenLevel, isNull);
    expect(state.currentLessonKey, lesson.key);
  });

  testWidgets('the Learning Room Tutor teaches a section with the lesson words', (
    tester,
  ) async {
    await setUpData(tester);
    final snapshot = await load(tester);
    final lesson = snapshot.lessons.first;
    final bodies = <Map<String, dynamic>>[];
    final tutor = OllamaTutorGateway(
      apiBaseUrl: 'http://127.0.0.1:8000',
      idTokenProvider: () async => 'token',
      client: MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({'response': 'Welcome to the lesson.', 'language': 'English'}),
          200,
        );
      }),
    );
    addTearDown(tutor.close);
    await tester.pumpWidget(
      MaterialApp(
        home: LessonSessionScreen(
          service: service,
          snapshot: snapshot,
          lesson: lesson,
          gateway: tutor,
          level: LearnerLevel.intermediate,
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('lesson-teach')));
    await settle(tester, until: find.text('Welcome to the lesson.'));

    expect(find.text('Welcome to the lesson.'), findsOneWidget);
    final body = bodies.single;
    expect(body['lesson'], {'title': lesson.title, 'step': 'introduction'});
    expect(body['level'], 'intermediate');
    expect(body['language'], 'English');
    final context = (body['context'] as List).cast<Map<String, dynamic>>();
    expect(context, isNotEmpty);
    expect(
      context.map((c) => c['subanen']),
      contains(lesson.entries.first.subanen.trim()),
    );

    // Follow-up questions keep the conversation and the lesson words.
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('lesson-question-input')),
        matching: find.byType(TextField),
      ),
      'Why?',
    );
    await tester.tap(find.byKey(const ValueKey('lesson-question-send')));
    await settle(tester);
    expect(bodies.last['messages'], hasLength(3));
    expect(bodies.last['lesson']['step'], 'question');
    expect((bodies.last['context'] as List), isNotEmpty);
  });

  group('Ask Your Tutor', () {
    Future<void> ask(WidgetTester tester, String text) async {
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('tutor-message-input')),
          matching: find.byType(TextField),
        ),
        text,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tutor-send')));
      await tester.pump();
    }

    testWidgets('a greeting is sent without dictionary words', (tester) async {
      final lookups = <String>[];
      final bodies = <Map<String, dynamic>>[];
      final tutor = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(jsonEncode({'response': 'Good morning to you!'}), 200);
        }),
      );
      addTearDown(tutor.close);
      await tester.pumpWidget(
        MaterialApp(
          home: TutorScreen(
            gateway: tutor,
            level: LearnerLevel.beginner,
            vocabularyLookup: (question) async {
              lookups.add(question);
              return const [];
            },
          ),
        ),
      );

      await ask(tester, 'Good morning!');
      await tester.pumpAndSettle();
      expect(lookups, isEmpty);
      expect(bodies.single.containsKey('context'), isFalse);
      expect(bodies.single['level'], 'beginner');
      expect(find.text('Good morning to you!'), findsOneWidget);
    });

    testWidgets('a cut-off reply offers to continue in the same language', (
      tester,
    ) async {
      final bodies = <Map<String, dynamic>>[];
      final tutor = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'response': 'Ang flashcard usa ka kard…',
                'language': 'Cebuano',
                'truncated': bodies.length == 1,
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      addTearDown(tutor.close);
      await tester.pumpWidget(
        MaterialApp(home: TutorScreen(gateway: tutor)),
      );

      await ask(tester, 'Unsa ang flashcard?');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tutor-continue')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tutor-continue')));
      await tester.pumpAndSettle();
      final last = (bodies.last['messages'] as List).last as Map;
      expect(last['content'], 'Palihug padayon sa imong tubag.');
      expect(find.byKey(const ValueKey('tutor-continue')), findsNothing);
    });

    testWidgets('Stop ends a streaming reply without an error', (tester) async {
      final events = StreamController<List<int>>();
      final tutor = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient.streaming(
          (request, body) async => request.url.path == '/ai/prepare'
              // The screen's readiness check; the reply stream stays unread.
              ? http.StreamedResponse(
                  Stream.value(utf8.encode(jsonEncode({'state': 'ready'}))),
                  200,
                )
              : http.StreamedResponse(
                  events.stream,
                  200,
                  headers: {'content-type': 'application/x-ndjson'},
                ),
        ),
      );
      addTearDown(tutor.close);
      addTearDown(events.close);
      await tester.pumpWidget(
        MaterialApp(home: TutorScreen(gateway: tutor)),
      );

      await ask(tester, 'Tell me a long story about greetings');
      events.add(utf8.encode('${jsonEncode({'type': 'delta', 'text': 'Once'})}\n'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Once'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('tutor-stop')));
      await tester.pumpAndSettle();
      expect(find.text('You stopped this reply.'), findsOneWidget);
      expect(find.byKey(const ValueKey('tutor-retry')), findsNothing);
      expect(find.byKey(const ValueKey('tutor-stop')), findsNothing);
      // The next question can be asked straight away.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('tutor-message-input')),
          matching: find.byType(TextField),
        ),
        'Next question',
      );
      await tester.pump();
      final send = tester.widget<IconButton>(
        find.byKey(const ValueKey('tutor-send')),
      );
      expect(send.onPressed, isNotNull);
    });
  });
}
