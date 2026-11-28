import 'package:flutter/material.dart';

import '../features/auth/auth_gate.dart';
import '../features/auth/auth_gateway.dart';
import 'app_theme.dart';

/// The student interface.
class LearnLiteApp extends StatelessWidget {
  const LearnLiteApp({required this.authGateway, super.key});

  final AuthGateway authGateway;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LearnLite',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: AuthGate(gateway: authGateway),
    );
  }
}
