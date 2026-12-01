import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/app/app_colors.dart';

/// WCAG 2.2 contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  double channel(double c) =>
      c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  double luminance(Color c) =>
      0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
  final la = luminance(a);
  final lb = luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  // Every text colour token on every light surface the app draws text on
  // must reach 4.5:1 (WCAG 2.2 AA 1.4.3, normal-size text).
  const text = {
    'ink': AppColors.ink,
    'inkSoft': AppColors.inkSoft,
    'gray': AppColors.gray,
    'goldDeep': AppColors.goldDeep,
    'primary': AppColors.primary,
    'redDark': AppColors.redDark,
  };
  const surfaces = {
    'cream': AppColors.cream,
    'creamSecondary': AppColors.creamSecondary,
    'white': AppColors.white,
    'lightPink': AppColors.lightPink,
    'goldSoft': AppColors.goldSoft,
  };

  for (final t in text.entries) {
    for (final s in surfaces.entries) {
      test('${t.key} on ${s.key} meets 4.5:1', () {
        expect(contrast(t.value, s.value), greaterThanOrEqualTo(4.5));
      });
    }
  }

  test('success text on its soft background meets 4.5:1', () {
    expect(
      contrast(AppColors.success, AppColors.successSoft),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('gold and white text on the dark header meet 4.5:1', () {
    expect(
      contrast(AppColors.gold, AppColors.darkBackground),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrast(AppColors.white, AppColors.darkBackground),
      greaterThanOrEqualTo(4.5),
    );
  });
}
