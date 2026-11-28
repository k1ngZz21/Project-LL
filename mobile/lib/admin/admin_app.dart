import 'package:flutter/material.dart';

import '../core/auth/firebase_auth_core.dart';
import 'data/admin_store.dart';
import 'glassy/glassy.dart';
import 'screens/admin_shell.dart';
import 'screens/login_screen.dart';

/// Starts the admin interface on the shared Firebase Authentication.
Future<AdminStore> createAdminStore() async {
  final (:auth, :error) = await LearnLiteFirebase.initializeAuth();
  return AdminStore(
    identity: auth == null ? null : PluginFirebaseIdentity(auth),
    identityError: error,
  );
}

/// The LearnLite admin interface (the web build of this app). It has exactly
/// two destinations: the login screen and the admin interface
/// ([AdminShell]); there is no route into the student interface. The admin
/// interface is shown only in [AdminAuthState.authenticated], which the
/// store enters after the backend accepted the administrator and the session.
class AdminApp extends StatefulWidget {
  const AdminApp({super.key, required this.store});

  final AdminStore store;

  @override
  State<AdminApp> createState() => _AdminAppState();
}

class _AdminAppState extends State<AdminApp> {
  @override
  void initState() {
    super.initState();
    // Resume a stored session if the backend still accepts it.
    widget.store.restore();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return MaterialApp(
      title: 'LearnLite Admin',
      debugShowCheckedModeBanner: false,
      theme: glassyTheme(),
      builder: (context, child) => GlassBackground(child: child!),
      home: ListenableBuilder(
        listenable: store,
        builder: (context, _) => AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          child: switch (store.authState) {
            AdminAuthState.initializing => const _RestoringScreen(key: ValueKey('restoring')),
            AdminAuthState.authenticated when store.signedIn =>
              AdminShell(key: const ValueKey('shell'), store: store),
            _ => LoginScreen(key: const ValueKey('login'), store: store),
          },
        ),
      ),
    );
  }
}

/// Shown while a stored session is checked with Firebase and the backend.
class _RestoringScreen extends StatelessWidget {
  const _RestoringScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: GlassPanel(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BrandMark(size: 56),
              SizedBox(height: 18),
              Text('LearnLite Admin', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              SizedBox(height: 14),
              SizedBox(width: 160, child: LinearProgressIndicator(minHeight: 2)),
              SizedBox(height: 10),
              Text('Checking your session…', style: TextStyle(color: GlassTokens.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}
