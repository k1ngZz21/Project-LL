import 'package:flutter/widgets.dart';

import '../app/learnlite_app.dart';
import '../app/startup_app.dart';
import '../core/startup/startup_progress.dart';
import '../features/auth/auth_gateway.dart';

/// Android (and other native builds): the student interface, with SQLite,
/// offline content and the AI Tutor. Startup runs behind the startup screen.
Future<Widget> buildEntryApp() async => StartupApp<AuthGateway>(
      progress: StartupProgress.student(),
      initialize: (progress) => FirebaseAuthGateway.initialize(progress: progress),
      builder: (gateway, progress) => LearnLiteApp(authGateway: gateway, startup: progress),
    );
