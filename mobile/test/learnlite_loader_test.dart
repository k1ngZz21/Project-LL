import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/widgets/learnlite_loader.dart';
import 'package:lottie/lottie.dart';

/// These tests never call pumpAndSettle while the loader is on screen: the
/// animation loops for as long as the work runs, so it never settles. They
/// pump fixed amounts of time instead.
void main() {
  Widget host(Widget child, {bool reduceMotion = false}) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: Center(child: child)),
    ),
  );

  AnimationController controllerOf(WidgetTester tester) =>
      (tester.state(find.byType(LearnLiteLoader)) as dynamic).controller
          as AnimationController;

  /// Loads the composition outside the fake clock, the way a device reads
  /// the asset, so `Lottie.asset` finds it in its cache.
  Future<void> loadAnimation(WidgetTester tester) async {
    await tester.runAsync(() => AssetLottie(LearnLiteLoader.asset).load());
    await tester.pump();
  }

  double opacityOf(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.descendant(
          of: find.byType(LearnLiteLoader),
          matching: find.byType(AnimatedOpacity),
        ),
      )
      .opacity;

  test('the animation file is a small 2.4 s loop', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final data = await rootBundle.load(LearnLiteLoader.asset);
    expect(data.lengthInBytes, inInclusiveRange(8 * 1024, 20 * 1024));
    final composition = await LottieComposition.fromByteData(data);
    expect(composition.frameRate, 30);
    // Lottie counts the last frame as ending just before `op` (72).
    expect(composition.durationFrames, closeTo(72, 0.05));
    expect(composition.duration.inMilliseconds, closeTo(2400, 2));
  });

  testWidgets('stays invisible for 150 ms, then fades in', (tester) async {
    await tester.pumpWidget(host(const LearnLiteLoader(message: 'Loading')));
    expect(opacityOf(tester), 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacityOf(tester), 0);
    await tester.pump(const Duration(milliseconds: 60));
    expect(opacityOf(tester), 1);
    expect(find.text('Loading'), findsOneWidget);
  });

  testWidgets('fast work never shows or starts the animation', (tester) async {
    await loadAnimation(tester);
    await tester.pumpWidget(host(const LearnLiteLoader()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controllerOf(tester).isAnimating, isFalse);
    // The work finished: the loader is removed and nothing keeps running.
    await tester.pumpWidget(host(const Text('Done')));
    await tester.pumpAndSettle();
    expect(find.byType(LearnLiteLoader), findsNothing);
  });

  testWidgets('loops while the work runs and stops when it ends', (
    tester,
  ) async {
    await loadAnimation(tester);
    await tester.pumpWidget(host(const LearnLiteLoader(delay: Duration.zero)));
    await tester.pump();
    final controller = controllerOf(tester);
    expect(controller.duration, const Duration(milliseconds: 2400));
    expect(controller.isAnimating, isTrue);

    // Past several loop lengths it is still running (it repeats, it does
    // not stop at the end of one pass).
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 1000));
      expect(controller.isAnimating, isTrue);
    }
    // 4.0 s into a 2.4 s loop is 1.6 s into the second pass.
    expect(controller.value, closeTo(1.6 / 2.4, 0.02));

    // Removing it disposes the controller; nothing is left to settle.
    await tester.pumpWidget(host(const Text('Done')));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('reduced motion shows a still book', (tester) async {
    await loadAnimation(tester);
    await tester.pumpWidget(
      host(
        const LearnLiteLoader(delay: Duration.zero, message: 'Loading'),
        reduceMotion: true,
      ),
    );
    await tester.pump();
    final controller = controllerOf(tester);
    expect(controller.isAnimating, isFalse);
    expect(controller.value, LearnLiteLoader.stillFrame);
    expect(find.text('Loading'), findsOneWidget);
    // Nothing animates, so the screen settles.
    await tester.pumpAndSettle();
  });

  testWidgets('a missing animation falls back to a spinner', (tester) async {
    await tester.pumpWidget(
      host(
        const LearnLiteLoader(
          delay: Duration.zero,
          assetName: 'assets/animations/missing.json',
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('learnlite-loader-fallback')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('inline and full-screen forms show their message', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LearnLiteLoader.inline(
              message: LoadingMessages.tutor,
              delay: Duration.zero,
            ),
            LearnLiteLoader.fullScreen(
              message: LoadingMessages.lessons,
              progress: 0.5,
              delay: Duration.zero,
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(find.text(LoadingMessages.tutor), findsOneWidget);
    // The message is shown once by the loader and once as the bar's label.
    expect(find.text(LoadingMessages.lessons), findsNWidgets(2));
    expect(find.text('50%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without progress no percentage is invented', (tester) async {
    await tester.pumpWidget(
      host(
        const LearnLiteLoader.fullScreen(
          message: LoadingMessages.lessons,
          delay: Duration.zero,
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('%'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the overlay blocks taps and appears only after 150 ms', (
    tester,
  ) async {
    var taps = 0;
    Widget overlay(bool loading) => host(
      LearnLiteLoadingOverlay(
        isLoading: loading,
        message: LoadingMessages.openingLesson,
        child: SizedBox(
          width: 300,
          height: 300,
          child: TextButton(
            onPressed: () => taps++,
            child: const Text('Open lesson'),
          ),
        ),
      ),
    );

    await tester.pumpWidget(overlay(true));
    await tester.tap(find.text('Open lesson'), warnIfMissed: false);
    expect(taps, 0);
    final loader = find.byKey(const ValueKey('learnlite-loading-overlay'));
    expect(loader, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(LoadingMessages.openingLesson), findsOneWidget);

    await tester.pumpWidget(overlay(false));
    await tester.pumpAndSettle();
    expect(loader, findsNothing);
    await tester.tap(find.text('Open lesson'));
    expect(taps, 1);
  });
}
