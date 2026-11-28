import 'package:flutter/widgets.dart';

import '../app/learnlite_app.dart';
import '../features/auth/auth_gateway.dart';

/// Android (and other native builds): the student interface, with SQLite,
/// offline content and the AI Tutor.
Future<Widget> buildEntryApp() async =>
    LearnLiteApp(authGateway: await FirebaseAuthGateway.initialize());
