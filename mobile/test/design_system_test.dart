import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/admin/glassy/glassy.dart';
import 'package:learnlite/app/app_colors.dart';
import 'package:learnlite/widgets/decorative_border.dart';

import 'color_contrast_test.dart' show contrast;

/// Blends a translucent colour over an opaque background.
Color over(Color top, Color bottom) => Color.alphaBlend(top, bottom);

void main() {
  testWidgets('the woven border is not announced by screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DecorativeBorder())),
    );
    expect(find.bySemanticsLabel(RegExp('border', caseSensitive: false)),
        findsNothing);
    // The label check alone would pass with no exclusion at all: check the
    // whole border is wrapped in an active ExcludeSemantics.
    final exclusions = tester.widgetList<ExcludeSemantics>(
      find.descendant(
        of: find.byType(DecorativeBorder),
        matching: find.byType(ExcludeSemantics),
      ),
    );
    expect(exclusions, isNotEmpty);
    expect(exclusions.first.excluding, isTrue);
    semantics.dispose();
  });

  group('semantic colours meet 4.5:1', () {
    for (final surface in {
      'white': AppColors.white,
      'cream': AppColors.cream,
    }.entries) {
      test('danger on ${surface.key}', () {
        expect(contrast(AppColors.danger, surface.value),
            greaterThanOrEqualTo(4.5));
      });
      test('warning on ${surface.key}', () {
        expect(contrast(AppColors.warning, surface.value),
            greaterThanOrEqualTo(4.5));
      });
    }
    test('danger on its soft background', () {
      expect(contrast(AppColors.danger, AppColors.dangerSoft),
          greaterThanOrEqualTo(4.5));
    });
    test('warning on its soft background', () {
      expect(contrast(AppColors.warning, AppColors.warningSoft),
          greaterThanOrEqualTo(4.5));
    });
  });

  group('admin colours meet 4.5:1', () {
    test('text and muted text on panels and the page', () {
      for (final surface in [GlassTokens.panel, GlassTokens.ink]) {
        expect(contrast(GlassTokens.text, surface), greaterThanOrEqualTo(4.5));
        expect(
            contrast(GlassTokens.textMuted, surface), greaterThanOrEqualTo(4.5));
        expect(contrast(GlassTokens.accent, surface), greaterThanOrEqualTo(4.5));
      }
    });

    test('sidebar text on black, including the muted tone', () {
      expect(contrast(GlassTokens.onDark, GlassTokens.sidebar),
          greaterThanOrEqualTo(4.5));
      expect(
        contrast(over(GlassTokens.onDarkMuted, GlassTokens.sidebar),
            GlassTokens.sidebar),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(GlassTokens.goldOnDark, GlassTokens.sidebar),
          greaterThanOrEqualTo(4.5));
    });

    test('white on the primary and danger buttons', () {
      expect(contrast(AppColors.white, GlassTokens.accent2),
          greaterThanOrEqualTo(4.5));
      expect(contrast(AppColors.white, GlassTokens.danger),
          greaterThanOrEqualTo(4.5));
    });
  });
}
