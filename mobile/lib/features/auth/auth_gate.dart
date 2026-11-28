import 'package:flutter/material.dart';

import '../../admin/data/admin_store.dart';
import '../../admin/learnlite/config.dart';
import '../../app/app_colors.dart';
import '../../core/auth/account_role.dart';
import '../../core/auth/firebase_auth_core.dart';
import '../../app/app_navigation.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/glass_edge_frame.dart';
import '../../widgets/learnlite_brand_mark.dart';
import 'auth_gateway.dart';
import 'avatar_creation_screen.dart';
import 'email_verification_screen.dart';
import 'login_screen.dart';
import 'registration_screen.dart';
import 'role_router.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({
    required this.gateway,
    this.roleClientFactory,
    this.adminStoreFactory,
    super.key,
  });

  final AuthGateway gateway;

  /// Role detection after sign-in (tests inject fakes). By default it is
  /// used only with the real Firebase gateway and a valid classroom server
  /// address in this build.
  final AccountRoleClient? Function()? roleClientFactory;
  final AdminStore Function()? adminStoreFactory;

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
          return const _LearnLiteSplash();
        }
        if (snapshot.hasError) {
          return LoginScreen(
            authGateway: widget.gateway,
            initialErrorMessage:
                'Could not read your sign-in state. Please try again.',
          );
        }
        if (snapshot.data == null) {
          _profileUid = null;
          _verifiedUid = null;
          _profileFuture = null;
          _savedProfile = null;
          if (_showOfflineLearning) {
            return AppShell(
              profile: const LearnerProfile(username: '', fullName: ''),
              authGateway: widget.gateway,
              isGuest: true,
              onSignIn: () => setState(() => _showOfflineLearning = false),
            );
          }
        }
        if (snapshot.data != null) {
          final session = snapshot.data!;
          if (session.email != null &&
              !session.emailVerified &&
              _verifiedUid != session.uid) {
            return EmailVerificationScreen(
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
            );
          }
          if (_profileUid != session.uid) {
            _profileUid = session.uid;
            _profileFuture = widget.gateway.fetchProfile();
            _savedProfile = null;
          }
          return FutureBuilder<LearnerProfile>(
            future: _profileFuture,
            builder: (context, profileSnapshot) {
              if (profileSnapshot.connectionState == ConnectionState.waiting) {
                return const _LearnLiteSplash();
              }
              if (profileSnapshot.hasError || !profileSnapshot.hasData) {
                return _ProfileLoadFailure(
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
                );
              }
              final profile = _savedProfile ?? profileSnapshot.data!;
              if (!profile.avatarCompleted) {
                return AvatarCreationScreen(
                  profile: profile,
                  authGateway: widget.gateway,
                  onSaved: (updated) => setState(() {
                    _savedProfile = updated;
                  }),
                  onSignOut: _signOut,
                );
              }
              return RoleRouter(
                key: ValueKey('role:${session.uid}'),
                uid: session.uid,
                roleClient: _roleClient,
                adminStoreFactory: _adminStore,
                learnerView: AppShell(
                  profile: profile,
                  authGateway: widget.gateway,
                  onProfileUpdated: (updated) => setState(() {
                    _savedProfile = updated;
                  }),
                  onSignOut: _signOut,
                ),
              );
            },
          );
        }
        if (_showRegistration) {
          return _authPanel(
            RegistrationScreen(
              authGateway: widget.gateway,
              onLogin: () => _switchPanel(false),
            ),
          );
        }
        return _authPanel(
          LoginScreen(
            authGateway: widget.gateway,
            onCreateAccount: () => _switchPanel(true),
            onContinueOffline: () =>
                setState(() => _showOfflineLearning = true),
          ),
        );
      },
    );
  }

  AccountRoleClient? get _roleClient {
    final factory = widget.roleClientFactory;
    if (factory != null) return factory();
    final gateway = widget.gateway;
    if (gateway is! FirebaseAuthGateway || gateway.firebaseAuth == null) return null;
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

class _LearnLiteSplash extends StatelessWidget {
  const _LearnLiteSplash();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const DecorativeBorder(height: 12),
                const SizedBox(height: 32),
                const LearnLiteBrandMark(size: 76),
                const SizedBox(height: 16),
                Text(
                  'LearnLite',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Preparing your learning space…'),
                const SizedBox(height: 24),
                const CircularProgressIndicator(color: AppColors.primary),
                const SizedBox(height: 32),
                const DecorativeBorder(height: 12),
              ],
            ),
          ),
        ),
      ),
    ),
  );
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
