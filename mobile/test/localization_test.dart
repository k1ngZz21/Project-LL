import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/app/app_navigation.dart';
import 'package:learnlite/app/app_theme.dart';
import 'package:learnlite/core/auth/firebase_auth_core.dart';
import 'package:learnlite/core/learning_database.dart';
import 'package:learnlite/core/learning_experience/experience_strings.dart';
import 'package:learnlite/core/learning_experience/learning_experience.dart';
import 'package:learnlite/core/localization/app_language.dart';
import 'package:learnlite/core/localization/translations_ceb.dart';
import 'package:learnlite/core/localization/translations_fil.dart';
import 'package:learnlite/core/server_content_sync.dart';
import 'package:learnlite/features/auth/auth_gate.dart';
import 'package:learnlite/features/auth/auth_gateway.dart';
import 'package:learnlite/features/auth/email_verification_screen.dart';
import 'package:learnlite/features/auth/login_screen.dart';
import 'package:learnlite/features/auth/registration_screen.dart';
import 'package:learnlite/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers only what the sign-in, sign-up and Settings screens use and
/// records every other call, so a test can prove a language switch touched
/// no account or learning data.
class _Gateway implements AuthGateway {
  _Gateway({this.session});

  final _sessions = StreamController<AuthSession?>.broadcast();
  AuthSession? session;
  final List<String> calls = [];
  Map<String, String>? registered;

  void emit(AuthSession? next) {
    session = next;
    _sessions.add(next);
  }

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
    emit(const AuthSession('new-uid', email: 'new@example.com'));
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<void> signIn({
    required String username,
    required String password,
  }) async {
    calls.add('signIn');
    emit(const AuthSession('uid-ceb', email: 'ceb@example.com'));
  }

  @override
  Future<bool> refreshEmailVerification() async => false;

  @override
  Future<void> resendVerificationEmail() async {}

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    emit(null);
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

Widget _host({
  required LanguageController language,
  LearningExperienceController? experience,
  required Widget child,
  double textScale = 1,
}) {
  final mode =
      experience ??
      LearningExperienceController(store: MemoryExperienceStore());
  return LanguageScope(
    controller: language,
    child: LearningExperienceScope(
      controller: mode,
      child: ListenableBuilder(
        listenable: mode,
        builder: (context, _) => MaterialApp(
          theme: AppTheme.forExperience(mode.experience),
          builder: (context, inner) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: inner!,
          ),
          home: child,
        ),
      ),
    ),
  );
}

