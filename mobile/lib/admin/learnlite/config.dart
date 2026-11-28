import '../../firebase_options.dart';

/// Connection settings for the LearnLite backend used by the admin interface.
/// Firebase itself is configured once for the whole app in
/// `firebase_options.dart`.
///
/// Values come from `--dart-define` at build/run time, for example:
///
/// ```
/// flutter run -d chrome --web-port 5000 \
///   --dart-define=LEARNLITE_API_BASE_URL=http://127.0.0.1:8000
/// ```
class LearnLiteConfig {
  const LearnLiteConfig({
    required this.apiBaseUrl,
    this.firebaseProjectId = expectedProjectId,
  });

  factory LearnLiteConfig.fromEnvironment() => const LearnLiteConfig(
        apiBaseUrl: String.fromEnvironment(
          'LEARNLITE_API_BASE_URL',
          defaultValue: 'http://127.0.0.1:8000',
        ),
        firebaseProjectId: String.fromEnvironment(
          'FIREBASE_PROJECT_ID',
          defaultValue: expectedProjectId,
        ),
      );

  /// The Firebase project LearnLite accounts live in.
  static const expectedProjectId = FirebaseOptionsConfig.expectedProjectId;

  final String apiBaseUrl;
  final String firebaseProjectId;

  /// Base URL without a trailing slash.
  String get normalizedBaseUrl => apiBaseUrl.endsWith('/')
      ? apiBaseUrl.substring(0, apiBaseUrl.length - 1)
      : apiBaseUrl;

  /// A message explaining what is missing, or null when ready to sign in.
  String? get configurationError {
    if (firebaseProjectId != expectedProjectId) {
      return 'FIREBASE_PROJECT_ID must be $expectedProjectId (LearnLite).';
    }
    final uri = Uri.tryParse(apiBaseUrl);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
      return 'LEARNLITE_API_BASE_URL must be an http(s) address, for example http://127.0.0.1:8000.';
    }
    return null;
  }
}
