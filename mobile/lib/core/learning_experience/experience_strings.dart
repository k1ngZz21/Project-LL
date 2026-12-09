import 'package:flutter/widgets.dart';

import '../localization/app_language.dart';

/// A short how-to shown in Help.
class HelpGuide {
  const HelpGuide({required this.id, required this.title, required this.steps});

  final String id;
  final String title;
  final List<String> steps;
}

/// Learner-facing text for the Learning Experience feature, sign-up and
/// email verification.
///
/// [en] holds the English text. [of] returns them in the learner's
/// interface language, translated through the shared tables in
/// `core/localization` (English when a translation is missing).
class ExperienceStrings {
  const ExperienceStrings({
    required this.sectionTitle,
    required this.sectionDescription,
    required this.standardName,
    required this.standardTitle,
    required this.standardDescription,
    required this.easyName,
    required this.easyTitle,
    required this.easyDescription,
    required this.selectedLabel,
    required this.notSelectedLabel,
    required this.settingsTitle,
    required this.settingsDescription,
    required this.updatedConfirmation,
    required this.createAccountTitle,
    required this.createAccountTitleEasy,
    required this.createAccountSubtitleEasy,
    required this.createAccountButtonEasy,
    required this.verifyTitle,
    required this.verifyTitleEasy,
    required this.verifyIntro,
    required this.verifyIntroEasy,
    required this.verifyStepsTitle,
    required this.verifySteps,
    required this.verifiedButton,
    required this.verifiedSuccess,
    required this.notVerifiedYet,
    required this.notVerifiedYetEasy,
    required this.resendButton,
    required this.resendButtonEasy,
    required this.resendSending,
    required this.resendWait,
    required this.resendWaitEasy,
    required this.resendSent,
    required this.resendSentEasy,
    required this.offlineMessage,
    required this.tryAgainMessage,
    required this.checkingMessage,
    required this.wrongEmailButton,
    required this.backToSignIn,
    required this.signOut,
    required this.helpTooltip,
    required this.helpTitle,
    required this.helpIntro,
    required this.helpChangeExperience,
    required this.helpClose,
    required this.guides,
    required this.welcomeTipTitle,
    required this.welcomeTipBody,
    required this.welcomeTipDismiss,
    required this.quickActionsTitle,
    required this.actionLessons,
    required this.actionLessonsHint,
    required this.actionQuiz,
    required this.actionQuizHint,
    required this.actionDictionary,
    required this.actionDictionaryHint,
    required this.actionTutor,
    required this.actionTutorHint,
    required this.actionProgress,
    required this.actionProgressHint,
  });

