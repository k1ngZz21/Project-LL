import 'package:flutter/material.dart';

import '../core/connectivity/connectivity_monitor.dart';
import '../core/learning_experience/learning_experience.dart';
import '../core/localization/app_language.dart';
import '../core/startup/startup_progress.dart';
import '../features/auth/auth_gate.dart';
import '../features/auth/auth_gateway.dart';
import '../features/connectivity/connectivity_status.dart';
import 'app_theme.dart';

/// The student interface.
class LearnLiteApp extends StatefulWidget {
  const LearnLiteApp({
    required this.authGateway,
    this.startup,
    this.connectivity,
    this.experience,
    this.language,
    super.key,
  });

  final AuthGateway authGateway;

  /// The remaining startup stages (sign-in, profile, role), shown on the
  /// same startup screen until the first real screen opens.
  final StartupProgress? startup;

  /// The app's one Online / Limited / Offline source. Null (tests): no
  /// status indicator and no connection messages.
  final ConnectivityMonitor? connectivity;

  /// Standard or Easy Mode. Null: a controller backed by this device's
  /// preferences is created.
  final LearningExperienceController? experience;

  /// English, Cebuano or Filipino. Null: a controller backed by this
  /// device's preferences is created.
  final LanguageController? language;

  @override
  State<LearnLiteApp> createState() => _LearnLiteAppState();
}

class _LearnLiteAppState extends State<LearnLiteApp> {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  late final LearningExperienceController _experience;
  late final bool _ownsExperience;
  late final LanguageController _language;
  late final bool _ownsLanguage;

  @override
  void initState() {
    super.initState();
    _ownsExperience = widget.experience == null;
    _experience = widget.experience ?? LearningExperienceController();
    if (_ownsExperience) _experience.loadDeviceDefault();
    _ownsLanguage = widget.language == null;
    _language = widget.language ?? LanguageController();
    if (_ownsLanguage) _language.loadDeviceDefault();
  }

  @override
  void dispose() {
    if (_ownsExperience) _experience.dispose();
    if (_ownsLanguage) _language.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final monitor = widget.connectivity;
    // The scopes sit above MaterialApp so every route, dialog and sheet
    // sees the same experience and language, and a change applies at once
    // everywhere. Language and experience are independent of each other.
    return LanguageScope(
      controller: _language,
      child: LearningExperienceScope(
        controller: _experience,
        child: ListenableBuilder(
          listenable: _experience,
          builder: (context, _) => MaterialApp(
            title: 'LearnLite',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.forExperience(_experience.experience),
            scaffoldMessengerKey: _messengerKey,
            builder: (context, child) {
              Widget content = _ExperienceTextScale(
                presentation: _experience.presentation,
                child: child ?? const SizedBox.shrink(),
              );
              if (monitor != null) {
                content = ConnectivityScope(
                  monitor: monitor,
                  child: ConnectivityAnnouncer(
                    monitor: monitor,
                    messengerKey: _messengerKey,
                    child: content,
                  ),
                );
              }
              return content;
            },
            home: AuthGate(
              gateway: widget.authGateway,
              startup: widget.startup,
            ),
          ),
        ),
      ),
    );
  }
}

/// Applies the experience's text boost on top of the Android text size.
class _ExperienceTextScale extends StatelessWidget {
  const _ExperienceTextScale({required this.presentation, required this.child});

  final ExperiencePresentation presentation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scaler = presentation.scaleText(media.textScaler);
    if (scaler == media.textScaler) return child;
    return MediaQuery(
      data: media.copyWith(textScaler: scaler),
      child: child,
    );
  }
}
