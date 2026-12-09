import 'package:flutter/material.dart';

import '../core/learning_experience/learning_experience.dart';
import 'app_colors.dart';

/// Corner radii. Small enough that panels read as panels, not bubbles; the
/// pill is reserved for buttons, chips and status labels.
abstract final class AppRadius {
  /// Chips, icon tiles, small controls.
  static const double sm = 8;

  /// Inputs, list panels, answer options.
  static const double md = 12;

  /// Cards and the one hero block per screen.
  static const double lg = 16;

  /// Dialogs and bottom sheets.
  static const double xl = 24;
  static const double pill = 999;
}

/// The spacing scale. Every gap and padding should be one of these.
abstract final class AppSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;

  /// Between sections of a screen.
  static const double xl = 24;
  static const double xxl = 32;
}

abstract final class AppShadows {
  /// Kept for floating bars (bottom action bars) only. Cards are flat.
  static const card = [
    BoxShadow(color: Color(0x0F5A3A1A), blurRadius: 12, offset: Offset(0, 4)),
  ];

  /// The one hero block per screen.
  static const raised = [
    BoxShadow(color: Color(0x1F5A3A1A), blurRadius: 20, offset: Offset(0, 8)),
  ];
}

abstract final class AppTheme {
  /// Noto Sans, bundled in `assets/fonts` (see pubspec). Only Regular and
  /// Bold exist, so the scale uses two visible weights: 400 and 700.
  static const String fontFamily = 'NotoSans';

