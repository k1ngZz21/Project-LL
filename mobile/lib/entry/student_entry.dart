import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';

import '../app/learnlite_app.dart';
import '../app/startup_app.dart';
import '../core/app_log.dart';
import '../core/connectivity/connectivity_monitor.dart';
import '../core/startup/startup_progress.dart';
import '../features/auth/auth_gateway.dart';
import '../features/tutor/tutor_gateway.dart';

/// The student interface (SQLite, offline content and the AI Tutor), shared
/// by the Android build and the web build. Startup runs behind the startup
/// screen.
Widget buildStudentApp() =>
    StartupApp<({AuthGateway gateway, ConnectivityMonitor connectivity})>(
      progress: StartupProgress.student(),
      initialize: (progress) async {
        final gateway = await FirebaseAuthGateway.initialize(
          progress: progress,
        );
        return (gateway: gateway, connectivity: _startConnectivity());
      },
      builder: (value, progress) => LearnLiteApp(
        authGateway: value.gateway,
        startup: progress,
        connectivity: value.connectivity,
      ),
    );

/// The app-wide connection monitor. It checks the classroom computer at
/// the addresses the AI Tutor would use, and Firebase only when this build
/// set it up. It never blocks startup: the first check runs in the
/// background.
ConnectivityMonitor _startConnectivity() {
  var serverAddresses = const <String>[];
  try {
    final tutor = OllamaTutorGateway(idTokenProvider: () async => null);
    serverAddresses = tutor.usableServerAddresses;
    tutor.close();
  } on Object catch (error) {
    appLog('LearnLite: classroom address unavailable (${error.runtimeType})');
  }
  return ConnectivityMonitor.forDevice(
    serverAddresses: serverAddresses,
    firebaseConfigured: Firebase.apps.isNotEmpty,
  )..start();
}
