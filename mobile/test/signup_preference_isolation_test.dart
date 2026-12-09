import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/learning_experience/learning_experience.dart';
import 'package:learnlite/core/localization/app_language.dart';
import 'package:learnlite/core/preferences/account_preference.dart';

/// A sign-up choice (language and Learning Experience) may reach only the
/// account created with the sign-up email. Both preferences share
/// [AccountPreferenceController], so each case runs for both of them, and
/// once more with both controllers together as the app uses them.
void main() {
  group('language and Learning Experience together', () {
    late MemoryLanguageStore languages;
    late MemoryExperienceStore modes;
    late LanguageController language;
    late LearningExperienceController mode;

    setUp(() {
      languages = MemoryLanguageStore();
      modes = MemoryExperienceStore();
      language = LanguageController(store: languages);
      mode = LearningExperienceController(store: modes);
    });

    void beginSignup(String? email) {
      language.beginSignup(AppLanguage.cebuano, email: email);
      mode.beginSignup(LearningExperience.easy, email: email);
    }

    Future<void> signIn(String uid, String? email) async {
      await language.bindAccount(uid, email: email);
      await mode.bindAccount(uid, email: email);
    }

    test('the account with the sign-up email receives both choices, and '
        'nothing is left waiting', () async {
      beginSignup('new@example.com');
      await signIn('new-uid', 'new@example.com');
      expect(languages.accounts, {'new-uid': AppLanguage.cebuano});
      expect(modes.accounts, {'new-uid': LearningExperience.easy});
      expect(language.language, AppLanguage.cebuano);
      expect(mode.experience, LearningExperience.easy);
      expect(language.hasPendingSignup, isFalse);
      expect(mode.hasPendingSignup, isFalse);
    });

    test('a different account receives neither choice, and the choice is '
        'discarded', () async {
      beginSignup('new@example.com');
      await signIn('other-uid', 'someone.else@example.com');
      expect(languages.accounts, isEmpty);
      expect(modes.accounts, isEmpty);
      expect(language.language, AppLanguage.english);
      expect(mode.experience, LearningExperience.standard);
      expect(language.hasPendingSignup, isFalse);
      expect(mode.hasPendingSignup, isFalse);

      // The real new account arriving later does not revive it either.
      await signIn('new-uid', 'new@example.com');
      expect(languages.accounts, isEmpty);
      expect(modes.accounts, isEmpty);
    });

    test(
      'sign-up finishing before the account arrives changes nothing',
      () async {
        beginSignup('new@example.com');
        await language.finishSignup();
        await mode.finishSignup();
        await signIn('new-uid', 'NEW@example.com ');
        expect(languages.accounts['new-uid'], AppLanguage.cebuano);
        expect(modes.accounts['new-uid'], LearningExperience.easy);
      },
    );
  });

  // Every rule, separately for each preference.
  _cases<AppLanguage>(
    name: 'language',
    chosen: AppLanguage.filipino,
    saved: AppLanguage.cebuano,
    fallback: AppLanguage.english,
    create: () {
      final store = MemoryLanguageStore();
      return (LanguageController(store: store), store.accounts);
    },
  );
  _cases<LearningExperience>(
    name: 'Learning Experience',
    chosen: LearningExperience.easy,
    saved: LearningExperience.standard,
    fallback: LearningExperience.standard,
    create: () {
      final store = MemoryExperienceStore();
      return (LearningExperienceController(store: store), store.accounts);
    },
  );
}

