/// The LearnLite Privacy Policy shown in the app (registration, Settings
/// and the privacy notice gate).
///
/// Every statement describes what the code does (audit of 2026-12-12; see
/// docs/PRIVACY_NOTICE_DRAFT.md for the data inventory). Text in
/// "[To be confirmed: …]" must come from the project owner or the Data
/// Protection Officer. While any remains, [privacyPolicyIsDraft] stays
/// `true` and the screen says the policy is a draft: it must not be
/// presented as final. When the owner approves the final text, remove the
/// placeholders, set [privacyPolicyIsDraft] to `false`, and raise
/// `privacyNoticeVersion` so every learner reads it again.
library;

/// `false` only once the owner or DPO has filled in every placeholder.
const privacyPolicyIsDraft = true;

/// Shown at the top of the policy while it is a draft.
const privacyPolicyDraftNote =
    'This policy is a draft. Parts marked "To be confirmed" are still being checked by the people responsible for LearnLite, and the text may change.';

/// The registration summary (title, description, then icon key and text).
const privacySummaryTitle = 'Your privacy matters';
const privacySummaryDescription =
    'LearnLite respects your privacy. Learn how your information is collected, stored, and protected.';
const privacySummaryPoints = <(String, String, String)>[
  (
    'lock',
    'Account Security',
    'Your account information is managed through Firebase Authentication.',
  ),
  (
    'device',
    'Learning Data',
    'Your learning progress is stored on your device and backed up to your personal account once your email is verified.',
  ),
  (
    'shield',
    'Data Protection',
    'We take steps to protect your personal information and prevent unauthorized access.',
  ),
  (
    'person',
    'Your Control',
    'You can learn how to manage your account and request access to or deletion of your personal information.',
  ),
];

/// The full policy: heading and body of each section, in order.
const privacyPolicySections = <(String, String)>[
  (
    'Who we are',
    'LearnLite is a learning app for the Subanen language and culture. [To be confirmed: the organisation responsible for LearnLite and how to contact it about privacy.]',
  ),
  (
    'What this policy covers',
    'The LearnLite Android app, the LearnLite web app, and the classroom computer (server) that your school runs for LearnLite.',
  ),
  (
    'Your account',
    'To create an account you give your full name, a username, your email address and a password. Your email address, password and full name are handled by Google Firebase Authentication, which also records when the account was created and last signed in. Google may also process your IP address and device information to run and protect sign-in. LearnLite does not save your password.',
  ),
  (
    'Your learning',
    'Your username, nickname, avatar, XP, finished lessons, quiz results (including the answers you chose), learned and saved words, a history of your lessons, quizzes and rewards, and your AI Tutor progress are saved on your device.',
  ),
  (
    'Kept only on your device',
    'Your dictionary searches, your AI Tutor conversation and your app settings (language and learning mode) stay on your device. They are not in your online backup.',
  ),
  (
    'Your online progress backup',
    'After your email is verified, a copy of your learning (not your searches, Tutor conversation or app settings) is kept in your own backup on Google Cloud Firestore, so it can be restored on a new or reinstalled device and kept the same on all your devices. It is set up so that only your own signed-in account, with a verified email, can read or change it. [To be confirmed: the region where Google stores the backup.]',
  ),
  (
    'The classroom computer',
    'When your device connects to the classroom computer, it sends your sign-in (your account ID, your email address and whether it is verified). The classroom computer records when you sign in and out, with your IP address and the type of device or browser; requests it refused; security reports you send; and when announcements reach you and when you open them. Administrators can deactivate and reactivate your account.',
  ),
  (
    'AI Tutor',
    'Your Tutor question and the workbook words that match it are sent to the classroom computer, which answers with an AI model running on that computer. The LearnLite server software does not save your questions. An online AI option exists but is turned off. [To be confirmed: who runs the classroom computer.]',
  ),
  (
    'What LearnLite does not use',
    'LearnLite does not use advertising, analytics, crash reporting, push-notification tokens or your location.',
  ),
  (
    'Why we use your information',
    'To create and protect your account, save your learning and show your progress and rewards, restore your progress on another device, answer your Tutor questions, deliver lessons and announcements from your teacher, and look into misuse of accounts. [To be confirmed: the legal basis for each use.]',
  ),
  (
    'Who processes it for us',
    'Google (Firebase Authentication, Cloud Firestore and, for the web app, delivery of the Firebase software) and Cloudflare (hosting of the web app) process information for LearnLite. They may process it outside the Philippines. LearnLite does not sell your information. [To be confirmed: any service used to reach the classroom computer from the Internet, and links to each provider\'s privacy terms.]',
  ),
  (
    'How your information travels and is kept safe',
    'Sign-in, the online backup and the web app use encrypted connections (HTTPS). Depending on how your school set it up, your device may reach the classroom computer over the local Wi-Fi without encryption, so use LearnLite only on trusted Wi-Fi. LearnLite does not add its own encryption to the learning saved on your device; it relies on your device\'s own protection. Android device backups do not include it.',
  ),
  (
    'Browser storage and cookies',
    'The Android app does not use browser cookies. The web app does not set cookies itself. It keeps your sign-in session and your learning in your browser\'s storage (IndexedDB) and your settings in local storage; administrators\' browsers also keep a session marker that is removed when the tab closes. These are needed for the app to work and are not used for tracking. [To be confirmed: whether the web hosting service sets its own security cookie.]',
  ),
  (
    'How long information is kept',
    'On your device: until you delete your account, clear the app\'s data or uninstall the app. Your Firebase account and online backup: until you delete your account. On the classroom computer: sign-in records and refused requests are kept for at least 180 days, and no automatic process deletes them after that yet; security reports and announcement records are kept. [To be confirmed: how long the classroom computer and its backups keep records.]',
  ),
  (
    'Deleting your account',
    'In Settings > Delete account (you need your password and the Internet). This deletes your online backup first, then your account, then your learning and your account settings on that device. Other devices you used keep their own copy until their app data is cleared. Records on the classroom computer are not deleted automatically. [To be confirmed: how to ask for them to be deleted.]',
  ),
  (
    'Your choices and requests',
    'You can see your progress in the app, change your name and avatar in your profile, and delete your account in Settings. Confirming that you have read this policy is not agreement to anything else. [To be confirmed: how to ask for a copy of your information, a correction or deletion, and your rights under the Data Privacy Act of 2012, including complaints to the National Privacy Commission.]',
  ),
  (
    'Children',
    '[To be confirmed: the minimum age to use LearnLite and how a parent or guardian is involved.]',
  ),
  (
    'Changes to this policy',
    'When this policy changes, the app shows the new version and asks you to read it again. [To be confirmed: the date this policy takes effect.]',
  ),
];
