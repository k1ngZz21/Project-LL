import 'dart:async';
import 'dart:ui' show CheckedState;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/app/app_theme.dart';
import 'package:learnlite/core/learning_experience/experience_strings.dart';
import 'package:learnlite/core/learning_experience/learning_experience.dart';
import 'package:learnlite/core/localization/app_language.dart';
import 'package:learnlite/features/auth/auth_gate.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/auth/email_verification_screen.dart';
import 'package:learnlite/features/auth/registration_screen.dart';
import 'package:learnlite/features/help/learning_help.dart';
import 'package:learnlite/features/settings/settings_screen.dart';
import 'package:learnlite/widgets/learning_experience_selector.dart';
import 'package:learnlite/widgets/learnlite_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _strings = ExperienceStrings.en;

/// A gateway that answers only what these screens use and records every
/// other call, so a test can prove the experience switch touched nothing.
class _Gateway implements AuthGateway {
  _Gateway({this.session, this.verificationResult = false, this.failure});

  final _sessions = StreamController<AuthSession?>.broadcast();
  AuthSession? session;
  final bool verificationResult;
  final AuthFailure? failure;
  final List<String> calls = [];
  int refreshes = 0;
  int resends = 0;
  Map<String, String>? registered;

  @override
  Stream<AuthSession?> get authStateChanges async* {
    yield session;
    yield* _sessions.stream;
  }

  @override
  String? get initializationError => null;

  @override
  bool get isConfigured => true;

  @override
  Future<bool> isUsernameAvailable(String username) async => true;

  @override
  Future<void> register({
    required String fullName,
    required String username,
    required String email,
    required String password,
    required String learningPreference,
  }) async {
    registered = {'username': username, 'email': email};
    // Firebase signs the new account in before register() returns.
    session = const AuthSession('new-uid', email: 'new@example.com');
    _sessions.add(session);
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<bool> refreshEmailVerification() async {
    refreshes++;
    if (failure != null) throw failure!;
    return verificationResult;
  }

  @override
  Future<void> resendVerificationEmail() async {
    resends++;
    if (failure != null) throw failure!;
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    session = null;
    _sessions.add(null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName.toString());
    return super.noSuchMethod(invocation);
  }
}

const _profile = LearnerProfile(
  username: 'learner',
  fullName: 'Test Learner',
  avatarCompleted: true,
  userLevel: 3,
  xp: 240,
  streak: 5,
  completedLessons: 7,
);

Widget _host(LearningExperienceController controller, Widget child) =>
    LearningExperienceScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => MaterialApp(
          theme: AppTheme.forExperience(controller.experience),
          home: child,
        ),
      ),
    );

