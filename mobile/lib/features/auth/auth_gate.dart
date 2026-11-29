import 'package:flutter/material.dart';

import '../../admin/data/admin_store.dart';
import '../../admin/learnlite/config.dart';
import '../../core/auth/account_role.dart';
import '../../core/auth/firebase_auth_core.dart';
import '../../app/app_navigation.dart';
import '../../widgets/glass_edge_frame.dart';
import 'auth_gateway.dart';
import 'avatar_creation_screen.dart';
import 'email_verification_screen.dart';
import 'login_screen.dart';
import 'registration_screen.dart';
import 'role_router.dart';
import '../../core/startup/startup_progress.dart';
import '../../widgets/startup_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({
    required this.gateway,
    this.roleClientFactory,
    this.adminStoreFactory,
    this.startup,
    super.key,
  });

  final AuthGateway gateway;

  /// Role detection after sign-in (tests inject fakes). By default it is
  /// used only with the real Firebase gateway and a valid classroom server
  /// address in this build.
  final AccountRoleClient? Function()? roleClientFactory;
  final AdminStore Function()? adminStoreFactory;

  /// Startup stages still to report (sign-in, profile, role) while the first
  /// screen is prepared. Null in tests and after startup.
  final StartupProgress? startup;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate>
    with SingleTickerProviderStateMixin {
  bool _showRegistration = false;

  /// Drives the glass edges between Login and Sign Up (GlassEdgeScope):
  /// 0 = corners closed around the panel, 1 = corners open.
  late final AnimationController _edges = AnimationController(vsync: this);
  bool _switchingPanel = false;
  bool _showOfflineLearning = false;
  String? _profileUid;
  String? _verifiedUid;
  Future<LearnerProfile>? _profileFuture;

  /// The latest profile the learner saved. Kept here instead of replacing
  /// [_profileFuture], because a new future shows the splash for a frame and
  /// rebuilds the whole shell, sending the learner back to Home.
  LearnerProfile? _savedProfile;

  /// Subscribed once. `authStateChanges` returns a new stream on each access,
  /// and passing a new stream to [StreamBuilder] restarts it in the waiting
  /// state: the splash would flash and the app shell would be rebuilt (back
  /// to the Home tab) every time this gate rebuilt, e.g. after a profile save.
  late Stream<AuthSession?> _authStates;

  @override
  void initState() {
    super.initState();
    _authStates = widget.gateway.authStateChanges;
  }

  @override
  void dispose() {
    _edges.dispose();
    super.dispose();
  }

  /// Login <-> Sign Up: the corners open while the form fades, the screens
  /// swap at the open point, then the corners close as the new form fades
  /// in. A request during a switch is ignored, so rapid taps cannot stack
  /// transitions. Reduced motion swaps at once.
  Future<void> _switchPanel(bool showRegistration) async {
    if (_switchingPanel || showRegistration == _showRegistration) return;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) {
      setState(() => _showRegistration = showRegistration);
      return;
    }
    _switchingPanel = true;
    try {
      await _edges.animateTo(
        1,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeIn,
      );
      if (!mounted) return;
      setState(() => _showRegistration = showRegistration);
      await _edges.animateBack(
        0,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOut,
      );
    } on TickerCanceled {
      // The gate was disposed mid-switch.
    } finally {
      _switchingPanel = false;
    }
  }

  /// The Login or Sign Up screen with the shared edge animation, cross-faded
  /// at the swap so the screen change is not a hard cut.
  Widget _authPanel(Widget screen) => GlassEdgeScope(
    animation: _edges,
    child: AnimatedSwitcher(
      duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      child: KeyedSubtree(key: ValueKey(_showRegistration), child: screen),
    ),
  );

  /// Fades (with a very slight scale) from one sign-in state to the next,
  /// e.g. Login to the profile splash to the dashboard, instead of a hard
  /// cut. [kind] names the state: while it stays the same the screen is
  /// updated in place, so its state (and the app shell's) is kept. Purely
  /// visual: the screen shown is decided exactly as before.
  Widget _screen(String kind, Widget child) => AnimatedSwitcher(
    duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? Duration.zero
        : const Duration(milliseconds: 320),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: animation.drive(Tween(begin: 0.985, end: 1)),
        child: child,
      ),
    ),
    child: KeyedSubtree(key: ValueKey(kind), child: child),
  );

  @override
  void didUpdateWidget(covariant AuthGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.gateway != oldWidget.gateway) {
      _authStates = widget.gateway.authStateChanges;
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthSession?>(
      stream: _authStates,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          _startup?.begin(StartupProgress.session);
          return _screen('restoring', _splash('Restoring your sign-in'));
        }
        _startup?.complete(StartupProgress.session);
        if (snapshot.hasError) {
          _startup?.finishRemaining();
          return _screen(
            'auth-error',
            LoginScreen(
              authGateway: widget.gateway,
              initialErrorMessage:
                  'Could not read your sign-in state. Please try again.',
            ),
          );
        }
        if (snapshot.data == null) {
          // Signed out: no profile or role to load. Login or guest opens.
          _startup?.finishRemaining();
          _profileUid = null;
          _verifiedUid = null;
          _profileFuture = null;
          _savedProfile = null;
          if (_showOfflineLearning) {
            return _screen(
              'guest',
              AppShell(
                profile: const LearnerProfile(username: '', fullName: ''),
                authGateway: widget.gateway,
                isGuest: true,
                onSignIn: () => setState(() => _showOfflineLearning = false),
              ),
            );
          }
        }
        if (snapshot.data != null) {
          final session = snapshot.data!;
          if (session.email != null &&
              !session.emailVerified &&
              _verifiedUid != session.uid) {
            // Restricted until verified: no dashboard, no role check.
            _startup?.finishRemaining();
            return _screen(
              'verify:${session.uid}',
              EmailVerificationScreen(
                email: session.email!,
                authGateway: widget.gateway,
                onSignOut: _signOut,
                onVerified: () {
                  if (!mounted) return;
                  setState(() {
                    _verifiedUid = session.uid;
                    _profileUid = session.uid;
                    _profileFuture = widget.gateway.fetchProfile();
                    _savedProfile = null;
                  });
                },
              ),
            );
          }
          if (_profileUid != session.uid) {
            _profileUid = session.uid;
            _profileFuture = widget.gateway.fetchProfile();
            _savedProfile = null;
          }
          return _screen(
            'session:${session.uid}',
            FutureBuilder<LearnerProfile>(
              future: _profileFuture,
              builder: (context, profileSnapshot) {
                if (profileSnapshot.connectionState ==
                    ConnectionState.waiting) {
                  _startup?.begin(StartupProgress.profile);
                  return _screen(
                    'profile-loading',
                    _splash('Loading your profile'),
                  );
                }
                _startup?.complete(StartupProgress.profile);
                if (profileSnapshot.hasError || !profileSnapshot.hasData) {
                  _startup?.finishRemaining();
                  return _screen(
                    'profile-error',
                    _ProfileLoadFailure(
                      message: profileSnapshot.error is AuthFailure
                          ? (profileSnapshot.error as AuthFailure).message
                          : 'Could not load your learner profile.',
                      onRetry: () {
                        setState(() {
                          _profileFuture = widget.gateway.fetchProfile();
                          _savedProfile = null;
                        });
                      },
                      onSignOut: _signOut,
                    ),
                  );
                }
                final profile = _savedProfile ?? profileSnapshot.data!;
                if (!profile.avatarCompleted) {
                  _startup?.finishRemaining();
                  return _screen(
                    'avatar',
                    AvatarCreationScreen(
                      profile: profile,
                      authGateway: widget.gateway,
                      onSaved: (updated) => setState(() {
                        _savedProfile = updated;
                      }),
                      onSignOut: _signOut,
                      // Loads the profile again, which retries restoring a
                      // returning learner's backup from the classroom server.
                      onRetryRestore: () => setState(() {
                        _profileFuture = widget.gateway.fetchProfile();
                        _savedProfile = null;
                      }),
                    ),
                  );
                }
                return _screen(
                  'app',
                  RoleRouter(
                    key: ValueKey('role:${session.uid}'),
                    uid: session.uid,
                    roleClient: _roleClient,
                    adminStoreFactory: _adminStore,
                    startup: _startup,
                    learnerView: AppShell(
                      profile: profile,
                      authGateway: widget.gateway,
                      onProfileUpdated: (updated) => setState(() {
                        _savedProfile = updated;
                      }),
                      onSignOut: _signOut,
                    ),
                  ),
                );
              },
            ),
          );
        }
        // Login and Sign Up share one key: they switch with their own glass
        // edge transition in [_authPanel], not this fade.
        if (_showRegistration) {
          return _screen(
            'auth',
            _authPanel(
              RegistrationScreen(
                authGateway: widget.gateway,
                onLogin: () => _switchPanel(false),
              ),
            ),
          );
        }
        return _screen(
          'auth',
          _authPanel(
            LoginScreen(
              authGateway: widget.gateway,
              onCreateAccount: () => _switchPanel(true),
              onContinueOffline: () =>
                  setState(() => _showOfflineLearning = true),
            ),
          ),
        );
      },
    );
  }

  /// The startup progress while startup is still running, else null.
  StartupProgress? get _startup {
    final startup = widget.startup;
    return startup == null || startup.finished ? null : startup;
  }

  /// The startup screen: with real stage progress during startup, or with
  /// only [status] and an indeterminate bar afterwards.
  Widget _splash(String status) =>
      StartupScreen(progress: _startup, status: '$status…');

  AccountRoleClient? get _roleClient {
    final factory = widget.roleClientFactory;
    if (factory != null) return factory();
    final gateway = widget.gateway;
    if (gateway is! FirebaseAuthGateway || gateway.firebaseAuth == null) {
      return null;
    }
    final config = LearnLiteConfig.fromEnvironment();
    if (config.configurationError != null) return null;
    return AccountRoleClient(
      apiBaseUrl: config.normalizedBaseUrl,
      idToken: gateway.tutorIdToken,
    );
  }

  AdminStore _adminStore() {
    final factory = widget.adminStoreFactory;
    if (factory != null) return factory();
    final auth = (widget.gateway as FirebaseAuthGateway).firebaseAuth!;
    return AdminStore(identity: PluginFirebaseIdentity(auth));
  }

  Future<void> _signOut() async {
    try {
      await widget.gateway.signOut();
      if (mounted) {
        _edges.value = 0;
        setState(() {
          _showRegistration = false;
          _showOfflineLearning = false;
        });
      }
    } on AuthFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }
}

class _ProfileLoadFailure extends StatelessWidget {
  const _ProfileLoadFailure({
    required this.message,
    required this.onRetry,
    required this.onSignOut,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 44),
            const SizedBox(height: 16),
            const Text(
              'Your profile could not be loaded.',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 18),
            Wrap(
              spacing: 12,
              children: [
                OutlinedButton(
                  onPressed: onSignOut,
                  child: const Text('Sign out'),
                ),
                FilledButton(
                  onPressed: onRetry,
                  child: const Text('Try again'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