  /// Type scale: display 28 · headline 22/20 · title 18/16/15 · body 16/14
  /// · label 14/13 · caption 12. Nothing smaller than 12.
  static final TextTheme _textTheme =
      const TextTheme(
        displaySmall: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          height: 1.2,
          letterSpacing: -0.4,
        ),
        headlineLarge: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          height: 1.25,
          letterSpacing: -0.3,
        ),
        headlineMedium: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          height: 1.25,
          letterSpacing: -0.3,
        ),
        headlineSmall: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          height: 1.3,
          letterSpacing: -0.2,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          height: 1.3,
          letterSpacing: -0.1,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          height: 1.35,
        ),
        titleSmall: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          height: 1.35,
        ),
        bodyLarge: TextStyle(fontSize: 16, height: 1.55),
        bodyMedium: TextStyle(fontSize: 14, height: 1.5),
        bodySmall: TextStyle(fontSize: 13, height: 1.45),
        labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        labelMedium: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.1,
        ),
        labelSmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ).apply(
        fontFamily: fontFamily,
        bodyColor: AppColors.ink,
        displayColor: AppColors.ink,
      );

  static final RoundedRectangleBorder _pillShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadius.pill),
  );

  static const TextStyle _buttonLabel = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.1,
  );

  static OutlineInputBorder _inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: color, width: width),
      );

  /// The theme for a learner's [LearningExperience]. Easy Mode only makes
  /// controls larger; colours, shapes and the type scale stay the same (the
  /// text itself is enlarged by [ExperiencePresentation.scaleText]).
  static ThemeData forExperience(LearningExperience experience) =>
      experience == LearningExperience.easy ? easy : light;

  static final easy = _easyTheme();

  static ThemeData _easyTheme() {
    const presentation = ExperiencePresentation.easy;
    final buttonSize = WidgetStatePropertyAll(
      Size(64, presentation.buttonHeight),
    );
    final iconSize = Size.square(presentation.iconButtonSize);
    return light.copyWith(
      materialTapTargetSize: MaterialTapTargetSize.padded,
      filledButtonTheme: FilledButtonThemeData(
        style: light.filledButtonTheme.style!.copyWith(minimumSize: buttonSize),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: light.outlinedButtonTheme.style!.copyWith(
          minimumSize: buttonSize,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: light.textButtonTheme.style!.copyWith(
          minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: iconSize),
      ),
    );
  }

  static final light = ThemeData(
    useMaterial3: true,
    fontFamily: fontFamily,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          brightness: Brightness.light,
        ).copyWith(
          primary: AppColors.primary,
          onPrimary: AppColors.white,
          primaryContainer: AppColors.lightPink,
          onPrimaryContainer: AppColors.redDark,
          secondary: AppColors.gold,
          onSecondary: AppColors.darkBackground,
          secondaryContainer: AppColors.lightPink,
          onSecondaryContainer: AppColors.redDark,
          tertiary: AppColors.goldDeep,
          surface: AppColors.cream,
          onSurface: AppColors.ink,
          onSurfaceVariant: AppColors.inkSoft,
          surfaceTint: Colors.transparent,
          surfaceContainerLowest: AppColors.white,
          surfaceContainerLow: AppColors.white,
          surfaceContainer: AppColors.white,
          surfaceContainerHigh: AppColors.white,
          surfaceContainerHighest: AppColors.creamSecondary,
          outline: AppColors.border,
          outlineVariant: AppColors.borderSoft,
          error: AppColors.danger,
          onError: AppColors.white,
          errorContainer: AppColors.dangerSoft,
          onErrorContainer: AppColors.danger,
        ),
    scaffoldBackgroundColor: AppColors.cream,
    textTheme: _textTheme,
    splashFactory: InkRipple.splashFactory,
    visualDensity: VisualDensity.standard,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.cream,
      foregroundColor: AppColors.ink,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      elevation: 0,
      titleSpacing: 16,
      titleTextStyle: _textTheme.titleLarge,
    ),
    cardTheme: CardThemeData(
      color: AppColors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: const BorderSide(color: AppColors.borderSoft),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.white,
        disabledBackgroundColor: AppColors.creamSecondary,
        disabledForegroundColor: AppColors.gray,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        textStyle: _buttonLabel,
        shape: _pillShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.primary,
        backgroundColor: AppColors.white,
        disabledForegroundColor: AppColors.gray,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        side: const BorderSide(color: AppColors.border, width: 1.5),
        textStyle: _buttonLabel,
        shape: _pillShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.primary,
        textStyle: const TextStyle(
          fontFamily: fontFamily,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        shape: _pillShape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
        textStyle: const WidgetStatePropertyAll(_buttonLabel),
        shape: WidgetStatePropertyAll(_pillShape),
        side: const WidgetStatePropertyAll(
          BorderSide(color: AppColors.border, width: 1.2),
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.darkBackground
              : AppColors.white,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.gold
              : AppColors.inkSoft,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.gold
              : AppColors.inkSoft,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.white,
      selectedColor: AppColors.darkBackground,
      secondarySelectedColor: AppColors.darkBackground,
      checkmarkColor: AppColors.gold,
      labelStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.gold
              : AppColors.ink,
        ),
      ),
      secondaryLabelStyle: const TextStyle(
        fontFamily: fontFamily,
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: AppColors.gold,
      ),
      side: const BorderSide(color: AppColors.border),
      shape: _pillShape,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      hintStyle: const TextStyle(fontFamily: fontFamily, color: AppColors.gray),
      labelStyle: const TextStyle(
        fontFamily: fontFamily,
        color: AppColors.inkSoft,
      ),
      floatingLabelStyle: const TextStyle(
        fontFamily: fontFamily,
        color: AppColors.primary,
        fontWeight: FontWeight.w700,
      ),
      prefixIconColor: AppColors.gray,
      suffixIconColor: AppColors.gray,
      border: _inputBorder(AppColors.border),
      enabledBorder: _inputBorder(AppColors.border),
      disabledBorder: _inputBorder(AppColors.borderSoft),
      focusedBorder: _inputBorder(AppColors.primary, 1.8),
      errorBorder: _inputBorder(AppColors.danger),
      focusedErrorBorder: _inputBorder(AppColors.danger, 1.8),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 70,
      indicatorColor: AppColors.lightPink,
      indicatorShape: _pillShape,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 24,
          color: states.contains(WidgetState.selected)
              ? AppColors.primary
              : AppColors.gray,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        return TextStyle(
          fontFamily: fontFamily,
          color: states.contains(WidgetState.selected)
              ? AppColors.primary
              : AppColors.gray,
          fontSize: 12,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w800
              : FontWeight.w600,
        );
      }),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: AppColors.gold,
      unselectedLabelColor: AppColors.inkSoft,
      labelStyle: const TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w800,
      ),
      unselectedLabelStyle: const TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: Colors.transparent,
      indicator: BoxDecoration(
        color: AppColors.darkBackground,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      splashBorderRadius: BorderRadius.circular(AppRadius.pill),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.primary,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 13,
        height: 1.35,
        color: AppColors.inkSoft,
      ),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
      iconColor: AppColors.primary,
      collapsedIconColor: AppColors.gray,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: AppColors.shadow.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      titleTextStyle: _textTheme.titleLarge,
      contentTextStyle: _textTheme.bodyMedium?.copyWith(
        color: AppColors.inkSoft,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: AppColors.border,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.charcoal,
      contentTextStyle: const TextStyle(
        fontFamily: fontFamily,
        color: AppColors.white,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      actionTextColor: AppColors.gold,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.primary,
      linearTrackColor: AppColors.creamSecondary,
      circularTrackColor: Colors.transparent,
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.primary
            : AppColors.gray,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.white
            : AppColors.gray,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? AppColors.primary
            : AppColors.creamSecondary,
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.borderSoft,
      thickness: 1,
      space: 1,
    ),
    dividerColor: AppColors.borderSoft,
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: AppColors.charcoal,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      textStyle: const TextStyle(
        fontFamily: fontFamily,
        color: AppColors.white,
        fontSize: 13,
      ),
    ),
  );
}
