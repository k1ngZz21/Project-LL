import 'package:flutter/widgets.dart';

import '../app/learnlite_app.dart';
import '../app/startup_app.dart';
import '../core/startup/startup_progress.dart';
import '../features/auth/auth_gateway.dart';

/// The student interface (SQLite, offline content and the AI Tutor), shared
/// by the Android build and the web build. Startup runs behind the startup
/// screen.
Widget buildStudentApp() => StartupApp<AuthGateway>(
      progress: StartupProgress.student(),
      initialize: (progress) => FirebaseAuthGateway.initialize(progress: progress),
      builder: (gateway, progress) => LearnLiteApp(authGateway: gateway, startup: progress),
    );
