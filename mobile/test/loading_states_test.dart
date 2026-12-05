import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnlite/core/server_content_sync.dart';
import 'package:learnlite/features/content/content_gateway.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';
import 'package:learnlite/features/content/local_vocabulary_screen.dart';
import 'package:learnlite/features/tutor/tutor_gateway.dart';
import 'package:learnlite/features/tutor/tutor_screen.dart';
import 'package:learnlite/widgets/async_states.dart';
import 'package:learnlite/widgets/loading_indicator.dart';
import 'package:learnlite/widgets/skeleton.dart';
import 'package:sqflite/sqflite.dart';

Widget _app(Widget child, {bool reduceMotion = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: child),
  ),
);

double _opacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.descendant(
        of: find.byType(Skeleton),
        matching: find.byType(AnimatedOpacity),
      ),
    )
    .opacity;

void main() {
  group('Skeleton', () {
    testWidgets('stays invisible for fast work, then shows', (tester) async {
      await tester.pumpWidget(_app(const LoadingCard(height: 120)));
      expect(_opacity(tester), 0);
      expect(find.byType(ShaderMask), findsNothing);

      await tester.pump(const Duration(milliseconds: 160));
      expect(_opacity(tester), 1);
      expect(find.byType(ShaderMask), findsOneWidget);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    });

    testWidgets('keeps the content height so the layout does not jump', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const LoadingCard(height: 150)));
      expect(tester.getSize(find.byType(SkeletonCard)).height, 150);
    });

    testWidgets('reduced motion: no shimmer and no fade', (tester) async {
      await tester.pumpWidget(_app(const LoadingCard(), reduceMotion: true));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(ShaderMask), findsNothing);
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).duration,
        Duration.zero,
      );
    });

    testWidgets('a fast local read never shows the placeholder', (
      tester,
    ) async {
      final future = Future.value('Ready');
      await tester.pumpWidget(
        _app(
          FutureBuilder<String>(
            future: future,
            builder: (context, snapshot) =>
                snapshot.hasData ? Text(snapshot.data!) : const LoadingCard(),
          ),
        ),
      );
      // First frame is the invisible placeholder, the next is the content.
      await tester.pump();
      expect(find.text('Ready'), findsOneWidget);
      expect(find.byType(Skeleton), findsNothing);
    });

    testWidgets('small cards fit their lines without overflow', (tester) async {
      for (final height in [56.0, 72.0, 88.0, 230.0]) {
        await tester.pumpWidget(_app(SkeletonCard(height: height)));
        expect(tester.takeException(), isNull, reason: 'height $height');
      }
    });
  });

  group('LoadingSwitcher', () {
    testWidgets('fades from skeleton to content', (tester) async {
      Widget build(bool loading) => _app(
        LoadingSwitcher(
          isLoading: loading,
          placeholder: const SkeletonList(count: 1),
          child: const Text('Loaded'),
        ),
      );
      await tester.pumpWidget(build(true));
      expect(find.byType(SkeletonList), findsOneWidget);
      await tester.pumpWidget(build(false));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Loaded'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(SkeletonList), findsNothing);
    });
  });

  group('TaskProgress', () {
    testWidgets('measured progress shows its real percentage', (tester) async {
      await tester.pumpWidget(
        _app(
          const TaskProgress(
            label: 'Downloading lesson files',
            value: 0.5,
            detail: '1 of 2 files',
          ),
        ),
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 0.5);
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('1 of 2 files'), findsOneWidget);
    });

    testWidgets('unknown total is indeterminate with no percentage', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const TaskProgress(label: 'Checking the classroom server')),
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, isNull);
      expect(find.textContaining('%'), findsNothing);
    });

    test('sync progress is measured only while files download', () {
      const checking = ContentSyncProgress(ContentSyncStage.checking);
      const none = ContentSyncProgress(ContentSyncStage.downloading);
      const some = ContentSyncProgress(
        ContentSyncStage.downloading,
        done: 1,
        total: 4,
      );
      expect(checking.fraction, isNull);
      expect(none.fraction, isNull);
      expect(some.fraction, 0.25);
      expect(some.detail, '1 of 4 files');
    });
  });

  group('Error and offline states', () {
    testWidgets('retry calls back', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        _app(ErrorState(message: 'Could not load.', onRetry: () => retried++)),
      );
      await tester.tap(find.byKey(const ValueKey('error-state-retry')));
      expect(retried, 1);
    });

    testWidgets('no retry button without a retry action', (tester) async {
      await tester.pumpWidget(_app(const ErrorState(message: 'Gone.')));
      expect(find.byKey(const ValueKey('error-state-retry')), findsNothing);
    });

    testWidgets('offline says local learning still works', (tester) async {
      await tester.pumpWidget(_app(const OfflineState()));
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.textContaining('still work on this device'), findsOneWidget);
    });
  });

  group('Optimistic vocabulary updates', () {
    Future<void> pump(WidgetTester tester, _SlowGateway gateway) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LocalVocabularyScreen(gateway: gateway)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the change before the write finishes', (tester) async {
      final gateway = _SlowGateway();
      await pump(tester, gateway);

      await tester.tap(find.byTooltip('Save word').first);
      await tester.pump();
      // Still writing, but the word already shows as saved.
      expect(gateway.pending, isNotNull);
      expect(find.byTooltip('Remove saved word'), findsOneWidget);

      gateway.pending!.complete();
      await tester.pumpAndSettle();
      expect(gateway.bookmarked, {1});
      expect(find.byTooltip('Remove saved word'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('rolls back and explains when the write fails', (tester) async {
      final gateway = _SlowGateway();
      await pump(tester, gateway);

      await tester.tap(find.byTooltip('Save word').first);
      await tester.pump();
      expect(find.byTooltip('Remove saved word'), findsOneWidget);

      gateway.pending!.completeError(DatabaseExceptionForTest());
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove saved word'), findsNothing);
      expect(find.text('Could not save vocabulary progress.'), findsOneWidget);
      expect(gateway.bookmarked, isEmpty);
    });

    testWidgets('a second tap during a write is ignored', (tester) async {
      final gateway = _SlowGateway();
      await pump(tester, gateway);

      await tester.tap(find.byTooltip('Save word').first);
      await tester.pump();
      await tester.tap(find.byTooltip('Remove saved word').first);
      await tester.pump();
      expect(gateway.writes, 1);
      expect(find.byTooltip('Remove saved word'), findsOneWidget);

      gateway.pending!.complete();
      await tester.pumpAndSettle();
      expect(gateway.writes, 1);
    });

    testWidgets('no loading indicator for the fast local reload', (
      tester,
    ) async {
      final gateway = _SlowGateway(instant: true);
      await pump(tester, gateway);
      await tester.tap(find.byTooltip('Mark as learned').first);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byKey(const ValueKey('vocabulary-skeleton')), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Mark as not learned'), findsOneWidget);
    });

    testWidgets('a slow first load shows a list skeleton', (tester) async {
      final gateway = _SlowGateway(slowCatalog: Completer());
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: LocalVocabularyScreen(gateway: gateway)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('vocabulary-skeleton')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      gateway.slowCatalog!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('vocabulary-skeleton')), findsNothing);
      expect(find.text('3 workbook entries'), findsOneWidget);
    });
  });

  group('AI Tutor waiting and failure', () {
    Future<OllamaTutorGateway> pumpTutor(
      WidgetTester tester,
      Future<http.Response> Function(http.Request) handler,
    ) async {
      final gateway = OllamaTutorGateway(
        apiBaseUrl: 'http://127.0.0.1:8000',
        idTokenProvider: () async => 'token',
        // The screen's readiness check is answered "ready", so only the
        // chat requests reach [handler].
        client: MockClient(
          (request) async => request.url.path == '/ai/prepare'
              ? http.Response(jsonEncode({'state': 'ready'}), 200)
              : handler(request),
        ),
      );
      addTearDown(gateway.close);
      await tester.pumpWidget(
        MaterialApp(home: TutorScreen(gateway: gateway)),
      );
      return gateway;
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
      await tester.pump();
    }

    testWidgets('thinking shows locally, no fake percentage, one send', (
      tester,
    ) async {
      final reply = Completer<http.Response>();
      var requests = 0;
      await pumpTutor(tester, (_) {
        requests++;
        return reply.future;
      });
      await ask(tester, 'How do I study?');

      expect(find.text('How do I study?'), findsOneWidget);
      expect(find.text('Waiting for the local Tutor service…'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // The box stays usable for the next question; sending again is blocked:
      // while a reply is coming, Send is replaced by Stop.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('tutor-message-input')),
          matching: find.byType(TextField),
        ),
        'Second question',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('tutor-send')), findsNothing);
      expect(find.byKey(const ValueKey('tutor-stop')), findsOneWidget);
      expect(requests, 1);
      expect(find.text('Second question'), findsOneWidget); // still typed

      reply.complete(
        http.Response(jsonEncode({'response': 'Review daily.'}), 200),
      );
      await tester.pumpAndSettle();
      expect(find.text('Review daily.'), findsOneWidget);
      expect(find.text('Waiting for the local Tutor service…'), findsNothing);
    });

    testWidgets('timeout keeps the question and offers retry', (tester) async {
      var calls = 0;
      await pumpTutor(tester, (_) async {
        calls++;
        return calls == 1
            ? http.Response(
                jsonEncode({
                  'detail': 'The local AI tutor timed out. Is Ollama running?',
                }),
                503,
              )
            : http.Response(jsonEncode({'response': 'Here you go.'}), 200);
      });
      await ask(tester, 'Explain greetings');
      await tester.pumpAndSettle();

      expect(find.text('Explain greetings'), findsOneWidget);
      expect(find.textContaining('timed out'), findsOneWidget);
      expect(find.text('Waiting for the local Tutor service…'), findsNothing);
      // The send button is usable again (not stuck disabled) once the
      // learner types; it stays disabled while the box is empty.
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

      await tester.tap(find.byKey(const ValueKey('tutor-retry')));
      await tester.pumpAndSettle();
      expect(find.text('Here you go.'), findsOneWidget);
      expect(calls, 2);
    });

    testWidgets('model not installed is shown as a clear error', (
      tester,
    ) async {
      await pumpTutor(
        tester,
        (_) async => http.Response(
          jsonEncode({
            'detail':
                'The Tutor model is not installed on the classroom '
                'computer. Run: ollama pull qwen2.5:3b',
          }),
          503,
        ),
      );
      await ask(tester, 'Hello');
      await tester.pumpAndSettle();
      expect(find.textContaining('ollama pull'), findsOneWidget);
      expect(find.byKey(const ValueKey('tutor-retry')), findsOneWidget);
    });
  });
}

