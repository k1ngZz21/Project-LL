import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/auth/auth_models.dart';
import 'package:learnlite/features/tutor/learning_engine.dart';
import 'package:learnlite/features/tutor/tutor_conversation.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_knowledge.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';

/// The AI Tutor answers from the learner's own lessons without the learner
/// opening them: matching lessons are found on the device and sent with the
/// question, and the reply says what it was based on.
TutorLessonRef _lesson(
  String title, {
  String content = '',
  String module = 'Everyday words',
  List<String> keywords = const [],
  String? phrase,
  String? culturalNote,
  int index = 0,
}) => TutorLessonRef(
  moduleId: 1,
  moduleTitle: module,
  lesson: ModuleLesson(
    index: index,
    title: title,
    content: content,
    completed: false,
    keywords: keywords,
    phrase: phrase,
    culturalNote: culturalNote,
  ),
  entries: const [],
);

final _greetings = _lesson(
  'Greetings 1',
  content:
      'Topic: "Greetings", in the Everyday words module. In this lesson '
      'you will learn 3 Subanen words for: good morning, good night. '
      'Source: LearnLite workbook. These words are pending review.',
  keywords: ['good morning', 'good night'],
);
final _elders = _lesson(
  'Respect for elders',
  content: 'Greet elders first and call them by their title.',
  module: 'Culture',
  culturalNote: 'Elders are greeted before anyone else.',
  index: 1,
);
final _numbers = _lesson(
  'Counting to ten',
  content: 'Numbers help you count things at the market.',
  keywords: ['one', 'two', 'three'],
  index: 2,
);

