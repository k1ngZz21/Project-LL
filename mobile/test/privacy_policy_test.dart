import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/core/localization/translations_ceb.dart';
import 'package:learnlite/core/localization/translations_fil.dart';
import 'package:learnlite/core/preferences/account_preference_cleanup.dart';
import 'package:learnlite/core/privacy_notice.dart';
import 'package:learnlite/core/privacy_policy.dart';
import 'package:learnlite/features/privacy/privacy_notice_screen.dart';
import 'package:learnlite/features/privacy/privacy_policy_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Privacy Policy text', () {
    final english = <String>[
      privacyPolicyDraftNote,
      privacySummaryTitle,
      privacySummaryDescription,
      for (final (_, title, body) in privacySummaryPoints) ...[title, body],
      for (final (heading, body) in privacyPolicySections) ...[heading, body],
      'Privacy Policy',
      'Read the full Privacy Policy',
      'Read the Privacy Policy',
      'I acknowledge that I have read the LearnLite Privacy Notice.',
      'Confirm that you have read the Privacy Notice to continue.',
    ];

    test('every line is translated into Cebuano and Filipino', () {
      final missing = [
        for (final text in english)
          if ((cebuanoTranslations[text] ?? '').isEmpty ||
              (filipinoTranslations[text] ?? '').isEmpty)
            text,
      ];
      expect(missing, isEmpty);
    });

    test('placeholders stay marked, in every language, while it is a draft',
        () {
      final placeholders = [
        for (final (_, body) in privacyPolicySections)
          if (body.contains('[To be confirmed:')) body,
      ];
      if (privacyPolicyIsDraft) {
        expect(placeholders, isNotEmpty);
        for (final body in placeholders) {
          expect(cebuanoTranslations[body], contains('[Kumpirmahon pa:'));
          expect(filipinoTranslations[body], contains('[Kukumpirmahin pa:'));
        }
      } else {
        expect(placeholders, isEmpty, reason: 'a final policy has no gaps');
      }
    });

    test('the acknowledgment is not described as consent', () {
      final rights = privacyPolicySections
          .firstWhere((section) => section.$1 == 'Your choices and requests')
          .$2;
      expect(rights, contains('is not agreement to anything else'));
    });
  });

  group('privacy notice shown at the gate', () {
    test('does not claim LearnLite never sees the password', () {
      final text = privacyNoticeSections.map((s) => '${s.$1} ${s.$2}').join(' ');
      expect(text, isNot(contains('never sees')));
      expect(
        text,
        contains(
          'Your password is handled by Firebase Authentication. LearnLite '
          'does not store your password in its database.',
        ),
      );
    });

    test(
      'every line is translated into Cebuano and Filipino',
      () {
        final missing = [
          for (final (heading, body) in privacyNoticeSections)
            for (final text in [heading, body])
              if ((cebuanoTranslations[text] ?? '').isEmpty ||
                  (filipinoTranslations[text] ?? '').isEmpty)
                text,
        ];
        expect(missing, isEmpty);
      },
      // Known gap: the notice body has never been translated. Translations
      // must come from a native speaker, not be invented; remove this skip
      // when they are added.
      skip: 'Needs Cebuano and Filipino translations from a native speaker',
    );
  });

  group('acknowledgment given while signing up', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      const PrivacyNoticeStore().cancelSignup();
    });

    test('is claimed once by the new account with that email', () async {
      const store = PrivacyNoticeStore();
      store.beginSignup(' New@Example.com ');
      expect(await store.acceptedAt('new-uid', email: 'new@example.com'),
          isNotNull);
      // Saved for that account; the sign-up acknowledgment is used up.
      expect(await store.acceptedAt('new-uid'), isNotNull);
      expect(
        await store.acceptedAt('other-uid', email: 'new@example.com'),
        isNull,
      );
    });

    test('is not given to an account with another email', () async {
      const store = PrivacyNoticeStore();
      store.beginSignup('new@example.com');
      expect(
        await store.acceptedAt('existing-uid', email: 'existing@example.com'),
        isNull,
      );
    });

    test('is dropped when sign-up fails', () async {
      const store = PrivacyNoticeStore();
      store
        ..beginSignup('new@example.com')
        ..cancelSignup();
      expect(
        await store.acceptedAt('new-uid', email: 'new@example.com'),
        isNull,
      );
    });

    testWidgets('lets the new account past the gate without asking again',
        (tester) async {
      const store = PrivacyNoticeStore();
      store.beginSignup('new@example.com');
      await tester.pumpWidget(
        const MaterialApp(
          home: PrivacyNoticeGate(
            uid: 'new-uid',
            email: 'new@example.com',
            store: store,
            child: Text('learner view'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('learner view'), findsOneWidget);
    });

    testWidgets('an existing account still sees the gate, with the policy',
        (tester) async {
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: PrivacyNoticeGate(
            uid: 'existing-uid',
            email: 'existing@example.com',
            store: PrivacyNoticeStore(),
            child: Text('learner view'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('privacy-notice-gate')), findsOneWidget);
      final link = find.byKey(const ValueKey('privacy-policy-link'));
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
    });
  });

  group('deleting an account forgets only its settings', () {
    test('another account and the device defaults keep theirs', () async {
      SharedPreferences.setMockInitialValues({
        'app_language.gone': 'ceb',
        'learning_experience.gone': 'easy',
        'learning_experience.tip.gone.first_lesson': true,
        'privacy_notice_accepted:gone': '{}',
        'server_notifications:gone': '[]',
        'pending_security_reports:gone': '[]',
        'app_language.kept': 'fil',
        'learning_experience.kept': 'standard',
        'learning_experience.tip.kept.first_lesson': true,
        'privacy_notice_accepted:kept': '{}',
        'server_notifications:kept': '[]',
        'pending_security_reports:kept': '[]',
        // A UID that starts with the deleted one is another account.
        'app_language.gone2': 'en',
        'privacy_notice_accepted:gone2': '{}',
        'app_language.device': 'ceb',
        'learning_experience.device': 'easy',
      });
      await forgetAccountPreferences('gone');
      final keys = (await SharedPreferences.getInstance()).getKeys();
      expect(keys.where((key) => key.contains('gone') && !key.contains('gone2')),
          isEmpty);
      expect(keys, containsAll([
        'app_language.kept',
        'learning_experience.kept',
        'learning_experience.tip.kept.first_lesson',
        'privacy_notice_accepted:kept',
        'server_notifications:kept',
        'pending_security_reports:kept',
        'app_language.gone2',
        'privacy_notice_accepted:gone2',
        'app_language.device',
        'learning_experience.device',
      ]));
    });

    test('an empty UID is refused', () async {
      SharedPreferences.setMockInitialValues({'app_language.device': 'ceb'});
      expect(() => forgetAccountPreferences(' '), throwsArgumentError);
    });
  });
}