void _cases<T>({
  required String name,
  required T chosen,
  required T saved,
  required T fallback,
  required (AccountPreferenceController<T>, Map<String, T>) Function() create,
}) {
  group('$name sign-up choice', () {
    test('is applied when the emails match', () async {
      final (controller, accounts) = create();
      controller.beginSignup(chosen, email: 'learner@example.com');
      await controller.bindAccount('uid', email: 'learner@example.com');
      expect(accounts, {'uid': chosen});
      expect(controller.value, chosen);
      expect(controller.hasPendingSignup, isFalse);
    });

    test('is not applied to a different email', () async {
      final (controller, accounts) = create();
      controller.beginSignup(chosen, email: 'learner@example.com');
      await controller.bindAccount('uid', email: 'other@example.com');
      expect(accounts, isEmpty);
      expect(controller.value, fallback);
      expect(controller.hasPendingSignup, isFalse);
    });

    test('ignores letter case', () async {
      final (controller, accounts) = create();
      controller.beginSignup(chosen, email: 'Learner@Example.COM');
      await controller.bindAccount('uid', email: 'learner@example.com');
      expect(accounts, {'uid': chosen});
    });

    test('ignores surrounding spaces', () async {
      final (controller, accounts) = create();
      controller.beginSignup(chosen, email: '  learner@example.com \n');
      await controller.bindAccount('uid', email: ' learner@example.com');
      expect(accounts, {'uid': chosen});
    });

    for (final missing in <String?>[null, '', '   ', 'not-an-email']) {
      test(
        'is discarded when the sign-up email is ${missing == null ? 'missing' : '"$missing"'}',
        () async {
          final (controller, accounts) = create();
          controller.beginSignup(chosen, email: missing);
          await controller.bindAccount('uid', email: 'learner@example.com');
          expect(accounts, isEmpty);
          expect(controller.value, fallback);
          expect(controller.hasPendingSignup, isFalse);
        },
      );

      test(
        'is discarded when the signed-in email is ${missing == null ? 'missing' : '"$missing"'}',
        () async {
          final (controller, accounts) = create();
          controller.beginSignup(chosen, email: 'learner@example.com');
          await controller.bindAccount('uid', email: missing);
          expect(accounts, isEmpty);
          expect(controller.value, fallback);
          expect(controller.hasPendingSignup, isFalse);
        },
      );
    }

    test(
      'never overwrites a saved choice, even with a matching email',
      () async {
        final (controller, accounts) = create();
        accounts['uid'] = saved;
        controller.beginSignup(chosen, email: 'learner@example.com');
        await controller.bindAccount('uid', email: 'learner@example.com');
        expect(accounts, {'uid': saved});
        expect(controller.value, saved);
        expect(controller.hasPendingSignup, isFalse);
      },
    );

    test('finishSignup saves only for the bound account with the sign-up '
        'email', () async {
      final (controller, accounts) = create();
      await controller.bindAccount('uid', email: 'learner@example.com');
      controller.beginSignup(chosen, email: 'learner@example.com');
      await controller.finishSignup();
      expect(accounts, {'uid': chosen});
      expect(controller.hasPendingSignup, isFalse);

      final (other, otherAccounts) = create();
      await other.bindAccount('uid', email: 'other@example.com');
      other.beginSignup(chosen, email: 'learner@example.com');
      await other.finishSignup();
      expect(otherAccounts, isEmpty);
      expect(other.hasPendingSignup, isFalse);
    });

    test('a sign-up finishing while the account is loading saves it once, '
        'for that account, and keeps it on screen', () async {
      final (controller, accounts) = create();
      controller.beginSignup(chosen, email: 'learner@example.com');
      final binding = controller.bindAccount(
        'uid',
        email: 'learner@example.com',
      );
      await controller.finishSignup();
      await binding;
      expect(accounts, {'uid': chosen});
      expect(controller.value, chosen);
    });

    test('a cancelled sign-up is cleared and given to no one', () async {
      final (controller, accounts) = create();
      controller.beginSignup(chosen, email: 'learner@example.com');
      controller.cancelSignup();
      expect(controller.hasPendingSignup, isFalse);
      await controller.bindAccount('uid', email: 'learner@example.com');
      expect(accounts, isEmpty);
    });

    test('without a sign-up, accounts behave as before', () async {
      final (controller, accounts) = create();
      expect(controller.hasPendingSignup, isFalse);
      await controller.bindAccount('new', email: 'a@example.com');
      expect(controller.value, fallback);
      expect(accounts, isEmpty);
      accounts['old'] = saved;
      await controller.bindAccount(null);
      await controller.bindAccount('old', email: 'b@example.com');
      expect(controller.value, saved);
      // No email (e.g. an older session) is fine without a sign-up.
      await controller.bindAccount('new');
      expect(controller.value, fallback);
      await controller.setValue(chosen);
      expect(accounts['new'], chosen);
    });
  });
}
