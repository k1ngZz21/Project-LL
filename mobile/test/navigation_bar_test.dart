import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dart:ui' show Tristate;

import 'package:learnlite/app/app_colors.dart';
import 'package:learnlite/app/app_navigation.dart';
import 'package:learnlite/app/app_theme.dart';

Widget _host({
  required AppDestination destination,
  ValueChanged<AppDestination>? onSelected,
  bool disableAnimations = false,
  bool highContrast = false,
}) {
  return MaterialApp(
    theme: AppTheme.light,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          highContrast: highContrast,
        ),
        child: Scaffold(
          bottomNavigationBar: LearnLiteNavigationBar(
            destination: destination,
            onDestinationSelected: onSelected ?? (_) {},
          ),
        ),
      ),
    ),
  );
}

Color? _iconColor(WidgetTester tester, IconData icon) =>
    IconTheme.of(tester.element(find.byIcon(icon))).color;

void main() {
  testWidgets('keeps the five destinations in order', (tester) async {
    await tester.pumpWidget(_host(destination: AppDestination.home));
    final labels = tester
        .widgetList<NavigationDestination>(find.byType(NavigationDestination))
        .map((d) => d.label)
        .toList();
    expect(labels, ['Home', 'Lessons', 'Quiz', 'Progress', 'Profile']);
  });

  testWidgets('active tab uses the filled red icon, others stay gray', (
    tester,
  ) async {
    await tester.pumpWidget(_host(destination: AppDestination.quiz));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.quiz_rounded), findsOneWidget);
    expect(find.byIcon(Icons.quiz_outlined), findsNothing);
    expect(_iconColor(tester, Icons.quiz_rounded), AppColors.primary);
    expect(_iconColor(tester, Icons.home_outlined), AppColors.gray);
    expect(_iconColor(tester, Icons.insights_outlined), AppColors.gray);
  });

  testWidgets('tapping a tab reports that destination', (tester) async {
    AppDestination? picked;
    await tester.pumpWidget(
      _host(destination: AppDestination.home, onSelected: (d) => picked = d),
    );
    await tester.tap(find.text('Progress'));
    expect(picked, AppDestination.progress);
  });

  testWidgets('screen readers hear each tab label and the selected one', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_host(destination: AppDestination.learn));
    await tester.pumpAndSettle();
    for (final label in ['Home', 'Lessons', 'Quiz', 'Progress', 'Profile']) {
      expect(find.bySemanticsLabel(RegExp('^$label')), findsOneWidget);
    }
    final lessons = tester.getSemantics(
      find.bySemanticsLabel(RegExp('^Lessons')),
    );
    expect(lessons.flagsCollection.isSelected, Tristate.isTrue);
    final home = tester.getSemantics(find.bySemanticsLabel(RegExp('^Home')));
    expect(home.flagsCollection.isSelected, isNot(Tristate.isTrue));
    handle.dispose();
  });

  testWidgets('reduced motion switches tabs without animating', (tester) async {
    await tester.pumpWidget(
      _host(destination: AppDestination.home, disableAnimations: true),
    );
    expect(
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .animationDuration,
      Duration.zero,
    );
    await tester.pumpWidget(_host(destination: AppDestination.home));
    expect(
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .animationDuration,
      greaterThan(Duration.zero),
    );
  });

  testWidgets('high contrast drops the blur for an opaque surface', (
    tester,
  ) async {
    await tester.pumpWidget(_host(destination: AppDestination.home));
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.pumpWidget(
      _host(destination: AppDestination.home, highContrast: true),
    );
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('every tab keeps a full-size touch target', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_host(destination: AppDestination.home));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    expect(tester.takeException(), isNull);
  });
}
