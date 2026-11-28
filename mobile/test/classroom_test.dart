import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/tutor/classroom_lessons.dart';
import 'package:learnlite/features/tutor/classroom_screen.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';

LocalVocabularyEntry entry(
  String english,
  String subanen, {
  String topic = 'Greetings',
  String module = '1 – Basic Greetings',
}) => LocalVocabularyEntry(
  english: english,
  bisaya: '',
  subanen: subanen,
  module: module,
  topic: topic,
  variety: '',
  alternateForms: '',
  source: '',
  reviewStatus: 'Pending review',
  notes: '',
  sourceFile: 'test.xlsx',
  sourceRow: 1,
);

final greetings = [
  entry('Good day', 'gempya gendao'),
  entry('Good morning', 'gempya seselem'),
  entry('Good noon', 'gempya tasondo'),
];
final family = [
  entry('Mother', 'inay', topic: 'Family'),
  entry('Father', 'amay', topic: 'Family'),
];

void main() {
  group('buildClassroomTopics', () {
    test('groups by topic, skips blanks, duplicates and tiny topics', () {
      final topics = buildClassroomTopics([
        ...greetings,
        entry('Good day', 'gempya gendao'), // duplicate
        entry('Hello', ''), // no Subanen form
        ...family,
        entry('Rice', 'bigas', topic: 'Food'), // only one word
      ]);
      expect(topics.map((t) => t.title), ['Greetings', 'Family']);
      expect(topics.first.entries, hasLength(3));
    });

    test('board shows at most 12 words', () {
      final many = [for (var i = 0; i < 20; i++) entry('w$i', 's$i')];
      expect(buildClassroomTopics(many).single.boardWords, hasLength(12));
    });
  });

  group('buildQuickCheck', () {
    test('asks a workbook word with its real meaning among the choices', () {
      final topics = buildClassroomTopics([...greetings, ...family]);
      for (var seed = 0; seed < 20; seed++) {
        final quiz = buildQuickCheck(
          topics.first,
          otherTopics: topics,
          random: Random(seed),
        )!;
        final target = greetings.firstWhere((e) => e.subanen == quiz.subanen);
        expect(quiz.answer, target.english);
        expect(quiz.choices.toSet(), hasLength(quiz.choices.length));
        expect(quiz.choices.length, inInclusiveRange(2, 4));
      }
    });

    test('borrows wrong choices from other topics when needed', () {
      final topics = buildClassroomTopics([...family, ...greetings]);
      final quiz = buildQuickCheck(
        topics.first,
        otherTopics: topics,
        random: Random(1),
      )!;
      expect(quiz.choices, hasLength(4));
    });

    test('avoids repeating the last word', () {
      final topic = buildClassroomTopics(greetings).single;
      for (var seed = 0; seed < 10; seed++) {
        final quiz = buildQuickCheck(
          topic,
          random: Random(seed),
          avoidSubanen: 'gempya seselem',
        )!;
        expect(quiz.subanen, isNot('gempya seselem'));
      }
    });
  });

  test('teach prompt follows the chosen language', () {
    expect(teachLessonPrompt('Greetings', 'English'), contains('"Greetings"'));
    expect(teachLessonPrompt('Greetings', 'Cebuano'), startsWith('Palihug'));
    expect(teachLessonPrompt('Greetings', 'Filipino'), startsWith('Pakituro'));
  });

  group('gateway classroom mode', () {
    test('sends mode, topic and language', () async {
      late Map<String, dynamic> sent;
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({'response': 'Class!', 'language': 'Cebuano'}),
            200,
          );
        }),
      );
      addTearDown(gateway.close);
      final reply = await gateway.sendMessages(
        const [TutorMessage(role: TutorMessageRole.user, content: 'Teach')],
        classroomTopic: 'Greetings "x"',
        language: 'Cebuano',
      );
      expect(sent['mode'], 'classroom');
      expect(sent['topic'], 'Greetings x');
      expect(sent['language'], 'Cebuano');
      expect(reply.language, 'Cebuano');
    });

    test('plain chat sends no classroom fields', () async {
      late Map<String, dynamic> sent;
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'response': 'Hi'}), 200);
        }),
      );
      addTearDown(gateway.close);
      await gateway.sendMessages(const [
        TutorMessage(role: TutorMessageRole.user, content: 'Hi'),
      ]);
      expect(sent.containsKey('mode'), isFalse);
      expect(sent.containsKey('language'), isFalse);
    });

    test('rejects an unknown language before any request', () async {
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((_) async => fail('no request expected')),
      );
      addTearDown(gateway.close);
      await expectLater(
        gateway.sendMessages(const [
          TutorMessage(role: TutorMessageRole.user, content: 'Hi'),
        ], language: 'Spanish'),
        throwsA(isA<TutorFailure>()),
      );
    });
  });

  group('ClassroomScreen', () {
    Future<void> pump(
      WidgetTester tester, {
      bool isGuest = false,
      OllamaTutorGateway? gateway,
    }) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: ClassroomScreen(
            isGuest: isGuest,
            loadVocabulary: () async => [...greetings, ...family],
            gateway: gateway,
            apiBaseUrl: 'http://127.0.0.1:8000',
            random: Random(3),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lobby lists workbook topics as desks', (tester) async {
      await pump(tester, isGuest: true);
      expect(find.text('Tutor Classroom'), findsOneWidget);
      expect(find.text('Greetings'), findsOneWidget);
      expect(find.text('Family'), findsOneWidget);
    });

    testWidgets('guest sees the board and can take the quick check', (
      tester,
    ) async {
      await pump(tester, isGuest: true);
      await tester.tap(find.byKey(const ValueKey('classroom-topic-0')));
      await tester.pumpAndSettle();
      expect(find.text('gempya seselem  =  Good morning'), findsOneWidget);
      expect(find.byKey(const ValueKey('classroom-teach')), findsNothing);
      expect(find.textContaining('Sign in with a verified'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('classroom-choice-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('classroom-score')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('classroom-next-question')),
        findsOneWidget,
      );
    });

    testWidgets('teacher teaches the topic with its board words', (
      tester,
    ) async {
      late Map<String, dynamic> sent;
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({'response': 'Today we learn greetings.'}),
            200,
          );
        }),
      );
      addTearDown(gateway.close);
      await pump(tester, gateway: gateway);
      await tester.tap(find.byKey(const ValueKey('classroom-topic-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('classroom-language-Filipino')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('classroom-teach')));
      await tester.pumpAndSettle();

      expect(find.text('Today we learn greetings.'), findsOneWidget);
      expect(sent['mode'], 'classroom');
      expect(sent['topic'], 'Greetings');
      expect(sent['language'], 'Filipino');
      expect((sent['context'] as List), hasLength(3));
      expect(find.text('Teach it again'), findsOneWidget);
    });

    testWidgets('a failed lesson can be retried', (tester) async {
      var calls = 0;
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          calls++;
          if (calls == 1) {
            return http.Response(
              jsonEncode({'detail': 'The local AI tutor timed out.'}),
              503,
            );
          }
          return http.Response(jsonEncode({'response': 'Back again.'}), 200);
        }),
      );
      addTearDown(gateway.close);
      await pump(tester, gateway: gateway);
      await tester.tap(find.byKey(const ValueKey('classroom-topic-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('classroom-teach')));
      await tester.pumpAndSettle();
      expect(find.text('The local AI tutor timed out.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('classroom-retry')));
      await tester.pumpAndSettle();
      expect(find.text('Back again.'), findsOneWidget);
      expect(calls, 2);
    });

    testWidgets('raise hand sends the question', (tester) async {
      late Map<String, dynamic> sent;
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        client: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'response': 'Good question!'}), 200);
        }),
      );
      addTearDown(gateway.close);
      await pump(tester, gateway: gateway);
      await tester.tap(find.byKey(const ValueKey('classroom-topic-0')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('classroom-question-input')),
          matching: find.byType(TextField),
        ),
        'When do I say good noon?',
      );
      await tester.tap(find.byKey(const ValueKey('classroom-ask')));
      await tester.pumpAndSettle();
      expect(find.text('When do I say good noon?'), findsOneWidget);
      expect(find.text('Good question!'), findsOneWidget);
      final context = (sent['context'] as List).cast<Map<String, dynamic>>();
      expect(context.first['english'], 'Good noon');
    });
  });
}
