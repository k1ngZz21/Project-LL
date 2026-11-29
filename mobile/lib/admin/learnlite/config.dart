import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode;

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
    this.allowLanHttp = false,
    bool? strictHttp,
  }) : _releaseNative = strictHttp;

  /// The web admin defaults to the server on the same computer. The student
  /// build has no default: it uses the classroom computer's address given at
  /// build time (the same value the AI Tutor uses).
  factory LearnLiteConfig.fromEnvironment() => LearnLiteConfig(
        apiBaseUrl: resolveApiBaseUrl(_apiBaseUrl, isWeb: kIsWeb, pageUri: Uri.base),
        firebaseProjectId: const String.fromEnvironment(
          'FIREBASE_PROJECT_ID',
          defaultValue: expectedProjectId,
        ),
        allowLanHttp: const bool.fromEnvironment('LEARNLITE_ALLOW_LAN_HTTP'),
      );

  static const _apiBaseUrl = String.fromEnvironment('LEARNLITE_API_BASE_URL');

  /// `LEARNLITE_API_BASE_URL=same-origin` makes a web build call the server
  /// it was loaded from (for example the admin served next to the API on
  /// Vercel), so one build works on every Preview and Production address
  /// without CORS. Native builds have no page origin and treat it as unset.
  static const sameOrigin = 'same-origin';

  /// [webDefault] is used on the web when nothing is defined: the admin
  /// falls back to the server on the same computer; the student Tutor and
  /// sync stay unconfigured, as on a phone.
  static String resolveApiBaseUrl(
    String defined, {
    required bool isWeb,
    required Uri pageUri,
    String webDefault = 'http://127.0.0.1:8000',
  }) {
    if (defined == sameOrigin) return isWeb ? pageUri.origin : '';
    if (defined.isNotEmpty) return defined;
    return isWeb ? webDefault : '';
  }

  /// Release builds on a phone allow plain HTTP only to a private IPv4
  /// address, and only with `LEARNLITE_ALLOW_LAN_HTTP=true` (same rule as
  /// the AI Tutor). The web admin is served next to its server.
  final bool allowLanHttp;
  final bool? _releaseNative;
  bool get _strictHttp => _releaseNative ?? (!kIsWeb && kReleaseMode);

  static bool isPrivateNetworkAddress(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part);
      if (value == null || value < 0 || value > 255 || part != '$value') return false;
      octets.add(value);
    }
    return octets[0] == 10 ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 192 && octets[1] == 168);
  }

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
    if (apiBaseUrl.trim().isEmpty) {
      return 'The classroom server is not configured in this build (LEARNLITE_API_BASE_URL).';
    }
    final uri = Uri.tryParse(apiBaseUrl);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
      return 'LEARNLITE_API_BASE_URL must be an http(s) address, for example http://127.0.0.1:8000.';
    }
    if (_strictHttp && uri.isScheme('http') && !(allowLanHttp && isPrivateNetworkAddress(uri.host))) {
      return 'The classroom server must use HTTPS, or a private network address '
          'in a build made with LEARNLITE_ALLOW_LAN_HTTP=true.';
    }
    return null;
  }
}
