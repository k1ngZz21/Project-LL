import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// Version of the privacy and security notice. Changing it asks every
/// learner to read and accept the notice again.
const privacyNoticeVersion = '2026-12-10';

/// The privacy and security notice shown in the app (requirement 19).
///
/// Plain facts about what the code does. The wording still needs the
/// project owner's (or Data Protection Officer's) approval: see
/// docs/PRIVACY_NOTICE_DRAFT.md for the open legal items.
const privacyNoticeSections = <(String, String)>[
  (
    'What is kept on your phone',
    'Your learning is saved on this phone: your name and nickname, avatar, '
        'XP, streaks, finished lessons, quiz results, saved words, dictionary '
        'searches and your AI Tutor conversation. Android does not copy it to '
        'the cloud.',
  ),
  (
    'Your account and progress backup',
    'You sign in with an email and password through Google Firebase. '
        'Your password is handled by Firebase Authentication. LearnLite does '
        'not store your password in its database. After your email is '
        'verified, a copy of your progress is kept in your own backup on '
        'Google Cloud Firestore, so it comes back on a new phone. Only you, '
        'signed in, can read it. It does not include your searches or Tutor '
        'conversation.',
  ),
  (
    'What the classroom computer receives',
    'When your phone reaches your classroom computer it sends your sign-in '
        'so the computer knows you are a LearnLite learner. The computer '
        'records when you sign in and out, requests it refused, and the '
        'security reports you send. Your Tutor questions are answered on that '
        'computer, not by an outside AI service. Your teacher can send you '
        'announcements, and the computer records when you open them.',
  ),
  (
    'How your sign-in travels',
    'Sign-in and backup use encrypted connections (HTTPS) to Google. In '
        'the classroom, your phone may reach the classroom computer over the '
        'local Wi-Fi without encryption. Use LearnLite only on your school\'s '
        'or your home\'s trusted Wi-Fi.',
  ),
  (
    'Keeping your account safe',
    'Use a password you do not use anywhere else and do not share it. '
        'Sign out on phones that are not yours. LearnLite and your teacher '
        'will never ask for your password. If an administrator deactivates '
        'your account, LearnLite stops working for it until it is '
        'reactivated.',
  ),
  (
    'If something seems wrong',
    'If someone used your account, a message asked for your password, '
        'your phone was lost, or your information was shown to the wrong '
        'person, report it in Settings > Report a security problem, or tell '
        'your teacher. Reports are read by the LearnLite administrators.',
  ),
  (
    'Deleting your account',
    'In Settings > Delete account. This deletes your online backup, then '
        'your account, and removes your progress from this phone.',
  ),
  (
    'Questions',
    'Ask your teacher or the LearnLite administrator about this notice or '
        'about your information.',
  ),
];

/// When an account accepted the current notice, or null.
class PrivacyNoticeStore {
  const PrivacyNoticeStore();

  static String accountKey(String uid) => 'privacy_notice_accepted:$uid';
  static String _key(String uid) => accountKey(uid);

  /// The sign-up form's acknowledgment, held in memory for the account it
  /// is creating (email, notice version). Only that account claims it, the
  /// first time it reaches the notice gate in this app session; a failed or
  /// abandoned sign-up clears it.
  static ({String email, String version})? _signup;

  /// The learner ticked "I have read the Privacy Notice" while creating the
  /// account for [email].
  void beginSignup(String email) {
    final normalized = email.trim().toLowerCase();
    _signup = normalized.isEmpty
        ? null
        : (email: normalized, version: privacyNoticeVersion);
  }

  void cancelSignup() => _signup = null;

  /// When [uid] acknowledged the current notice, or null. [email] lets the
  /// account just created on this phone claim the sign-up form's
  /// acknowledgment, so it is not asked twice.
  Future<DateTime?> acceptedAt(String uid, {String? email}) async {
    final stored = await _storedAcceptance(uid);
    if (stored != null) return stored;
    final signup = _signup;
    if (signup == null ||
        email == null ||
        email.trim().toLowerCase() != signup.email ||
        signup.version != privacyNoticeVersion) {
      return null;
    }
    _signup = null;
    try {
      await accept(uid);
    } on Object catch (error) {
      appLog('LearnLite: notice acknowledgment not saved (${error.runtimeType})');
      return null;
    }
    return DateTime.now().toUtc();
  }

  Future<DateTime?> _storedAcceptance(String uid) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key(uid));
      if (raw == null) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['version'] != privacyNoticeVersion) {
        return null;
      }
      final at = decoded['at'];
      return at is String ? DateTime.tryParse(at) : null;
    } on Object catch (error) {
      appLog('LearnLite: notice acceptance unreadable (${error.runtimeType})');
      return null;
    }
  }

  Future<void> accept(String uid) async {
    await (await SharedPreferences.getInstance()).setString(
      _key(uid),
      jsonEncode({
        'version': privacyNoticeVersion,
        'at': DateTime.now().toUtc().toIso8601String(),
      }),
    );
  }
}

/// Implemented by gateways whose learners must accept the notice. Test
/// gateways that do not implement it skip the notice.
abstract interface class PrivacyNoticeProvider {
  PrivacyNoticeStore get privacyNotice;
}
