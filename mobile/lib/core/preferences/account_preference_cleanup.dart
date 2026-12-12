import 'package:shared_preferences/shared_preferences.dart';

import '../learning_experience/learning_experience.dart';
import '../localization/app_language.dart';
import '../privacy_notice.dart';

/// The SharedPreferences keys that belong to one account: its language,
/// learning mode and tips, privacy notice acknowledgment, cached
/// announcements and unsent security reports. Device-wide keys (the
/// language and mode shown before sign-in) are not included.
///
/// Keep this in step with every per-account key (see
/// test/account_preference_cleanup_test.dart).
bool isAccountPreferenceKey(String key, String uid) =>
    key == SharedPreferencesLanguageStore.accountKey(uid) ||
    key == SharedPreferencesExperienceStore.accountKey(uid) ||
    key.startsWith('learning_experience.tip.$uid.') ||
    key == PrivacyNoticeStore.accountKey(uid) ||
    key == 'server_notifications:$uid' ||
    key == 'pending_security_reports:$uid';

/// Removes a deleted account's settings from this device. Only keys that
/// match [uid] exactly are removed; other accounts keep theirs.
Future<void> forgetAccountPreferences(String uid) async {
  if (uid.trim().isEmpty) {
    throw ArgumentError.value(uid, 'uid', 'an account is required');
  }
  final preferences = await SharedPreferences.getInstance();
  for (final key in preferences.getKeys().toList()) {
    if (isAccountPreferenceKey(key, uid)) await preferences.remove(key);
  }
}