void _tallView(WidgetTester tester, {double width = 390}) {
  tester.view.physicalSize = Size(width, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

bool _isChecked(WidgetTester tester, String key) {
  final data = tester
      .getSemantics(find.byKey(ValueKey(key)))
      .getSemanticsData();
  return data.flagsCollection.isChecked == CheckedState.isTrue;
}

void main() {
  group('preference and storage', () {
    test('missing or unknown values mean Standard Mode', () {
      expect(LearningExperience.parse(null), LearningExperience.standard);
      expect(LearningExperience.parse('advanced'), LearningExperience.standard);
      expect(LearningExperience.parse('easy'), LearningExperience.easy);
      expect(LearningExperience.easy.storageValue, 'easy');
      expect(LearningExperience.standard.storageValue, 'standard');
    });

    test('an existing account without the preference opens in Standard '
        'Mode and nothing is written for it', () async {
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      await controller.bindAccount('existing-uid');
      expect(controller.experience, LearningExperience.standard);
      expect(store.accounts, isEmpty);
    });

    test('the choice survives an app restart', () async {
      SharedPreferences.setMockInitialValues({});
      final first = LearningExperienceController();
      await first.bindAccount('uid-1');
      await first.setExperience(LearningExperience.easy);

      // A new controller is what a cold start creates.
      final restarted = LearningExperienceController();
      await restarted.bindAccount('uid-1');
      expect(restarted.experience, LearningExperience.easy);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('learning_experience.uid-1'), 'easy');
    });

    test('each account keeps its own choice on a shared phone', () async {
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      await controller.bindAccount('a');
      await controller.setExperience(LearningExperience.easy);
      await controller.bindAccount('b');
      expect(controller.experience, LearningExperience.standard);
      await controller.bindAccount('a');
      expect(controller.experience, LearningExperience.easy);
    });

    test('switching changes only its own keys, never learning data', () async {
      SharedPreferences.setMockInitialValues({
        'offline_content.downloaded_packs': '["pack-1"]',
        'some.other.setting': 42,
      });
      final controller = LearningExperienceController();
      await controller.bindAccount('uid-1');
      await controller.setExperience(LearningExperience.easy);
      await controller.setExperience(LearningExperience.standard);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('offline_content.downloaded_packs'), '["pack-1"]');
      expect(prefs.getInt('some.other.setting'), 42);
      expect(
        prefs.getKeys().where((k) => !k.startsWith('learning_experience.')),
        {'offline_content.downloaded_packs', 'some.other.setting'},
      );
    });

    test('storage that cannot be read (offline phone, broken prefs) never '
        'blocks the app', () async {
      final controller = LearningExperienceController(
        store: _ThrowingStore(),
      );
      await controller.bindAccount('uid-1');
      expect(controller.experience, LearningExperience.standard);
      await controller.setExperience(LearningExperience.easy);
      expect(controller.experience, LearningExperience.easy);
      expect(await controller.isTipDismissed('x'), isFalse);
    });

    test('a cancelled sign-up never hands its choice to another account', () async {
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      controller.beginSignup(LearningExperience.easy);
      controller.cancelSignup();
      await controller.bindAccount('someone-else');
      expect(controller.experience, LearningExperience.standard);
      expect(store.accounts, isEmpty);
    });

    test('the sign-up choice is saved whether the account arrives before '
        'or after sign-up finishes', () async {
      // Account signed in first (Firebase emits before register returns).
      final early = MemoryExperienceStore();
      final a = LearningExperienceController(store: early);
      a.beginSignup(LearningExperience.easy, email: 'new1@example.com');
      await a.bindAccount('new-1', email: 'new1@example.com');
      await a.finishSignup();
      expect(early.accounts['new-1'], LearningExperience.easy);

      // Sign-up finished first.
      final late = MemoryExperienceStore();
      final b = LearningExperienceController(store: late);
      b.beginSignup(LearningExperience.easy, email: 'new2@example.com');
      await b.finishSignup();
      await b.bindAccount('new-2', email: 'new2@example.com');
      expect(late.accounts['new-2'], LearningExperience.easy);
      expect(b.experience, LearningExperience.easy);
    });

    test('the preference carries no identity or role', () async {
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      await controller.bindAccount('uid-1');
      await controller.setExperience(LearningExperience.easy);
      expect(controller.uid, 'uid-1');
      // Only the plain value is stored: no uid change, no role, no claim.
      expect(store.accounts, {'uid-1': LearningExperience.easy});
    });
  });

  group('presentation', () {
    test('Standard Mode keeps the existing theme and text size', () {
      expect(
        identical(
          AppTheme.forExperience(LearningExperience.standard),
          AppTheme.light,
        ),
        isTrue,
      );
      const system = TextScaler.linear(1.3);
      expect(ExperiencePresentation.standard.scaleText(system), system);
      expect(ExperiencePresentation.standard.showQuickActions, isFalse);
      expect(ExperiencePresentation.standard.showGuidedSteps, isFalse);
    });

    test('Easy Mode enlarges text and controls but respects Android text '
        'size and the 200% ceiling', () {
      const easy = ExperiencePresentation.easy;
      expect(easy.scaleText(TextScaler.noScaling).scale(10), closeTo(11.5, 1e-9));
      expect(
        easy.scaleText(const TextScaler.linear(1.5)).scale(10),
        closeTo(17.25, 1e-9),
      );
      // Already at 200%: no extra growth.
      expect(easy.scaleText(const TextScaler.linear(2.0)).scale(10), 20);
      // Above 200% the learner's own setting is kept.
      expect(easy.scaleText(const TextScaler.linear(2.4)).scale(10), 24);

      final theme = AppTheme.forExperience(LearningExperience.easy);
      final filled = theme.filledButtonTheme.style!.minimumSize!.resolve({});
      expect(filled!.height, easy.buttonHeight);
      expect(easy.buttonHeight, greaterThan(52));
      // Colours are unchanged: same palette.
      expect(theme.colorScheme, AppTheme.light.colorScheme);
    });

    testWidgets('LearnLiteButton grows in Easy Mode only', (tester) async {
      final controller = LearningExperienceController(
        store: MemoryExperienceStore(),
      );
      await tester.pumpWidget(
        _host(
          controller,
          Scaffold(
            body: Center(
              child: LearnLiteButton(label: 'Go', onPressed: () {}),
            ),
          ),
        ),
      );
      final standard = tester.getSize(find.byType(FilledButton)).height;
      expect(standard, 52);
      controller.previewSignupChoice(LearningExperience.easy);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(FilledButton)).height, 60);
    });
  });

  group('sign-up selection', () {
    Future<_Gateway> pumpSignup(
      WidgetTester tester,
      LearningExperienceController controller,
    ) async {
      _tallView(tester);
      final gateway = _Gateway();
      await tester.pumpWidget(_host(controller, AuthGate(gateway: gateway)));
      await tester.pumpAndSettle();
      final link = find.text('Create an account');
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      return gateway;
    }

    Future<void> fillAndSubmit(WidgetTester tester) async {
      Future<void> type(String key, String text) =>
          tester.enterText(find.byKey(ValueKey(key)), text);
      await type('registration-full-name', 'New Learner');
      await type('registration-email', 'new@example.com');
      await type('registration-username', 'new_learner');
      await type('registration-password', 'Password123');
      await type('registration-confirm-password', 'Password123');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(
        find.text(
          'I acknowledge that I have read the LearnLite Privacy Notice.',
        ),
      );
      await tester.pump();
      final submit = find.byIcon(Icons.person_add_alt_1);
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
    }

    testWidgets('both choices are shown, Standard is selected by default and '
        'only one can be selected', (tester) async {
      final controller = LearningExperienceController(
        store: MemoryExperienceStore(),
      );
      await pumpSignup(tester, controller);
      final semantics = tester.ensureSemantics();

      expect(find.text(_strings.sectionTitle), findsOneWidget);
      expect(find.text(_strings.sectionDescription), findsOneWidget);
      expect(find.text(_strings.standardTitle), findsOneWidget);
      expect(find.text(_strings.easyTitle), findsOneWidget);
      expect(_isChecked(tester, 'experience-standard'), isTrue);
      expect(_isChecked(tester, 'experience-easy'), isFalse);

      await tester.tap(find.byKey(const ValueKey('experience-easy')));
      await tester.pumpAndSettle();
      expect(_isChecked(tester, 'experience-easy'), isTrue);
      expect(_isChecked(tester, 'experience-standard'), isFalse);
      // Applied at once, so the rest of sign-up is already in Easy Mode.
      expect(controller.experience, LearningExperience.easy);
      expect(find.text(_strings.createAccountTitleEasy), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('experience-standard')));
      await tester.pumpAndSettle();
      expect(_isChecked(tester, 'experience-standard'), isTrue);
      expect(_isChecked(tester, 'experience-easy'), isFalse);
      semantics.dispose();
    });

    testWidgets('choosing Easy Mode at sign-up saves it for the new account', (
      tester,
    ) async {
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      final gateway = await pumpSignup(tester, controller);
      await tester.tap(find.byKey(const ValueKey('experience-easy')));
      await tester.pumpAndSettle();
      await fillAndSubmit(tester);

      expect(gateway.registered, isNotNull);
      expect(store.accounts['new-uid'], LearningExperience.easy);
      expect(controller.experience, LearningExperience.easy);
      // Verification is still required; Easy Mode skips nothing.
      expect(find.byType(EmailVerificationScreen), findsOneWidget);
      expect(find.text(_strings.verifyTitleEasy), findsOneWidget);
    });

    testWidgets('keeping Standard Mode at sign-up saves Standard', (
      tester,
    ) async {
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      await pumpSignup(tester, controller);
      await fillAndSubmit(tester);

      expect(store.accounts['new-uid'], LearningExperience.standard);
      expect(find.text('Verify your email'), findsOneWidget);
    });

    testWidgets('sign-up selection fits a 320 px phone at 200% text', (
      tester,
    ) async {
      _tallView(tester, width: 320);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _host(
          LearningExperienceController(store: MemoryExperienceStore()),
          const RegistrationScreen(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const ValueKey('experience-easy')));
      await tester.tap(find.byKey(const ValueKey('experience-easy')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('email verification', () {
    Future<_Gateway> pumpVerification(
      WidgetTester tester, {
      required LearningExperience experience,
      bool verified = false,
      AuthFailure? failure,
      VoidCallback? onVerified,
      Future<void> Function()? onChangeEmail,
      double width = 390,
    }) async {
      _tallView(tester, width: width);
      final controller = LearningExperienceController(
        store: MemoryExperienceStore(),
      )..previewSignupChoice(experience);
      final gateway = _Gateway(verificationResult: verified, failure: failure);
      await tester.pumpWidget(
        _host(
          controller,
          EmailVerificationScreen(
            email: 'new@example.com',
            authGateway: gateway,
            onSignOut: gateway.signOut,
            onVerified: onVerified ?? () {},
            onChangeEmail: onChangeEmail,
            resendCooldown: const Duration(seconds: 3),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return gateway;
    }

    testWidgets('Easy Mode shows the steps open; Firebase still decides', (
      tester,
    ) async {
      var opened = false;
      final gateway = await pumpVerification(
        tester,
        experience: LearningExperience.easy,
        onVerified: () => opened = true,
      );
      for (final step in _strings.verifySteps) {
        expect(find.text(step), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('verification-check')));
      await tester.pumpAndSettle();
      expect(gateway.refreshes, 1);
      expect(opened, isFalse, reason: 'never pretends the email is verified');
      expect(find.text(_strings.notVerifiedYetEasy), findsOneWidget);
    });

    testWidgets('Standard Mode keeps its wording and folds the steps', (
      tester,
    ) async {
      var opened = false;
      final gateway = await pumpVerification(
        tester,
        experience: LearningExperience.standard,
        verified: true,
        onVerified: () => opened = true,
      );
      expect(find.text('Verify your email'), findsOneWidget);
      expect(find.text('Resend verification email'), findsOneWidget);
      expect(find.text(_strings.verifySteps.first), findsNothing);
      await tester.tap(find.text(_strings.verifyStepsTitle));
      await tester.pumpAndSettle();
      expect(find.text(_strings.verifySteps.first), findsOneWidget);

      await tester.tap(find.text("I've verified my email"));
      await tester.pumpAndSettle();
      expect(gateway.refreshes, 1);
      expect(opened, isTrue);
    });

    testWidgets('resend waits before it can be pressed again', (tester) async {
      final gateway = await pumpVerification(
        tester,
        experience: LearningExperience.easy,
      );
      await tester.tap(find.byKey(const ValueKey('verification-resend')));
      await tester.pump();
      expect(gateway.resends, 1);
      expect(find.text(_strings.resendSentEasy), findsOneWidget);
      expect(find.text('Wait 3 s'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('verification-resend')));
      await tester.pump();
      expect(gateway.resends, 1, reason: 'blocked during the wait');

      await tester.pump(const Duration(seconds: 3));
      expect(find.text(_strings.resendButtonEasy), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('verification-resend')));
      await tester.pump();
      expect(gateway.resends, 2);
      await tester.pump(const Duration(seconds: 3));
    });

    for (final language in AppLanguage.values) {
      testWidgets('Easy Mode resend countdown stays readable at 320 px and '
          '200% text (${language.englishName}, 60 s cooldown)', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        _tallView(tester, width: 320);
        final t = AppTranslator(language);
        final strings = ExperienceStrings.en.translated(t.call);
        String wait(int seconds) => t('Wait {seconds} s', {'seconds': seconds});
        final controller = LearningExperienceController(
          store: MemoryExperienceStore(),
        )..previewSignupChoice(LearningExperience.easy);
        final gateway = _Gateway();
        await tester.pumpWidget(
          LanguageScope(
            controller: LanguageController(store: MemoryLanguageStore())
              ..previewSignupChoice(language),
            child: _host(
              controller,
              EmailVerificationScreen(
                email: 'new@example.com',
                authGateway: gateway,
                onSignOut: gateway.signOut,
                onVerified: () {},
                // The real cooldown (the screen's default is 60 s).
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.view.physicalSize.width, 320);
        expect(tester.takeException(), isNull);

        final resend = find.byKey(const ValueKey('verification-resend'));
        OutlinedButton button() => tester.widget<OutlinedButton>(
          find.descendant(of: resend, matching: find.byType(OutlinedButton)),
        );
        expect(button().onPressed, isNotNull);

        await tester.ensureVisible(resend);
        await tester.tap(resend);
        await tester.pump();
        expect(gateway.resends, 1);

        // The whole label, with every digit, is laid out and not cut.
        void expectReadable(int seconds) {
          final label = find.text(wait(seconds));
          expect(label, findsOneWidget, reason: wait(seconds));
          final paragraph = tester.renderObject<RenderParagraph>(label);
          expect(paragraph.didExceedMaxLines, isFalse, reason: wait(seconds));
          expect(paragraph.text.toPlainText(), wait(seconds));
          final labelBox = tester.getRect(label);
          final buttonBox = tester.getRect(resend);
          expect(labelBox.left, greaterThanOrEqualTo(buttonBox.left));
          expect(labelBox.right, lessThanOrEqualTo(buttonBox.right));
          expect(buttonBox.right, lessThanOrEqualTo(320));
          expect(tester.takeException(), isNull);
        }

        expectReadable(60);

        // Disabled for the whole wait; taps are ignored.
        expect(button().onPressed, isNull);
        await tester.tap(resend, warnIfMissed: false);
        await tester.pump(const Duration(seconds: 1));
        expectReadable(59);
        expect(button().onPressed, isNull);
        expect(gateway.resends, 1);

        await tester.pump(const Duration(seconds: 49));
        expectReadable(10);
        expect(button().onPressed, isNull);

        await tester.pump(const Duration(seconds: 9));
        expectReadable(1);
        expect(button().onPressed, isNull);
        expect(gateway.resends, 1);

        await tester.pump(const Duration(seconds: 1));
        expect(find.text(strings.resendButtonEasy), findsOneWidget);
        expect(button().onPressed, isNotNull);
        expect(tester.takeException(), isNull);

        // Resending again starts the same 60 s wait.
        await tester.ensureVisible(resend);
        await tester.pump();
        await tester.tap(resend);
        await tester.pump();
        expect(gateway.resends, 2);
        expectReadable(60);
        expect(button().onPressed, isNull);
        await tester.pump(const Duration(seconds: 60));
        expect(button().onPressed, isNotNull);
      });
    }

    testWidgets('Standard Mode keeps the full countdown wording', (
      tester,
    ) async {
      await pumpVerification(tester, experience: LearningExperience.standard);
      await tester.tap(find.byKey(const ValueKey('verification-resend')));
      await tester.pump();
      expect(find.text('You can send it again in 3 s'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Resend verification email'), findsOneWidget);
    });

    testWidgets('no internet is explained plainly in Easy Mode', (
      tester,
    ) async {
      await pumpVerification(
        tester,
        experience: LearningExperience.easy,
        failure: const AuthFailure(
          'network-request-failed',
          isOffline: true,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('verification-check')));
      await tester.pumpAndSettle();
      expect(find.text(_strings.offlineMessage), findsOneWidget);
      expect(find.text('network-request-failed'), findsNothing);
    });

    testWidgets('a wrong email can be corrected and there is a visible back '
        'action', (tester) async {
      var changed = 0;
      final gateway = await pumpVerification(
        tester,
        experience: LearningExperience.easy,
        onChangeEmail: () async => changed++,
      );
      await tester.tap(find.byKey(const ValueKey('verification-change-email')));
      await tester.pumpAndSettle();
      expect(changed, 1);

      expect(find.byTooltip(_strings.backToSignIn), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('verification-back')));
      await tester.pumpAndSettle();
      expect(gateway.calls, contains('signOut'));
    });
  });

  group('settings and help', () {
    testWidgets('switching mode in Settings applies at once, confirms, and '
        'keeps the account, sign-in and progress untouched', (tester) async {
      _tallView(tester);
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      await controller.bindAccount('uid-1');
      final gateway = _Gateway(
        session: const AuthSession('uid-1', emailVerified: true),
      );
      await tester.pumpWidget(
        _host(
          controller,
          Scaffold(
            body: SettingsScreen(
              gateway: gateway,
              profile: _profile,
              accountEmail: 'learner@example.com',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      gateway.calls.clear();

      expect(find.text(_strings.settingsTitle), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('experience-easy')));
      await tester.pumpAndSettle();

      expect(controller.experience, LearningExperience.easy);
      expect(store.accounts['uid-1'], LearningExperience.easy);
      expect(find.text(_strings.updatedConfirmation), findsOneWidget);
      // No sign-out and no learning-data call of any kind.
      expect(gateway.calls, isEmpty);
      expect(controller.uid, 'uid-1');
      expect(_profile.xp, 240);
      expect(_profile.completedLessons, 7);
      expect(_profile.streak, 5);

      await tester.tap(find.byKey(const ValueKey('experience-standard')));
      await tester.pumpAndSettle();
      expect(store.accounts['uid-1'], LearningExperience.standard);
      expect(gateway.calls, isEmpty);
    });

    testWidgets('Easy Mode home tip is optional, closes for good and Help '
        'stays available', (tester) async {
      _tallView(tester);
      final store = MemoryExperienceStore();
      final controller = LearningExperienceController(store: store);
      await controller.bindAccount('uid-1');
      await controller.setExperience(LearningExperience.easy);
      var lessons = 0;
      var tutor = 0;

      Widget home() => _host(
        controller,
        Builder(
          builder: (context) => Scaffold(
            body: SingleChildScrollView(
              child: EasyHomeStart(
                onOpenHelp: () => showLearningHelp(context),
                actions: [
                  QuickAction(
                    id: 'lessons',
                    icon: Icons.auto_stories_rounded,
                    label: _strings.actionLessons,
                    hint: _strings.actionLessonsHint,
                    onTap: () => lessons++,
                  ),
                  QuickAction(
                    id: 'tutor',
                    icon: Icons.forum_rounded,
                    label: _strings.actionTutor,
                    hint: _strings.actionTutorHint,
                    onTap: () => tutor++,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('easy-welcome-tip')), findsOneWidget);
      expect(find.text(_strings.actionLessonsHint), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('quick-action-lessons')));
      await tester.tap(find.byKey(const ValueKey('quick-action-tutor')));
      expect((lessons, tutor), (1, 1));

      await tester.tap(find.byKey(const ValueKey('easy-welcome-tip-dismiss')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('easy-welcome-tip')), findsNothing);

      // Not shown again after a restart of the screen.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(home());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('easy-welcome-tip')), findsNothing);

      // Help can still be opened from anywhere it is offered.
      await tester.pumpWidget(
        _host(
          controller,
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showLearningHelp(context),
                child: const Text('open help'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open help'));
      await tester.pumpAndSettle();
      for (final guide in _strings.guides) {
        expect(find.text(guide.title), findsOneWidget);
      }
      await tester.tap(find.text(_strings.guides.first.title));
      await tester.pumpAndSettle();
      expect(find.text(_strings.guides.first.steps.first), findsOneWidget);
    });
  });

  group('accessibility', () {
    testWidgets('cards announce their name, description and selected state', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LearningExperienceSelector(
              value: LearningExperience.easy,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      final easy = tester
          .getSemantics(find.byKey(const ValueKey('experience-easy')))
          .getSemanticsData();
      expect(easy.label, contains(_strings.easyName));
      expect(easy.label, contains(_strings.easyDescription));
      expect(easy.value, _strings.selectedLabel);
      expect(easy.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
      expect(easy.hasAction(SemanticsAction.tap), isTrue);
      final standard = tester
          .getSemantics(find.byKey(const ValueKey('experience-standard')))
          .getSemanticsData();
      expect(standard.value, _strings.notSelectedLabel);
      semantics.dispose();
    });

    testWidgets('cards can be chosen with the keyboard', (tester) async {
      LearningExperience? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LearningExperienceSelector(
              value: LearningExperience.standard,
              onChanged: (value) => chosen = value,
            ),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(chosen, LearningExperience.easy);
    });

    test('all new text comes from one strings object', () {
      expect(_strings.guides, isNotEmpty);
      expect(_strings.verifySteps, hasLength(4));
      expect(_strings.resendWait, contains('{seconds}'));
      expect(_strings.verifyIntro, contains('{email}'));
      expect(_strings.verifyIntroEasy, contains('{email}'));
    });
  });
}

class _ThrowingStore implements LearningExperienceStore {
  Never _fail() => throw StateError('storage unavailable');

  @override
  Future<LearningExperience?> read(String uid) async => _fail();
  @override
  Future<void> write(String uid, LearningExperience experience) async =>
      _fail();
  @override
  Future<LearningExperience?> readDeviceDefault() async => _fail();
  @override
  Future<void> writeDeviceDefault(LearningExperience experience) async =>
      _fail();
  @override
  Future<bool> isTipDismissed(String uid, String tipId) async => _fail();
  @override
  Future<void> dismissTip(String uid, String tipId) async => _fail();
}
