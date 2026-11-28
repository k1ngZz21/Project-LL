import 'package:flutter/material.dart';

import '../core/startup/startup_progress.dart';
import '../features/auth/auth_gate.dart';
import '../features/auth/auth_gateway.dart';
import 'app_theme.dart';

/// The student interface.
class LearnLiteApp extends StatelessWidget {
  const LearnLiteApp({required this.authGateway, this.startup, super.key});

  final AuthGateway authGateway;

  /// The remaining startup stages (sign-in, profile, role), shown on the
  /// same startup screen until the first real screen opens.
  final StartupProgress? startup;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LearnLite',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: AuthGate(gateway: authGateway, startup: startup),
    );
  }
}
