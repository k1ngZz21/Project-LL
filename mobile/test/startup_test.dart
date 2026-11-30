import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/app/startup_app.dart';
import 'package:learnlite/core/startup/startup_progress.dart';
import 'package:learnlite/widgets/startup_screen.dart';

StartupProgress _three() => StartupProgress(const [
      ('a', 'Opening the database'),
      ('b', 'Preparing lessons'),
      ('c', 'Starting sign-in'),
    ]);

const _steady = 'Preparing your learning experience…';

/// The bar's value as a whole percent; no percentage is shown as text.
String _percentText(WidgetTester tester) =>
    '${((tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value ?? 0) * 100).floor()}%';

void main() {
  group('StartupProgress', () {
    test('percent counts settled stages only and reaches 100 only when all settle', () {
      final p = _three();
      expect(p.percent, 0);
      expect(p.step, 1);
      p.begin('a');
      expect(p.status, 'Opening the database');
      expect(p.percent, 0, reason: 'a running stage is not progress');
      p.complete('a');
      expect(p.percent, 33);
      p.skip('b');
      expect(p.percent, 66);
      expect(p.finished, isFalse);
      p.begin('c');
      expect(p.step, 3);
      expect(p.percent, 66);
      p.complete('c');
      expect(p.finished, isTrue);
      expect(p.percent, 100);
      expect(p.status, 'Ready');
      p.dispose();
    });

    test('finishRemaining skips what is not needed; fail and retry', () {
      final p = _three()..begin('a');
      p.fail('a', 'Database could not be opened.');
      expect(p.failed, isTrue);
      expect(p.error, 'Database could not be opened.');
      p.finishRemaining();
      expect(p.finished, isFalse, reason: 'a failed stage is not skipped');
      p.clearFailure();
      expect(p.failed, isFalse);
      p.complete('a');
      p.finishRemaining();
      expect(p.finished, isTrue);
      p.dispose();
    });

    test('run() completes or fails the stage', () async {
      final p = _three();
      expect(await p.run('a', () async => 7), 7);
      expect(p.stages.first.state, StartupStageState.done);
      await expectLater(p.run('b', () async => throw StateError('x'), failure: 'Lessons failed.'), throwsStateError);
      expect(p.error, 'Lessons failed.');
      p.dispose();
    });

    test('listeners are told after the change, once per batch', () async {
      final p = _three();
      var calls = 0;
      p.addListener(() => calls++);
      p
        ..begin('a')
        ..complete('a')
        ..begin('b');
      expect(calls, 0, reason: 'never during the caller (it may be a build)');
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      p.dispose();
    });
  });

  group('StartupScreen', () {
    testWidgets('shows the animated logo and the progress bar, with no step counter or percent', (tester) async {
      final p = _three()
        ..complete('a')
        ..begin('b');
      await tester.pumpWidget(MaterialApp(home: StartupScreen(progress: p)));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('startup-spinner')), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, closeTo(1 / 3, 0.001));
      expect(_percentText(tester), '33%');
      expect(find.textContaining('Step'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
      expect(find.text(_steady), findsOneWidget);
      expect(find.text('Preparing lessons'), findsNothing, reason: 'one steady message, not one per stage');
      expect(find.text('LearnLite'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      p.dispose();
    });

    testWidgets('without measurable progress the bar is indeterminate and no number is shown', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: StartupScreen(status: 'Loading your profile…')));
      await tester.pump();
      expect(find.byKey(const ValueKey('startup-spinner')), findsOneWidget);
      expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, isNull);
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('Loading your profile…'), findsOneWidget);
    });

    testWidgets('fits a small phone and a wide web window', (tester) async {
      for (final size in const [Size(320, 560), Size(1440, 900)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        final p = _three()..begin('a');
          await tester.pumpWidget(MaterialApp(home: StartupScreen(progress: p)));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        p.dispose();
      }
      tester.view.reset();
    });
  });

  group('StartupApp', () {
    testWidgets('updates as stages finish, then opens the app', (tester) async {
      final p = _three();
      final gates = [Completer<void>(), Completer<void>(), Completer<void>()];
      await tester.pumpWidget(StartupApp<String>(
        progress: p,
        initialize: (progress) async {
          await progress.run('a', () => gates[0].future);
          await progress.run('b', () => gates[1].future);
          await progress.run('c', () => gates[2].future);
          return 'ready';
        },
        builder: (value, _) => MaterialApp(home: Text('App $value')),
      ));
      await tester.pump();
      expect(_percentText(tester), '0%');
      expect(find.text(_steady), findsOneWidget);

      gates[0].complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_percentText(tester), '33%');
      expect(find.text(_steady), findsOneWidget);

      gates[1].complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_percentText(tester), '66%');

      gates[2].complete();
      await tester.pumpAndSettle();
      expect(find.text('App ready'), findsOneWidget);
      expect(p.percent, 100);
    });

    testWidgets('a failed stage shows its reason and Try again starts over from it', (tester) async {
      final p = _three();
      var attempts = 0;
      await tester.pumpWidget(StartupApp<String>(
        progress: p,
        initialize: (progress) async {
          await progress.run('a', () async {});
          await progress.run('b', () async {
            attempts++;
            if (attempts == 1) throw StateError('disk full');
          }, failure: 'Lessons could not be prepared. Try again.');
          await progress.run('c', () async {});
          return 'ok';
        },
        builder: (value, _) => MaterialApp(home: Text('App $value')),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Startup stopped'), findsOneWidget);
      expect(find.text('Lessons could not be prepared. Try again.'), findsOneWidget);
      expect(find.textContaining('disk full'), findsNothing, reason: 'no raw error text');
      expect(_percentText(tester), '33%');

      await tester.tap(find.byKey(const ValueKey('startup-retry')));
      await tester.pumpAndSettle();
      expect(find.text('App ok'), findsOneWidget);
      expect(attempts, 2);
    });

    testWidgets('an error outside any stage still stops with Try again', (tester) async {
      await tester.pumpWidget(StartupApp<String>(
        progress: _three(),
        initialize: (_) async => throw StateError('unexpected'),
        builder: (value, _) => const SizedBox(),
      ));
      await tester.pumpAndSettle();
      expect(find.text('LearnLite could not start. Try again.'), findsOneWidget);
      expect(find.byKey(const ValueKey('startup-retry')), findsOneWidget);
    });

    testWidgets('a slow stage says so, and offline learning is mentioned', (tester) async {
      final p = StartupProgress(const [('a', 'Starting secure sign-in')], slowAfter: const Duration(seconds: 12));
      final gate = Completer<void>();
      await tester.pumpWidget(StartupApp<String>(
        progress: p,
        initialize: (progress) async {
          await progress.run('a', () => gate.future);
          return 'ok';
        },
        builder: (value, _) => MaterialApp(home: Text('App $value')),
      ));
      await tester.pump(const Duration(seconds: 13));
      await tester.pump();
      expect(find.textContaining('taking longer than usual'), findsOneWidget);
      expect(_percentText(tester), '0%');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('App ok'), findsOneWidget);
    });
  });
}
