import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/app/app_theme.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/auth/login_screen.dart';
import 'package:learnlite/features/auth/registration_screen.dart';
import 'package:learnlite/widgets/auth_motion.dart';

/// Records sign-in attempts; each attempt waits on [pending] when set.
class _RecordingGateway extends UnavailableAuthGateway {
  _RecordingGateway({this.pending, this.failure});

  final Completer<void>? pending;
  final AuthFailure? failure;
  int signInAttempts = 0;

  @override
  Future<void> signIn({
    required String username,
    required String password,
  }) async {
    signInAttempts++;
    if (pending != null) await pending!.future;
    if (failure != null) throw failure!;
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget screen, {
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = const Size(390, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: screen));
}

Future<void> _fillLogin(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const ValueKey('login-username')),
    'learner@example.com',
  );
  await tester.enterText(
    find.byKey(const ValueKey('login-password')),
    'Password123',
  );
}

/// The entrance opacity of the [AuthReveal] holding [target].
double _opacityOf(WidgetTester tester, Finder target) {
  final reveal = find
      .ancestor(of: target, matching: find.byType(AuthReveal))
      .first;
  final fade = tester.widget<FadeTransition>(
    find.descendant(of: reveal, matching: find.byType(FadeTransition)).first,
  );
  return fade.opacity.value;
}

void main() {
  group('login entrance', () {
    testWidgets('items fade in one after another, then nothing animates', (
      tester,
    ) async {
      await _pump(tester, LoginScreen(authGateway: _RecordingGateway()));
      await tester.pump(const Duration(milliseconds: 300));
      final logo = _opacityOf(tester, find.text('LearnLite'));
      final button = _opacityOf(tester, find.text('Create an account'));
      expect(logo, greaterThan(button), reason: 'later items start later');
      expect(logo, lessThan(1));

      await tester.pumpAndSettle();
      expect(_opacityOf(tester, find.text('Create an account')), 1);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('reduced motion shows the finished screen at once', (
      tester,
    ) async {
      await _pump(
        tester,
        LoginScreen(authGateway: _RecordingGateway()),
        reduceMotion: true,
      );
      expect(_opacityOf(tester, find.text('Create an account')), 1);
      expect(_opacityOf(tester, find.text('LearnLite')), 1);
      // Changing the accessibility setting itself asks for one frame;
      // after it, nothing is left animating.
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('typing during the entrance keeps the text and focus', (
      tester,
    ) async {
      await _pump(tester, LoginScreen(authGateway: _RecordingGateway()));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(
        find.byKey(const ValueKey('login-username')),
        'early@example.com',
      );
      await tester.pumpAndSettle();
      expect(find.text('early@example.com'), findsOneWidget);
      final editable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('login-username')),
          matching: find.byType(EditableText),
        ),
      );
      expect(editable.focusNode.hasFocus, isTrue);
    });
  });

  group('login submission', () {
    testWidgets('a second tap while signing in does not sign in again', (
      tester,
    ) async {
      final pending = Completer<void>();
      final gateway = _RecordingGateway(pending: pending);
      await _pump(tester, LoginScreen(authGateway: gateway));
      await tester.pumpAndSettle();
      await _fillLogin(tester);

      await tester.tap(find.text('Log in'));
      await tester.pump();
      expect(gateway.signInAttempts, 1);
      // The spinner is fading in; tapping the button area again is ignored.
      await tester.tap(find.byType(FilledButton).first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 300));
      expect(gateway.signInAttempts, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('Log in'), findsOneWidget);
    });

    testWidgets('a failed sign-in shows the error, typing clears it', (
      tester,
    ) async {
      final gateway = _RecordingGateway(
        failure: const AuthFailure('Incorrect email or password.'),
      );
      await _pump(tester, LoginScreen(authGateway: gateway));
      await tester.pumpAndSettle();
      await _fillLogin(tester);
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect email or password.'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('login-password')),
        'Password1234',
      );
      await tester.pump();
      // Removed at once, not left fading on screen.
      expect(find.text('Incorrect email or password.'), findsNothing);
    });

    testWidgets('validation errors still block sign-in', (tester) async {
      final gateway = _RecordingGateway();
      await _pump(tester, LoginScreen(authGateway: gateway));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();
      expect(find.text('Enter your email or username.'), findsOneWidget);
      expect(find.text('Enter your password.'), findsOneWidget);
      expect(gateway.signInAttempts, 0);
    });

    testWidgets('the password toggle still shows and hides the password', (
      tester,
    ) async {
      await _pump(tester, LoginScreen(authGateway: _RecordingGateway()));
      await tester.pumpAndSettle();
      EditableText password() => tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const ValueKey('login-password')),
          matching: find.byType(EditableText),
        ),
      );
      expect(password().obscureText, isTrue);
      await tester.tap(
        find.byKey(const ValueKey('toggle-login-password-visibility')),
      );
      await tester.pumpAndSettle();
      expect(password().obscureText, isFalse);
      expect(find.byTooltip('Hide password'), findsOneWidget);
    });
  });

  testWidgets('focused auth fields get the warm fill; others keep theirs', (
    tester,
  ) async {
    await _pump(tester, LoginScreen(authGateway: _RecordingGateway()));
    await tester.pumpAndSettle();
    Color? fillOf(String key) => tester
        .widget<InputDecorator>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(InputDecorator),
          ),
        )
        .decoration
        .fillColor;
    final unfocused = fillOf('login-username');
    await tester.tap(find.byKey(const ValueKey('login-username')));
    await tester.pumpAndSettle();
    expect(fillOf('login-username'), isNot(unfocused));
    expect(fillOf('login-password'), unfocused);
  });

  testWidgets('the password reset dialog scales in and still works', (
    tester,
  ) async {
    await _pump(tester, LoginScreen(authGateway: _RecordingGateway()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot password?'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Reset your password'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('password-reset-email')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Reset your password'), findsNothing);
  });

  testWidgets('sign up shows "Passwords match" only while they match', (
    tester,
  ) async {
    await _pump(tester, RegistrationScreen(authGateway: _RecordingGateway()));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('registration-password')),
      'Password123',
    );
    await tester.enterText(
      find.byKey(const ValueKey('registration-confirm-password')),
      'Password12',
    );
    await tester.pump();
    expect(find.text('Passwords match'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('registration-confirm-password')),
      'Password123',
    );
    await tester.pumpAndSettle();
    expect(find.text('Passwords match'), findsOneWidget);
  });

  test('the curved top edge dips by its depth in the middle', () {
    const border = CurvedTopBorder(depth: 20);
    final path = border.getOuterPath(const Rect.fromLTWH(0, 0, 200, 100));
    expect(path.contains(const Offset(100, 15)), isFalse); // dark shows here
    expect(path.contains(const Offset(100, 25)), isTrue);
    expect(path.contains(const Offset(2, 2)), isTrue); // corners stay square
  });
}
