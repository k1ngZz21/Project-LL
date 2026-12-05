import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';

/// The AI Tutor chat: a streamed reply appears as it is written, the final
/// checked reply replaces it, and follow-up questions keep their workbook words.
void main() {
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

  String event(Map<String, Object?> value) => '${jsonEncode(value)}\n';

  testWidgets('a streamed reply shows as it arrives, then the final reply', (
    tester,
  ) async {
    final events = StreamController<List<int>>();
    final gateway = OllamaTutorGateway(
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
    addTearDown(gateway.close);
    await tester.pumpWidget(MaterialApp(home: TutorScreen(gateway: gateway)));

    await ask(tester, 'What is a greeting?');
    expect(find.text('Waiting for the local Tutor service…'), findsOneWidget);

    events.add(utf8.encode(event({'type': 'start', 'model': 'qwen2.5:3b'})));
    events.add(utf8.encode(event({'type': 'delta', 'text': 'A greeting is'})));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('tutor-streaming-reply')), findsOneWidget);
    expect(find.text('A greeting is'), findsOneWidget);
    expect(find.text('Waiting for the local Tutor service…'), findsNothing);

    events.add(
      utf8.encode(
        event({'type': 'done', 'response': 'A greeting is a kind word.'}),
      ),
    );
    await events.close();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tutor-streaming-reply')), findsNothing);
    expect(find.text('A greeting is a kind word.'), findsOneWidget);
    expect(find.text('A greeting is'), findsNothing);
  });

  testWidgets('a follow-up question is looked up with the earlier question', (
    tester,
  ) async {
    const morning = LocalVocabularyEntry(
      id: 1,
      english: 'Good morning',
      bisaya: 'Maayong buntag',
      subanen: 'gempya seselem',
      module: 'Greetings',
      topic: 'Greetings',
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
            return question.toLowerCase().contains('morning')
                ? const [morning]
                : const [];
          },
        ),
      ),
    );

    await ask(tester, 'How do I say good morning?');
    await tester.pumpAndSettle();
    await ask(tester, 'And is it formal?');
    await tester.pumpAndSettle();

    expect(lookups, [
      'How do I say good morning?',
      'And is it formal?',
      'How do I say good morning? And is it formal?',
    ]);
    // The follow-up still sends the workbook word to the Tutor.
    expect(
      sentContext.last,
      isA<List<Object?>>().having((c) => c.length, 'length', 1),
    );
  });

  group('minimal chat layout', () {
    OllamaTutorGateway replyGateway({Completer<void>? hold}) =>
        OllamaTutorGateway(
          apiBaseUrl: 'http://127.0.0.1:8000',
          idTokenProvider: () async => 'token',
          client: MockClient((request) async {
            if (request.url.path == '/ai/prepare') {
              return http.Response(jsonEncode({'state': 'ready'}), 200);
            }
            if (request.url.path == '/ai/chat/stream') {
              return http.Response('', 404);
            }
            await hold?.future;
            return http.Response(
              jsonEncode({'response': 'A greeting is a kind word.'}),
              200,
            );
          }),
        );

    Finder field() => find.descendant(
      of: find.byKey(const ValueKey('tutor-message-input')),
      matching: find.byType(TextField),
    );

    IconButton send(WidgetTester tester) =>
        tester.widget<IconButton>(find.byKey(const ValueKey('tutor-send')));

    testWidgets('Send is disabled until the learner types', (tester) async {
      final gateway = replyGateway();
      addTearDown(gateway.close);
      await tester.pumpWidget(MaterialApp(home: TutorScreen(gateway: gateway)));
      await tester.pump();

      expect(send(tester).onPressed, isNull);
      await tester.enterText(field(), '   ');
      await tester.pump();
      expect(send(tester).onPressed, isNull);
      await tester.enterText(field(), 'Hi');
      await tester.pump();
      expect(send(tester).onPressed, isNotNull);
    });

    testWidgets('while a reply is coming, Send becomes Stop', (tester) async {
      final hold = Completer<void>();
      final gateway = replyGateway(hold: hold);
      addTearDown(gateway.close);
      await tester.pumpWidget(MaterialApp(home: TutorScreen(gateway: gateway)));
      await ask(tester, 'What is a greeting?');
      await tester.pump();

      expect(find.byKey(const ValueKey('tutor-send')), findsNothing);
      expect(find.byKey(const ValueKey('tutor-stop')), findsOneWidget);
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tutor-stop')), findsNothing);
      expect(find.text('A greeting is a kind word.'), findsOneWidget);
    });

    testWidgets('the character count shows only near the limit', (
      tester,
    ) async {
      final gateway = replyGateway();
      addTearDown(gateway.close);
      await tester.pumpWidget(MaterialApp(home: TutorScreen(gateway: gateway)));
      await tester.enterText(field(), 'a' * 100);
      await tester.pump();
      expect(find.textContaining('/ 4000'), findsNothing);
      await tester.enterText(field(), 'a' * 3700);
      await tester.pump();
      expect(find.text('3700 / 4000'), findsOneWidget);
    });

    testWidgets('suggestions show only on an empty conversation', (
      tester,
    ) async {
      final gateway = replyGateway();
      addTearDown(gateway.close);
      await tester.pumpWidget(MaterialApp(home: TutorScreen(gateway: gateway)));
      await tester.pump();
      final first = find.byKey(
        ValueKey('tutor-suggestion-${tutorSuggestedPrompts.first}'),
      );
      expect(first, findsOneWidget);
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(find.text(tutorSuggestedPrompts.first), findsOneWidget); // sent
      expect(first, findsNothing);
    });

    testWidgets('New conversation lives in the overflow menu', (tester) async {
      final gateway = replyGateway();
      addTearDown(gateway.close);
      await tester.pumpWidget(MaterialApp(home: TutorScreen(gateway: gateway)));
      await ask(tester, 'What is a greeting?');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Clear conversation'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('tutor-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Model: '), findsNothing);
      await tester.tap(find.text('New conversation'));
      await tester.pumpAndSettle();
      expect(find.text('A greeting is a kind word.'), findsNothing);
      expect(find.text('What would you like to learn?'), findsOneWidget);
    });

    for (final (width, scale) in [(320.0, 1.0), (320.0, 2.0), (390.0, 2.0)]) {
      testWidgets('fits ${width.toInt()}px at ${scale}x text', (tester) async {
        tester.view.physicalSize = Size(width, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final gateway = replyGateway();
        addTearDown(gateway.close);
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: TutorScreen(gateway: gateway, lessonTitle: 'Greetings 2'),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull); // empty state
        await ask(tester, 'What is a greeting? ' * 6);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull); // conversation
        expect(find.text('A greeting is a kind word.'), findsOneWidget);
      });
    }
  });
}