void main() {
  group('TutorKnowledgeIndex', () {
    final index = TutorKnowledgeIndex([_greetings, _elders, _numbers]);

    test('finds the lessons a question is about, best first', () {
      final passages = index.passagesFor('How do I greet elders?');
      expect(passages.map((p) => p.title), ['Respect for elders']);
      expect(passages.single.source, TutorPassageSource.lesson);
      expect(passages.single.text, contains('Cultural note: Elders'));

      expect(index.passagesFor('What is good morning?').map((p) => p.title), [
        'Greetings 1',
      ]);
    });

    test('an unrelated question finds nothing', () {
      expect(index.passagesFor('Explain photosynthesis.'), isEmpty);
      expect(index.passagesFor('What is it?'), isEmpty); // only stop words
      expect(index.passagesFor(''), isEmpty);
    });

    test('one word found only in a lesson text is too weak a match', () {
      // "market" appears once in the counting lesson's text only.
      expect(index.passagesFor('Tell me about the market'), isEmpty);
    });

    test('workbook lessons are marked pending review', () {
      expect(
        index.passagesFor('good morning').single.source,
        TutorPassageSource.workbook,
      );
    });

    test('at most three passages, each short, with no double quotes', () {
      final many = TutorKnowledgeIndex([
        for (var i = 0; i < 6; i++)
          _lesson(
            'Greetings part $i',
            content:
                'Greetings "said" well. ${'Practise greetings daily. ' * 60}',
            index: i,
          ),
      ]);
      final passages = many.passagesFor('greetings');
      expect(passages, hasLength(tutorMaxPassages));
      for (final passage in passages) {
        expect(
          passage.text.length,
          lessThanOrEqualTo(tutorPassageTextLength + 1),
        );
        expect(passage.text, isNot(contains('"')));
        expect(passage.title.length, lessThanOrEqualTo(80));
      }
    });

    test('empty or damaged lessons are skipped, never thrown', () {
      final damaged = TutorKnowledgeIndex([
        _lesson('', content: 'No title here about greetings.'),
        _lesson('Greetings with no text'),
        _lesson('   ', content: '   '),
      ]);
      expect(damaged.isEmpty, isTrue);
      expect(damaged.passagesFor('greetings'), isEmpty);
      expect(TutorKnowledgeIndex.empty.passagesFor('greetings'), isEmpty);
    });
  });

  test('"I don\'t understand" is recognised in all three languages', () {
    for (final text in [
      "I don't understand",
      'I do not get it',
      'This is confusing',
      'hindi ko gets',
      'Wala ko kasabot',
      'what do you mean?',
    ]) {
      expect(isTutorConfused(text), isTrue, reason: text);
    }
    for (final text in ['I understand now', 'Explain greetings', 'thanks']) {
      expect(isTutorConfused(text), isFalse, reason: text);
    }
  });

  group('Ask Your Tutor uses the lessons automatically', () {
    late List<Map<String, dynamic>> bodies;
    late String reply;

    OllamaTutorGateway gateway({bool online = true}) => OllamaTutorGateway(
      apiBaseUrl: 'http://127.0.0.1:8000',
      idTokenProvider: () async => 'token',
      client: MockClient((request) async {
        if (request.url.path == '/ai/prepare') {
          return http.Response(
            jsonEncode({'state': online ? 'ready' : 'unavailable'}),
            200,
          );
        }
        if (request.url.path == '/ai/chat/stream') {
          return http.Response('', 404);
        }
        if (!online) {
          throw http.ClientException('Connection refused', request.url);
        }
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({'response': reply}), 200);
      }),
    );

    setUp(() {
      bodies = [];
      reply = 'Greet elders first.';
    });

    Future<void> open(WidgetTester tester, OllamaTutorGateway tutor) async {
      addTearDown(tutor.close);
      await tester.pumpWidget(
        MaterialApp(
          home: TutorScreen(
            gateway: tutor,
            lessons: [_greetings, _elders, _numbers],
          ),
        ),
      );
      await tester.pump();
    }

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
      await tester.pumpAndSettle();
    }

    List<String> sentTitles(Map<String, dynamic> body) => [
      for (final passage in (body['passages'] as List? ?? const []))
        (passage as Map)['title'] as String,
    ];

    testWidgets('a matching lesson is sent and named under the reply', (
      tester,
    ) async {
      await open(tester, gateway());
      await ask(tester, 'How do I greet elders?');

      expect(sentTitles(bodies.single), ['Respect for elders']);
      expect(
        (bodies.single['passages'] as List).single,
        containsPair('source', 'lesson'),
      );
      expect(find.text('Greet elders first.'), findsOneWidget);
      expect(
        find.text('From your lessons: Respect for elders'),
        findsOneWidget,
      );
      // No screen to open, no button to press.
      expect(find.textContaining('Classroom'), findsNothing);
    });

    testWidgets('an unrelated question is labelled a general explanation', (
      tester,
    ) async {
      reply = 'Plants make food from sunlight.';
      await open(tester, gateway());
      await ask(tester, 'Explain photosynthesis.');

      expect(bodies.single.containsKey('passages'), isFalse);
      expect(
        find.text('General explanation, not from your LearnLite lessons.'),
        findsOneWidget,
      );
    });

    testWidgets('follow-ups and "I don\'t understand" keep the lesson', (
      tester,
    ) async {
      await open(tester, gateway());
      await ask(tester, 'How do I greet elders?');
      await ask(tester, 'Give me an example');
      await ask(tester, "I don't understand");

      expect(bodies, hasLength(3));
      for (final body in bodies) {
        expect(sentTitles(body), ['Respect for elders']);
      }
      // Multi-turn: the earlier turns go with the question.
      expect((bodies.last['messages'] as List), hasLength(5));
    });

    testWidgets('a new topic does not drag the old lesson along', (
      tester,
    ) async {
      await open(tester, gateway());
      await ask(tester, 'How do I greet elders?');
      await ask(tester, 'How do I count to ten at the market?');
      expect(sentTitles(bodies.last), ['Counting to ten']);
    });

    testWidgets('small talk sends no lessons and no source line', (
      tester,
    ) async {
      reply = 'Hello! Ask me about a lesson.';
      await open(tester, gateway());
      await ask(tester, 'Good morning!');

      expect(bodies.single.containsKey('passages'), isFalse);
      expect(find.textContaining('From your lessons'), findsNothing);
      expect(find.textContaining('General explanation'), findsNothing);
    });

    testWidgets('a new conversation forgets the last lesson', (tester) async {
      await open(tester, gateway());
      await ask(tester, 'How do I greet elders?');
      await tester.tap(find.byKey(const ValueKey('tutor-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New conversation'));
      await tester.pumpAndSettle();
      await ask(tester, 'Give me an example');
      expect(bodies.last.containsKey('passages'), isFalse);
    });

    testWidgets('with the AI unavailable, no answer is pretended', (
      tester,
    ) async {
      await open(tester, gateway(online: false));
      expect(find.byKey(const ValueKey('tutor-service-retry')), findsOneWidget);
      await ask(tester, 'How do I greet elders?');

      expect(bodies, isEmpty);
      expect(find.text('Greet elders first.'), findsNothing);
      expect(find.textContaining('From your lessons'), findsNothing);
      expect(find.byKey(const ValueKey('tutor-retry')), findsOneWidget);
    });
  });

  test('passages go to the Tutor in the request, at most three', () async {
    late Map<String, dynamic> body;
    final tutor = OllamaTutorGateway(
      apiBaseUrl: 'http://127.0.0.1:8000',
      idTokenProvider: () async => 'token',
      client: MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'response': 'OK'}), 200);
      }),
    );
    addTearDown(tutor.close);
    const passage = TutorPassage(
      title: 'Greetings 1',
      text: 'Text.',
      source: TutorPassageSource.workbook,
    );
    await tutor.sendMessages(
      const [TutorMessage(role: TutorMessageRole.user, content: 'Hi there?')],
      passages: [for (var i = 0; i < 5; i++) passage.toJson()],
    );
    expect(body['passages'], hasLength(3));
    expect((body['passages'] as List).first, {
      'title': 'Greetings 1',
      'text': 'Text.',
      'source': 'workbook',
    });
  });
}
