import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

abstract final class FirebaseOptionsConfig {
  static const expectedProjectId = 'learnlite-f1dd5';
  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _messagingSenderId = String.fromEnvironment(
    'FIREBASE_MESSAGING_SENDER_ID',
  );
  static const _projectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
    defaultValue: expectedProjectId,
  );
  static const _authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  static const _iosBundleId = String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID');

  /// The "LearnLite Admin" Web app registered in learnlite-f1dd5. These are
  /// public client identifiers (like google-services.json on Android), not
  /// secrets; access is enforced by Firebase Auth and the LearnLite server.
  /// `--dart-define` values above override them.
  static const webApiKey = 'AIzaSyCKk9-3R9oCsDSGnFSQOyPJJPLPMrZWBZk';
  static const webAppId = '1:593696228310:web:05b9de42c02417eef8da77';
  static const webMessagingSenderId = '593696228310';
  static const webAuthDomain = 'learnlite-f1dd5.firebaseapp.com';

  static String _or(String value, String webDefault) =>
      value.isNotEmpty ? value : (kIsWeb ? webDefault : '');

  static String get apiKey => _or(_apiKey, webApiKey);
  static String get appId => _or(_appId, webAppId);
  static String get messagingSenderId =>
      _or(_messagingSenderId, webMessagingSenderId);
  static String get authDomain => _or(_authDomain, webAuthDomain);

  static String? get configurationError {
    if (_projectId != expectedProjectId) {
      return 'Firebase project ID must be $expectedProjectId. Check the LearnLite build configuration.';
    }
    if (apiKey.isEmpty || appId.isEmpty || messagingSenderId.isEmpty) {
      return 'Firebase Android client options are missing. Obtain the API key, Android app ID, and project number from Firebase Console for com.innobytes.learnlite.';
    }
    if (kIsWeb && authDomain.isEmpty) {
      return 'Firebase web auth domain is missing from the LearnLite configuration.';
    }
    return null;
  }

  static bool get isConfigured => configurationError == null;

  static bool matches(FirebaseOptions options) =>
      _projectId == expectedProjectId &&
      options.projectId == expectedProjectId &&
      (apiKey.isEmpty || options.apiKey == apiKey) &&
      (appId.isEmpty || options.appId == appId) &&
      (messagingSenderId.isEmpty ||
          options.messagingSenderId == messagingSenderId) &&
      (authDomain.isEmpty || options.authDomain == authDomain) &&
      (_iosBundleId.isEmpty || options.iosBundleId == _iosBundleId);

  static FirebaseOptions get current => FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    messagingSenderId: messagingSenderId,
    projectId: expectedProjectId,
    authDomain: authDomain.isEmpty ? null : authDomain,
    iosBundleId: _iosBundleId.isEmpty ? null : _iosBundleId,
  );
}