void _view(WidgetTester tester, {double width = 390, double height = 2600}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

const _en = AppTranslator(AppLanguage.english);
const _ceb = AppTranslator(AppLanguage.cebuano);
const _fil = AppTranslator(AppLanguage.filipino);

void main() {
  group('language preference', () {
    test(
      'English is the default for new phones, new and old accounts',
      () async {
        expect(AppLanguage.parse(null), AppLanguage.english);
        expect(AppLanguage.parse('xx'), AppLanguage.english);
        final controller = LanguageController(store: MemoryLanguageStore());
        expect(controller.language, AppLanguage.english);
        await controller.loadDeviceDefault();
        expect(controller.language, AppLanguage.english);
        // An account from before this setting existed.
        await controller.bindAccount('old-account');
        expect(controller.language, AppLanguage.english);
      },
    );

    test('each language has a code and is shown by its own name', () {
      expect(AppLanguage.values.map((l) => l.code), ['en', 'ceb', 'fil']);
      expect(AppLanguage.english.nativeName, 'English');
      expect(AppLanguage.cebuano.nativeName, 'Binisaya');
      expect(AppLanguage.filipino.nativeName, 'Filipino');
      for (final language in AppLanguage.values) {
        expect(AppLanguage.parse(language.storageValue), language);
      }
    });

    test('each language translates interface text', () {
      expect(_en('Sign out'), 'Sign out');
      expect(_ceb('Sign out'), 'Mogawas');
      expect(_fil('Sign out'), 'Mag-sign out');
      expect(_ceb('Lessons'), 'Leksyon');
      expect(_fil('Lessons'), 'Aralin');
    });

    test('the choice survives an app restart', () async {
      SharedPreferences.setMockInitialValues({});
      final first = LanguageController();
      await first.bindAccount('uid-1');
      await first.setLanguage(AppLanguage.filipino);

      // A new controller is what a restarted app creates.
      final restarted = LanguageController();
      await restarted.loadDeviceDefault();
      expect(restarted.language, AppLanguage.filipino);
      await restarted.bindAccount('uid-1');
      expect(restarted.language, AppLanguage.filipino);
    });

    test('each account keeps its own language on a shared phone', () async {
      final store = MemoryLanguageStore();
      final controller = LanguageController(store: store);
      await controller.bindAccount('uid-a');
      await controller.setLanguage(AppLanguage.cebuano);
      await controller.bindAccount(null);
      await controller.bindAccount('uid-b');
      expect(controller.language, AppLanguage.english);
      await controller.setLanguage(AppLanguage.filipino);
      await controller.bindAccount(null);

      await controller.bindAccount('uid-a');
      expect(controller.language, AppLanguage.cebuano);
      await controller.bindAccount(null);
      await controller.bindAccount('uid-b');
      expect(controller.language, AppLanguage.filipino);
      expect(store.accounts, {
        'uid-a': AppLanguage.cebuano,
        'uid-b': AppLanguage.filipino,
      });
    });

    test('signing out keeps every saved account preference', () async {
      final store = MemoryLanguageStore();
      final controller = LanguageController(store: store);
      await controller.bindAccount('uid-a');
      await controller.setLanguage(AppLanguage.cebuano);
      await controller.bindAccount(null);
      // The sign-in screen stays in the language on screen.
      expect(controller.language, AppLanguage.cebuano);
      expect(store.accounts['uid-a'], AppLanguage.cebuano);
    });

    test('switching changes only the language keys, never learning data or '
        'the Learning Experience', () async {
      SharedPreferences.setMockInitialValues({
        'learning_experience.uid-1': 'easy',
        'offline_content.some_setting': 'kept',
      });
      final controller = LanguageController();
      await controller.bindAccount('uid-1');
      await controller.setLanguage(AppLanguage.cebuano);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('learning_experience.uid-1'), 'easy');
      expect(prefs.getString('offline_content.some_setting'), 'kept');
      expect(prefs.getString('app_language.uid-1'), 'ceb');
      expect(prefs.getString('app_language.device'), 'ceb');
      expect(prefs.getKeys().where((key) => key.startsWith('app_language')), {
        'app_language.uid-1',
        'app_language.device',
      });
    });

    test(
      'a cancelled sign-up never hands its language to another account',
      () async {
        final store = MemoryLanguageStore();
        final controller = LanguageController(store: store);
        controller.beginSignup(AppLanguage.filipino);
        controller.cancelSignup();
        await controller.bindAccount('someone-else');
        expect(store.accounts, isEmpty);
        expect(controller.language, AppLanguage.english);
      },
    );
  });

  group('translations', () {
    test('Tutor connection errors are translated', () {
      const messages = [
        'A secure connection to the Tutor computer could not be made. Ask '
            'your teacher to check the Tutor address and its certificate.',
        'The Tutor computer refused the connection. Make sure the LearnLite '
            'Tutor bridge is running on it.',
        'The Tutor service is unavailable. Check your connection and that '
            'the existing LearnLite API is running.',
        'The Tutor service returned an invalid response.',
        'The Tutor service was not found at this address. Check the Tutor '
            'address.',
      ];
      final source = File('lib/features/tutor/tutor_gateway.dart')
          .readAsStringSync()
          .replaceAll(RegExp(r"'\s*\n\s*'"), '');
      for (final english in messages) {
        // Still the exact text the gateway raises.
        expect(source, contains(english));
        expect(_ceb.has(english), isTrue, reason: english);
        expect(_fil.has(english), isTrue, reason: english);
        expect(_ceb(english), isNot(english));
        expect(_fil(english), isNot(english));
      }
    });

    test('sign-up verification-email failures are translated, including '
        'every reason Firebase can give', () {
      const stillSignedIn =
          'Your account was created, but Firebase could not send the '
          'verification email. Your session is still active; request '
          'another email from the verification screen.';
      expect(_ceb.has(stillSignedIn), isTrue);
      expect(_fil.has(stillSignedIn), isTrue);
      for (final code in [
        'network-request-failed',
        'expired-action-code',
        'invalid-action-code',
        'email-already-verified',
        'too-many-requests',
        'operation-not-allowed',
        'some-unknown-code',
      ]) {
        // Built exactly as auth_gateway.dart builds it.
        final english =
            'Your account was created, but the verification email could not '
            'be sent. ${FirebaseAuthErrors.verificationMessage(code)}';
        expect(_ceb.has(english), isTrue, reason: code);
        expect(_fil.has(english), isTrue, reason: code);
        expect(
          _ceb(english),
          startsWith(
            _ceb(
              'Your account was created, but the verification email could '
              'not be sent.',
            ),
          ),
        );
        expect(
          _fil(english),
          endsWith(_fil(FirebaseAuthErrors.verificationMessage(code))),
        );
      }
    });

    test('the automatic-sync message is translated and unchanged in '
        'English', () {
      for (final counts in const [
        ServerSyncCounts(
          modules: 1,
          entries: 1,
          unpublishedModules: 0,
          hiddenEntries: 0,
        ),
        ServerSyncCounts(
          modules: 3,
          entries: 12,
          unpublishedModules: 0,
          hiddenEntries: 0,
          mediaDownloaded: 2,
        ),
      ]) {
        final result = ContentSyncResult(
          counts: counts,
          syncedAt: DateTime(2026),
        );
        expect(result.localizedSummary(_en.call), result.summary);
        final ceb = result.localizedSummary(_ceb.call);
        final fil = result.localizedSummary(_fil.call);
        expect(ceb, startsWith('Na-update ang ${counts.modules} ka module'));
        expect(fil, startsWith('Na-update ang ${counts.modules} modyul'));
        expect(ceb, isNot(contains('{')));
        expect(fil, isNot(contains('{')));
      }
    });

    test('a missing translation falls back to English, with values filled', () {
      expect(_ceb('Text nobody has translated'), 'Text nobody has translated');
      expect(_fil('Hello {name}', {'name': 'Ana'}), 'Hello Ana');
      expect(_ceb.has('Text nobody has translated'), isFalse);
      expect(_ceb('Level {level}', {'level': 4}), 'Lebel 4');
      expect(_fil('Level {level}', {'level': 4}), 'Antas 4');
    });

    test('Cebuano and Filipino cover the same text with the same '
        'placeholders', () {
      expect(
        cebuanoTranslations.keys.toSet(),
        filipinoTranslations.keys.toSet(),
      );
      final placeholder = RegExp(r'\{(\w+)\}');
      Set<String> names(String text) =>
          placeholder.allMatches(text).map((m) => m.group(1)!).toSet();
      for (final english in cebuanoTranslations.keys) {
        expect(cebuanoTranslations[english], isNotEmpty, reason: english);
        expect(filipinoTranslations[english], isNotEmpty, reason: english);
        expect(
          names(cebuanoTranslations[english]!),
          names(english),
          reason: 'ceb: $english',
        );
        expect(
          names(filipinoTranslations[english]!),
          names(english),
          reason: 'fil: $english',
        );
      }
    });

    test('every interface string in the learner screens is translated', () {
      // TrText('...') and context.tr('...') with a plain literal. The
      // admin console and the two tutor screens that are not offered to
      // learners (Learning Room, Practice Mode) are not part of this.
      final call = RegExp(
        r"""(?:TrText|\.tr)\(\s*'((?:[^'\\$\n]|\\')*)'\s*[,)]""",
      );
      const skipped = {
        'learning_room_screen.dart',
        'practice_mode_screen.dart',
        // The administrator view switch; the admin console stays English.
        'role_router.dart',
      };
      final missing = <String>{};
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final path = file.path.replaceAll('\\', '/');
        if (path.contains('lib/admin/') ||
            skipped.contains(path.split('/').last)) {
          continue;
        }
        final source = file
            .readAsLinesSync()
            .where((line) => !line.trimLeft().startsWith('//'))
            .join('\n');
        for (final match in call.allMatches(source)) {
          final english = match.group(1)!.replaceAll(r"\'", "'");
          if (!cebuanoTranslations.containsKey(english) ||
              !filipinoTranslations.containsKey(english)) {
            missing.add('${path.split('/').last}: $english');
          }
        }
      }
      expect(missing, isEmpty);
    });

    test('all Learning Experience, sign-up and help text is translated', () {
      for (final table in [cebuanoTranslations, filipinoTranslations]) {
        final misses = <String>[];
        ExperienceStrings.en.translated((english) {
          if (!table.containsKey(english)) misses.add(english);
          return table[english] ?? english;
        });
        expect(misses, isEmpty);
      }
    });

    test('Subanen words, proper names and identifiers stay as written', () {
      for (final table in [cebuanoTranslations, filipinoTranslations]) {
        expect(table['Subanen'], 'Subanen');
        expect(table['AI Tutor'], 'AI Tutor');
        expect(table['Standard Mode'], 'Standard Mode');
        expect(table['Easy Mode'], 'Easy Mode');
        // Placeholders that carry Subanen dictionary content are kept.
        expect(table['English: {word}'], contains('{word}'));
      }
    });

    test('translations are bundled code, so they work offline', () {
      // Compiled into the app: no asset, file or network read is needed.
      expect(cebuanoTranslations.length, greaterThan(500));
      expect(filipinoTranslations.length, greaterThan(500));
      for (final name in [
        'app_language.dart',
        'translations_ceb.dart',
        'translations_fil.dart',
      ]) {
        final source = File('lib/core/localization/$name').readAsStringSync();
        expect(source, isNot(contains('package:http')));
        expect(source, isNot(contains('rootBundle')));
      }
    });
  });

  group('sign-in and sign-up', () {
    testWidgets('the login screen shows the language last used on this '
        'phone and can change it before sign-in', (tester) async {
      _view(tester);
      final store = MemoryLanguageStore()..deviceDefault = AppLanguage.filipino;
      final language = LanguageController(store: store);
      await language.loadDeviceDefault();
      await tester.pumpWidget(
        _host(
          language: language,
          child: LoginScreen(authGateway: _Gateway()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mag-log in sa iyong account'), findsOneWidget);
      expect(find.text('Filipino'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('login-language')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('language-ceb')));
      await tester.pumpAndSettle();
      expect(find.text('Mo-log in sa imong account'), findsOneWidget);
      expect(store.deviceDefault, AppLanguage.cebuano);
      expect(store.accounts, isEmpty);
    });

    testWidgets('signing in switches to that account’s own language', (
      tester,
    ) async {
      _view(tester);
      final store = MemoryLanguageStore()
        ..deviceDefault = AppLanguage.filipino
        ..accounts['uid-ceb'] = AppLanguage.cebuano;
      final language = LanguageController(store: store);
      await language.loadDeviceDefault();
      final gateway = _Gateway();
      await tester.pumpWidget(
        _host(
          language: language,
          child: AuthGate(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mag-log in sa iyong account'), findsOneWidget);

      // An unverified account opens on the verification screen, which is
      // the first screen after sign-in that needs no server.
      gateway.emit(const AuthSession('uid-ceb', email: 'ceb@example.com'));
      await tester.pumpAndSettle();
      expect(language.language, AppLanguage.cebuano);
      expect(find.byType(EmailVerificationScreen), findsOneWidget);
      expect(find.text('I-verify ang imong email'), findsOneWidget);
      // Email verification is still required in every language.
      expect(find.text('Verify your email'), findsNothing);
    });

    testWidgets('an account without a saved language opens in English', (
      tester,
    ) async {
      _view(tester);
      final store = MemoryLanguageStore()..deviceDefault = AppLanguage.filipino;
      final language = LanguageController(store: store);
      await language.loadDeviceDefault();
      final gateway = _Gateway();
      await tester.pumpWidget(
        _host(
          language: language,
          child: AuthGate(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      gateway.emit(const AuthSession('old-uid', email: 'old@example.com'));
      await tester.pumpAndSettle();
      expect(language.language, AppLanguage.english);
      expect(find.text('Verify your email'), findsOneWidget);
    });

    Future<_Gateway> openSignup(
      WidgetTester tester,
      LanguageController language,
      LearningExperienceController experience,
    ) async {
      final gateway = _Gateway();
      await tester.pumpWidget(
        _host(
          language: language,
          experience: experience,
          child: AuthGate(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(language.translator('Create an account')));
      await tester.pumpAndSettle();
      return gateway;
    }

    testWidgets('sign-up offers the three languages, English first by '
        'default, and applies a choice at once', (tester) async {
      _view(tester);
      final language = LanguageController(store: MemoryLanguageStore());
      final experience = LearningExperienceController(
        store: MemoryExperienceStore(),
      );
      await openSignup(tester, language, experience);

      for (final code in ['en', 'ceb', 'fil']) {
        expect(find.byKey(ValueKey('language-$code')), findsOneWidget);
      }
      expect(find.text('Binisaya'), findsOneWidget);
      expect(find.text('Create Account'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('language-ceb')));
      await tester.pumpAndSettle();
      expect(find.text('Paghimo og Account'), findsWidgets);
      expect(find.text('Pilia ang Imong Paagi sa Pagkat-on'), findsOneWidget);
      // Separate from the Learning Experience choice.
      expect(experience.experience, LearningExperience.standard);

      await tester.tap(find.byKey(const ValueKey('language-fil')));
      await tester.pumpAndSettle();
      expect(find.text('Gumawa ng Account'), findsWidgets);
    });

    testWidgets('the sign-up language is saved for the new account only', (
      tester,
    ) async {
      _view(tester);
      final store = MemoryLanguageStore();
      final language = LanguageController(store: store);
      final experienceStore = MemoryExperienceStore();
      final experience = LearningExperienceController(store: experienceStore);
      final gateway = await openSignup(tester, language, experience);

      await tester.tap(find.byKey(const ValueKey('language-fil')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('experience-easy')));
      await tester.pumpAndSettle();

      Future<void> type(String key, String text) =>
          tester.enterText(find.byKey(ValueKey(key)), text);
      await type('registration-full-name', 'New Learner');
      await type('registration-email', 'new@example.com');
      await type('registration-username', 'new_learner');
      await type('registration-password', 'Password123');
      await type('registration-confirm-password', 'Password123');
      await tester.pump(const Duration(milliseconds: 600));
      final acknowledgment = find.text(
        'Kinikilala ko na nabasa ko ang Abiso sa Privacy ng LearnLite.',
      );
      await tester.ensureVisible(acknowledgment);
      await tester.tap(acknowledgment);
      await tester.pump();
      final submit = find.byIcon(Icons.person_add_alt_1);
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(gateway.registered, isNotNull);
      expect(store.accounts, {'new-uid': AppLanguage.filipino});
      expect(store.deviceDefault, AppLanguage.filipino);
      expect(experienceStore.accounts['new-uid'], LearningExperience.easy);
      // Verification still comes next, now in Filipino and Easy Mode.
      expect(find.byType(EmailVerificationScreen), findsOneWidget);
      expect(find.text('Tingnan ang iyong email'), findsOneWidget);
    });
  });

  group('Settings', () {
    testWidgets('switching language applies at once, confirms, and keeps '
        'the account, sign-in, mode and progress untouched', (tester) async {
      _view(tester);
      final store = MemoryLanguageStore();
      final language = LanguageController(store: store);
      await language.bindAccount('uid-1');
      final experience = LearningExperienceController(
        store: MemoryExperienceStore(),
      );
      await experience.bindAccount('uid-1');
      await experience.setExperience(LearningExperience.easy);
      final gateway = _Gateway(
        session: const AuthSession('uid-1', emailVerified: true),
      );
      await tester.pumpWidget(
        _host(
          language: language,
          experience: experience,
          child: Scaffold(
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

      expect(find.text('App language'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('language-fil')));
      await tester.pumpAndSettle();
      expect(language.language, AppLanguage.filipino);
      expect(store.accounts['uid-1'], AppLanguage.filipino);
      expect(find.text('Napalitan na ang iyong wika.'), findsOneWidget);
      expect(find.text('Mga setting at account'), findsOneWidget);
      expect(find.text('Paraan ng Pag-aaral'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('language-ceb')));
      await tester.pumpAndSettle();
      expect(find.text('Mga setting ug account'), findsOneWidget);

      // No sign-out and no account or learning-data call of any kind.
      expect(gateway.calls, isEmpty);
      expect(language.uid, 'uid-1');
      expect(experience.experience, LearningExperience.easy);
      expect(_profile.xp, 240);
      expect(_profile.completedLessons, 7);
      expect(_profile.streak, 5);
    });
  });

  group('Easy and Standard Mode in every language', () {
    for (final mode in LearningExperience.values) {
      for (final lang in AppLanguage.values) {
        testWidgets('${mode.name} + ${lang.englishName}: sign-up and Settings '
            'fit a 320 px phone at 200% text', (tester) async {
          _view(tester, width: 320, height: 6000);
          final language = LanguageController(store: MemoryLanguageStore());
          final experience = LearningExperienceController(
            store: MemoryExperienceStore(),
          );
          language.previewSignupChoice(lang);
          experience.previewSignupChoice(mode);
          await tester.pumpWidget(
            _host(
              language: language,
              experience: experience,
              textScale: 2,
              child: RegistrationScreen(authGateway: _Gateway()),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final strings = ExperienceStrings.en.translated(
            AppTranslator(lang).call,
          );
          expect(find.text(strings.sectionTitle), findsOneWidget);
          expect(
            find.text(
              mode == LearningExperience.easy
                  ? strings.createAccountTitleEasy
                  : AppTranslator(lang)('Create Account'),
            ),
            findsWidgets,
          );

          await language.bindAccount('uid-1');
          await language.setLanguage(lang);
          await tester.pumpWidget(
            _host(
              language: language,
              experience: experience,
              textScale: 2,
              child: Scaffold(
                body: SettingsScreen(
                  gateway: _Gateway(),
                  profile: _profile,
                  accountEmail: 'learner@example.com',
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.text(AppTranslator(lang)('Settings & account')),
            findsOneWidget,
          );
          expect(experience.experience, mode);
          expect(language.language, lang);
        });
      }
    }
  });

  group('navigation', () {
    for (final lang in AppLanguage.values) {
      testWidgets('${lang.englishName} tab labels fit a 320 px phone at '
          '200% text', (tester) async {
        _view(tester, width: 320, height: 640);
        final language = LanguageController(store: MemoryLanguageStore())
          ..previewSignupChoice(lang);
        await tester.pumpWidget(
          _host(
            language: language,
            textScale: 2,
            child: Scaffold(
              bottomNavigationBar: LearnLiteNavigationBar(
                destination: AppDestination.home,
                onDestinationSelected: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final labels = tester
            .widgetList<NavigationDestination>(
              find.byType(NavigationDestination),
            )
            .map((d) => d.label)
            .toList();
        final t = AppTranslator(lang);
        expect(labels, [
          for (final english in [
            'Home',
            'Lessons',
            'Quiz',
            'Progress',
            'Profile',
          ])
            t(english),
        ]);
      });
    }
  });
}
