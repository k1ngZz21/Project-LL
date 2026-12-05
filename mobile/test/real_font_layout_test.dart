import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/app/app_navigation.dart';
import 'package:learnlite/app/app_theme.dart';
import 'package:learnlite/features/auth/registration_screen.dart';

/// Layout checks that need the app's real typeface. By default tests draw
/// every glyph as a 1 em box, which says nothing about where Noto Sans wraps.
Future<void> _loadNotoSans() async {
  final loader = FontLoader(AppTheme.fontFamily)
    ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
  await loader.load();
}

/// The number of lines [text] was laid out on.
int _lineCount(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(text);
  final length = paragraph.text.toPlainText().length;
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: length),
  );
  return boxes.map((box) => box.top.round()).toSet().length;
}

void _setScreen(WidgetTester tester, double width, double scale) {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  setUpAll(_loadNotoSans);

  // A 320 px phone at 200% text broke "Progress" into "Progres" / "s".
  const labels = ['Home', 'Lessons', 'Quiz', 'Progress', 'Profile'];
  for (final width in [320.0, 360.0, 390.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('tab labels stay on one line at ${width.toInt()} px, '
          'text ×$scale', (tester) async {
        _setScreen(tester, width, scale);
        for (final selected in AppDestination.values) {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              home: Scaffold(
                bottomNavigationBar: LearnLiteNavigationBar(
                  destination: selected,
                  onDestinationSelected: (_) {},
                ),
              ),
            ),
          );
          for (final label in labels) {
            expect(
              _lineCount(tester, find.text(label)),
              1,
              reason: '"$label" with ${selected.name} selected',
            );
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('tab labels still grow with the system text size', (
    tester,
  ) async {
    _setScreen(tester, 390, 2.0);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          bottomNavigationBar: LearnLiteNavigationBar(
            destination: AppDestination.home,
            onDestinationSelected: (_) {},
          ),
        ),
      ),
    );
    final scaler = MediaQuery.textScalerOf(tester.element(find.text('Home')));
    expect(scaler.scale(10), greaterThan(12));
  });

  // The username hint ended "…you log in with …": the part that matters was
  // cut off on an ordinary phone.
  for (final (width, scale) in const [
    (320.0, 1.0),
    (360.0, 1.0),
    (390.0, 1.0),
    (320.0, 2.0),
  ]) {
    testWidgets('the whole username hint shows at ${width.toInt()} px, '
        'text ×$scale', (tester) async {
      _setScreen(tester, width, scale);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const RegistrationScreen()),
      );
      await tester.pump();
      final hint = find.textContaining('or with your email anywhere');
      expect(hint, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(hint).didExceedMaxLines,
        isFalse,
      );
    });
  }
}