  /// English, the source text for every translation.
  static const en = ExperienceStrings(
    sectionTitle: 'Choose Your Learning Experience',
    sectionDescription:
        'Everyone learns differently. Choose the experience that makes '
        'LearnLite comfortable for you.',
    standardName: 'Standard Mode',
    standardTitle: "I'm comfortable using technology",
    standardDescription:
        'I can navigate applications and manage settings on my own.',
    easyName: 'Easy Mode',
    easyTitle: 'I prefer simple instructions',
    easyDescription:
        'Please guide me step by step with larger buttons and easier '
        'instructions.',
    selectedLabel: 'Selected',
    notSelectedLabel: 'Not selected',
    settingsTitle: 'Learning Experience',
    settingsDescription:
        'Change how LearnLite looks and guides you. Your lessons, progress '
        'and account stay the same.',
    updatedConfirmation: 'Your learning experience has been updated.',
    createAccountTitle: 'Create Account',
    createAccountTitleEasy: 'Create my account',
    createAccountSubtitleEasy:
        'Fill in each box below. Then press "Create my account" at the '
        'bottom.',
    createAccountButtonEasy: 'Create my account',
    verifyTitle: 'Verify your email',
    verifyTitleEasy: 'Check your email',
    verifyIntro:
        'Verify {email} before continuing. Open the link in your inbox, or '
        'request a new verification email below.',
    verifyIntroEasy:
        'We sent a message to {email}. Open it and press the link inside to '
        'finish creating your account.',
    verifyStepsTitle: 'How to check your email',
    verifySteps: [
      'Open your email app (for example Gmail) on this phone.',
      'Find the message from LearnLite. If it is not there, look in the '
          'Spam or Promotions folder.',
      'Open the message and press the link inside it.',
      'Come back to LearnLite and press "I\'ve verified my email".',
    ],
    verifiedButton: "I've verified my email",
    verifiedSuccess: 'Email verified. Opening your account…',
    notVerifiedYet:
        'Your email is not verified yet. Open the link in your inbox, then '
        'try again.',
    notVerifiedYetEasy:
        'Your email is not verified yet. Open the message we sent and press '
        'the link inside, then try again.',
    resendButton: 'Resend verification email',
    resendButtonEasy: 'Send the email again',
    resendSending: 'Sending…',
    resendWait: 'You can send it again in {seconds} s',
    resendWaitEasy: 'Wait {seconds} s',
    resendSent: 'A new verification email has been sent.',
    resendSentEasy: 'We sent a new email. Check your inbox.',
    offlineMessage:
        'Check your connection. Connect to Wi-Fi or mobile data, then try '
        'again.',
    tryAgainMessage: 'Something went wrong. Please try again.',
    checkingMessage: 'Checking…',
    wrongEmailButton: 'Wrong email? Start again',
    backToSignIn: 'Back to sign in',
    signOut: 'Sign out',
    helpTooltip: 'Help',
    helpTitle: 'Help',
    helpIntro: 'Choose a topic to see the steps. You can open Help any time.',
    helpChangeExperience:
        'To change between Easy Mode and Standard Mode, open Profile, then '
        'Settings, then Learning Experience.',
    helpClose: 'Close',
    guides: [
      HelpGuide(
        id: 'lesson',
        title: 'How to open a lesson',
        steps: [
          'Press "Lessons" at the bottom of the screen.',
          'Press a topic to see its lessons.',
          'Press a lesson to open it. Read it, then press the button at the '
              'bottom to continue.',
        ],
      ),
      HelpGuide(
        id: 'quiz',
        title: 'How to answer a quiz',
        steps: [
          'Press "Quiz" at the bottom of the screen.',
          'Read the question and press the answer you think is right.',
          'Press "Check answer". LearnLite shows if it was right.',
          'Press "Next question" to go on.',
        ],
      ),
      HelpGuide(
        id: 'dictionary',
        title: 'How to use the dictionary',
        steps: [
          'Press "Lessons" at the bottom, then press "Dictionary".',
          'Type a word in English or Subanen in the search box.',
          'Press a word to see its meaning. Words marked "Pending review" '
              'are still being checked.',
        ],
      ),
      HelpGuide(
        id: 'tutor',
        title: 'How to use the AI Tutor',
        steps: [
          'Press the speech-bubble button at the top of the screen.',
          'Type your question, then press send.',
          'The Tutor needs the classroom computer. If it is not reachable, '
              'your lessons still work.',
        ],
      ),
      HelpGuide(
        id: 'progress',
        title: 'How to see your progress',
        steps: [
          'Press "Progress" at the bottom of the screen.',
          'You can see your lessons, quiz scores, XP and streak there.',
        ],
      ),
    ],
    welcomeTipTitle: 'Need help?',
    welcomeTipBody:
        'Press the Help button (?) at the top of the screen any time to see '
        'how to use LearnLite.',
    welcomeTipDismiss: 'Got it',
    quickActionsTitle: 'What would you like to do?',
    actionLessons: 'Lessons',
    actionLessonsHint: 'Read and learn new words',
    actionQuiz: 'Quiz',
    actionQuizHint: 'Test what you learned',
    actionDictionary: 'Dictionary',
    actionDictionaryHint: 'Look up a word',
    actionTutor: 'AI Tutor',
    actionTutorHint: 'Ask a question',
    actionProgress: 'My progress',
    actionProgressHint: 'See how far you have come',
  );

  static final _translated = <AppLanguage, ExperienceStrings>{};

  /// The strings in the learner's chosen interface language.
  static ExperienceStrings of(BuildContext context) {
    final translator = context.translator;
    if (translator.isEnglish) return en;
    return _translated.putIfAbsent(
      translator.language,
      () => en.translated(translator.call),
    );
  }

