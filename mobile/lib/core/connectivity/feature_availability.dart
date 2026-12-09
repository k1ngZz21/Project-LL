import 'package:flutter/foundation.dart';

import 'connectivity_monitor.dart';

/// The LearnLite features whose availability depends (or must be shown not
/// to depend) on the connection.
enum LearnLiteFeature {
  lessons('Lessons'),
  quizzes('Quizzes'),
  dictionary('Dictionary'),
  downloadedPdfs('Downloaded PDFs'),
  localProgress('Saved progress'),
  aiTutor('AI Tutor (classroom computer)'),
  lessonUpdates('New lessons from the classroom server'),
  signIn('Signing in to a new account'),
  cloudBackup('Online backup');

  const LearnLiteFeature(this.label);

  final String label;

  /// Kept on the phone: available whatever the connection.
  bool get isLocal => switch (this) {
    lessons || quizzes || dictionary || downloadedPdfs || localProgress => true,
    _ => false,
  };
}

enum FeatureState { available, unavailable, checking }

@immutable
class FeatureStatus {
  const FeatureStatus(this.state, this.reason);

  final FeatureState state;

  /// One short sentence for the learner.
  final String reason;

  bool get isAvailable => state == FeatureState.available;
}

/// Which features can work for a [ConnectivitySnapshot].
///
/// A feature is only reported available when the service it needs answered
/// its own check: having the Internet never makes the classroom server or
/// Firebase count as available by itself. Local features are always
/// available, so learners can study with no connection and with the
/// classroom server down.
abstract final class FeatureAvailability {
  static FeatureStatus of(
    LearnLiteFeature feature,
    ConnectivitySnapshot snapshot,
  ) {
    if (feature.isLocal) {
      return const FeatureStatus(
        FeatureState.available,
        'Saved on this phone; works offline.',
      );
    }
    return switch (feature) {
      LearnLiteFeature.aiTutor => _server(
        snapshot.classroomServer,
        available:
            'The classroom computer answers. The Tutor checks its AI when '
            'you open it.',
      ),
      LearnLiteFeature.lessonUpdates => _server(
        snapshot.classroomServer,
        available: 'The classroom computer answers.',
      ),
      LearnLiteFeature.signIn ||
      LearnLiteFeature.cloudBackup => _firebase(snapshot),
      _ => throw StateError('unreachable'),
    };
  }

  /// Every feature, in [LearnLiteFeature] order.
  static Map<LearnLiteFeature, FeatureStatus> all(
    ConnectivitySnapshot snapshot,
  ) => {
    for (final feature in LearnLiteFeature.values)
      feature: of(feature, snapshot),
  };

  static FeatureStatus _server(
    Reachability server, {
    required String available,
  }) => switch (server) {
    Reachability.reachable => FeatureStatus(FeatureState.available, available),
    Reachability.unknown => const FeatureStatus(
      FeatureState.checking,
      'Checking the classroom computer...',
    ),
    Reachability.notConfigured => const FeatureStatus(
      FeatureState.unavailable,
      'This phone is not set up for a classroom computer.',
    ),
    Reachability.unreachable => const FeatureStatus(
      FeatureState.unavailable,
      'The classroom computer cannot be reached over the Internet or the '
      'classroom Wi-Fi.',
    ),
  };

  static FeatureStatus _firebase(ConnectivitySnapshot snapshot) =>
      switch (snapshot.firebase) {
        Reachability.reachable => const FeatureStatus(
          FeatureState.available,
          'Firebase answers.',
        ),
        Reachability.unknown => const FeatureStatus(
          FeatureState.checking,
          'Checking Firebase...',
        ),
        Reachability.notConfigured => const FeatureStatus(
          FeatureState.unavailable,
          'Online accounts are not set up in this build.',
        ),
        Reachability.unreachable =>
          snapshot.internet == Reachability.reachable
              ? const FeatureStatus(
                  FeatureState.unavailable,
                  'Firebase cannot be reached right now.',
                )
              : const FeatureStatus(
                  FeatureState.unavailable,
                  'Needs the Internet. Your progress stays saved on this '
                  'phone.',
                ),
      };
}
