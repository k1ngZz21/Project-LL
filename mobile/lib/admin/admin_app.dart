import 'package:flutter/material.dart';

import '../core/auth/firebase_auth_core.dart';
import 'data/admin_store.dart';
import 'glassy/glassy.dart';
import 'screens/admin_shell.dart';
import 'screens/login_screen.dart';
import '../core/startup/startup_progress.dart';
import '../widgets/startup_screen.dart';

/// Starts the admin interface on the shared Firebase Authentication.
Future<AdminStore> createAdminStore({StartupProgress? progress}) async {
  progress?.begin(StartupProgress.firebase);
  final (:auth, :error) = await LearnLiteFirebase.initializeAuth();
  progress?.complete(StartupProgress.firebase);
  if (error != null) progress?.note('Sign-in is unavailable: $error');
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
  const AdminApp({super.key, required this.store, this.startup});

  final AdminStore store;

  /// The remaining startup stage (checking a saved session).
  final StartupProgress? startup;

  @override
  State<AdminApp> createState() => _AdminAppState();
}

class _AdminAppState extends State<AdminApp> {
  @override
  void initState() {
    super.initState();
    // Resume a stored session if the backend still accepts it.
    widget.startup?.begin(StartupProgress.session);
    widget.store.addListener(_onStore);
    widget.store.restore();
    _onStore();
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStore);
    super.dispose();
  }

  /// The session check is done once restore() settles (dashboard, login,
  /// or an error with Retry on the login screen).
  void _onStore() {
    if (!widget.store.busy) widget.startup?.complete(StartupProgress.session);
  }

  bool get _starting {
    final startup = widget.startup;
    return startup != null && !startup.finished && widget.store.busy;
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
            _ when _starting || store.authState == AdminAuthState.initializing => StartupScreen(
                key: const ValueKey('restoring'),
                title: 'LearnLite Admin',
                progress: _starting ? widget.startup : null,
                status: 'Checking your session…',
              ),
            AdminAuthState.authenticated when store.signedIn =>
              AdminShell(key: const ValueKey('shell'), store: store),
            _ => LoginScreen(key: const ValueKey('login'), store: store),
          },
        ),
      ),
    );
  }
}