  /// These strings in another language. Each English string is looked up
  /// in the app's translation tables; a missing one stays English.
  ExperienceStrings translated(String Function(String english) t) =>
      ExperienceStrings(
        sectionTitle: t(sectionTitle),
        sectionDescription: t(sectionDescription),
        standardName: t(standardName),
        standardTitle: t(standardTitle),
        standardDescription: t(standardDescription),
        easyName: t(easyName),
        easyTitle: t(easyTitle),
        easyDescription: t(easyDescription),
        selectedLabel: t(selectedLabel),
        notSelectedLabel: t(notSelectedLabel),
        settingsTitle: t(settingsTitle),
        settingsDescription: t(settingsDescription),
        updatedConfirmation: t(updatedConfirmation),
        createAccountTitle: t(createAccountTitle),
        createAccountTitleEasy: t(createAccountTitleEasy),
        createAccountSubtitleEasy: t(createAccountSubtitleEasy),
        createAccountButtonEasy: t(createAccountButtonEasy),
        verifyTitle: t(verifyTitle),
        verifyTitleEasy: t(verifyTitleEasy),
        verifyIntro: t(verifyIntro),
        verifyIntroEasy: t(verifyIntroEasy),
        verifyStepsTitle: t(verifyStepsTitle),
        verifySteps: [for (final step in verifySteps) t(step)],
        verifiedButton: t(verifiedButton),
        verifiedSuccess: t(verifiedSuccess),
        notVerifiedYet: t(notVerifiedYet),
        notVerifiedYetEasy: t(notVerifiedYetEasy),
        resendButton: t(resendButton),
        resendButtonEasy: t(resendButtonEasy),
        resendSending: t(resendSending),
        resendWait: t(resendWait),
        resendWaitEasy: t(resendWaitEasy),
        resendSent: t(resendSent),
        resendSentEasy: t(resendSentEasy),
        offlineMessage: t(offlineMessage),
        tryAgainMessage: t(tryAgainMessage),
        checkingMessage: t(checkingMessage),
        wrongEmailButton: t(wrongEmailButton),
        backToSignIn: t(backToSignIn),
        signOut: t(signOut),
        helpTooltip: t(helpTooltip),
        helpTitle: t(helpTitle),
        helpIntro: t(helpIntro),
        helpChangeExperience: t(helpChangeExperience),
        helpClose: t(helpClose),
        guides: [
          for (final guide in guides)
            HelpGuide(
              id: guide.id,
              title: t(guide.title),
              steps: [for (final step in guide.steps) t(step)],
            ),
        ],
        welcomeTipTitle: t(welcomeTipTitle),
        welcomeTipBody: t(welcomeTipBody),
        welcomeTipDismiss: t(welcomeTipDismiss),
        quickActionsTitle: t(quickActionsTitle),
        actionLessons: t(actionLessons),
        actionLessonsHint: t(actionLessonsHint),
        actionQuiz: t(actionQuiz),
        actionQuizHint: t(actionQuizHint),
        actionDictionary: t(actionDictionary),
        actionDictionaryHint: t(actionDictionaryHint),
        actionTutor: t(actionTutor),
        actionTutorHint: t(actionTutorHint),
        actionProgress: t(actionProgress),
        actionProgressHint: t(actionProgressHint),
      );

  final String sectionTitle;
  final String sectionDescription;
  final String standardName;
  final String standardTitle;
  final String standardDescription;
  final String easyName;
  final String easyTitle;
  final String easyDescription;
  final String selectedLabel;
  final String notSelectedLabel;
  final String settingsTitle;
  final String settingsDescription;
  final String updatedConfirmation;
  final String createAccountTitle;
  final String createAccountTitleEasy;
  final String createAccountSubtitleEasy;
  final String createAccountButtonEasy;
  final String verifyTitle;
  final String verifyTitleEasy;

  /// `{email}` is replaced by the address.
  final String verifyIntro;
  final String verifyIntroEasy;
  final String verifyStepsTitle;
  final List<String> verifySteps;
  final String verifiedButton;
  final String verifiedSuccess;
  final String notVerifiedYet;
  final String notVerifiedYetEasy;
  final String resendButton;
  final String resendButtonEasy;
  final String resendSending;

  /// `{seconds}` is replaced by the remaining wait.
  final String resendWait;

  /// Short, so the seconds stay visible on a narrow phone at large text.
  final String resendWaitEasy;
  final String resendSent;
  final String resendSentEasy;
  final String offlineMessage;
  final String tryAgainMessage;
  final String checkingMessage;
  final String wrongEmailButton;
  final String backToSignIn;
  final String signOut;
  final String helpTooltip;
  final String helpTitle;
  final String helpIntro;
  final String helpChangeExperience;
  final String helpClose;
  final List<HelpGuide> guides;
  final String welcomeTipTitle;
  final String welcomeTipBody;
  final String welcomeTipDismiss;
  final String quickActionsTitle;
  final String actionLessons;
  final String actionLessonsHint;
  final String actionQuiz;
  final String actionQuizHint;
  final String actionDictionary;
  final String actionDictionaryHint;
  final String actionTutor;
  final String actionTutorHint;
  final String actionProgress;
  final String actionProgressHint;
}