class DatabaseExceptionForTest implements DatabaseException {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SlowGateway implements DictionaryGateway {
  _SlowGateway({this.instant = false, this.slowCatalog});

  final bool instant;
  final Completer<void>? slowCatalog;
  final Set<int> bookmarked = {};
  final Set<int> learned = {};
  Completer<void>? pending;
  int writes = 0;

  @override
  Future<LocalVocabularyCatalog> localVocabulary() async {
    if (slowCatalog case final slow? when !slow.isCompleted) {
      await slow.future;
    }
    return LocalVocabularyCatalog(
      vocabulary: [
        for (var id = 1; id <= 3; id++)
          LocalVocabularyEntry(
            id: id,
            english: 'word $id',
            bisaya: '',
            subanen: 'subanen $id',
            module: '',
            topic: '',
            variety: '',
            alternateForms: '',
            source: 'Workbook',
            reviewStatus: 'Pending review',
            notes: '',
            sourceFile: 'Test.xlsx',
            sourceRow: id + 1,
            isLearned: learned.contains(id),
            isBookmarked: bookmarked.contains(id),
          ),
      ],
      starterList: const [],
      stillNeeded: const [],
      sourceRowCounts: const {'vocabulary': 3},
    );
  }

  @override
  Future<void> setVocabularyLearningStatus({
    required int vocabularyId,
    required bool learned,
    required bool bookmarked,
  }) async {
    writes++;
    if (!instant) {
      pending = Completer();
      await pending!.future;
    }
    (learned ? this.learned.add : this.learned.remove)(vocabularyId);
    (bookmarked ? this.bookmarked.add : this.bookmarked.remove)(vocabularyId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
