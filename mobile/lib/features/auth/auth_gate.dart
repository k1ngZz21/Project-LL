import 'dart:async';

import 'package:flutter/material.dart';

import '../../admin/data/admin_store.dart';
import '../../admin/learnlite/config.dart';
import '../../core/auth/account_role.dart';
import '../../core/auth/firebase_auth_core.dart';
import '../../core/learning_experience/learning_experience.dart';
import '../../core/privacy_notice.dart';
import '../privacy/privacy_notice_screen.dart';
import '../../app/app_navigation.dart';
import 'auth_gateway.dart';
import 'avatar_creation_screen.dart';
import 'email_verification_screen.dart';
import 'login_screen.dart';
import 'registration_screen.dart';
import 'role_router.dart';
import '../../core/startup/startup_progress.dart';
import '../../widgets/startup_screen.dart';
import '../../core/localization/app_language.dart';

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

class _AuthGateState extends State<AuthGate> {
  bool _showRegistration = false;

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

  /// Login <-> Sign Up. The panel cross-fades (see [_authPanel]); a
  /// repeated request for the panel already shown does nothing.
  void _switchPanel(bool showRegistration) {
    if (showRegistration == _showRegistration) return;
    setState(() => _showRegistration = showRegistration);
  }

  /// The Login or Sign Up screen, cross-faded so the change is not a hard
  /// cut. Reduced motion swaps at once.
  Widget _authPanel(Widget screen) => AnimatedSwitcher(
    duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    child: KeyedSubtree(key: ValueKey(_showRegistration), child: screen),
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
          return _screen(
            'restoring',
            _splash(context.tr('Restoring your sign-in')),
          );
        }
        _startup?.complete(StartupProgress.session);
        // Loads this account's Standard / Easy choice and its interface
        // language. They only change how screens look; nothing below
        // depends on them.
        // The email lets a sign-up choice reach only the account created
        // with that email.
        if (!snapshot.hasError) {
          final session = snapshot.data;
          LearningExperienceScope.controllerOf(context)
              ?.bindAccount(session?.uid, email: session?.email);
          LanguageScope.controllerOf(context)
              ?.bindAccount(session?.uid, email: session?.email);
        }
        if (snapshot.hasError) {
          _startup?.finishRemaining();
          return _screen(
            'auth-error',
            LoginScreen(
              authGateway: widget.gateway,
              initialErrorMessage: context.tr(
                'Could not read your sign-in state. Please try again.',
              ),
            ),
          );
        }
        if (snapshot.data == null) {
          // Signed out: no profile or role to load. Login opens; the app
          // has no guest mode, so nothing opens without an account.
          _startup?.finishRemaining();
          _profileUid = null;
          _verifiedUid = null;
          _profileFuture = null;
          _savedProfile = null;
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
                onChangeEmail: _startAgainWithNewEmail,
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
                    _splash(context.tr('Loading your profile')),
                  );
                }
                _startup?.complete(StartupProgress.profile);
                if (profileSnapshot.hasError || !profileSnapshot.hasData) {
                  _startup?.finishRemaining();
                  return _screen(
                    'profile-error',
                    _ProfileLoadFailure(
                      message: profileSnapshot.error is AuthFailure
                          ? context.tr(
                              (profileSnapshot.error as AuthFailure).message,
                            )
                          : context.tr('Could not load your learner profile.'),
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
                // The role is checked before the avatar: administrators go
                // straight to the admin dashboard. Only the learner view asks
                // for a character first.
                return _screen(
                  'app',
                  RoleRouter(
                    key: ValueKey('role:${session.uid}'),
                    uid: session.uid,
                    roleClient: _roleClient,
                    roleUnavailableReason: _roleUnavailableReason,
                    adminStoreFactory: _adminStore,
                    startup: _startup,
                    onSignOut: _signOut,
                    learnerView: _withNotice(
                      session.uid,
                      profile.avatarCompleted
                          ? AppShell(
                              profile: profile,
                              authGateway: widget.gateway,
                              onProfileUpdated: (updated) => setState(() {
                                _savedProfile = updated;
                              }),
                              onSignOut: _signOut,
                            )
                          : AvatarCreationScreen(
                              profile: profile,
                              authGateway: widget.gateway,
                              onSaved: (updated) => setState(() {
                                _savedProfile = updated;
                              }),
                              onSignOut: _signOut,
                            ),
                      email: session.email,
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

  /// The build-configuration reason [_roleClient] is null, for the notice in
  /// Settings. Null when a client exists, or when there is no Firebase sign-in
  /// to check a role for (nothing a rebuild with a server address would fix).
  String? get _roleUnavailableReason {
    if (widget.roleClientFactory != null) return null;
    final gateway = widget.gateway;
    if (gateway is! FirebaseAuthGateway || gateway.firebaseAuth == null) {
      return null;
    }
    return LearnLiteConfig.fromEnvironment().configurationError;
  }

  AdminStore _adminStore() {
    final factory = widget.adminStoreFactory;
    if (factory != null) return factory();
    final auth = (widget.gateway as FirebaseAuthGateway).firebaseAuth!;
    return AdminStore(identity: PluginFirebaseIdentity(auth));
  }

  /// "Wrong email?": signs out of the unverified account and opens Sign Up
  /// again. The unverified account is not deleted; an abandoned sign-up's
  /// username is released when it is used again (see `register`).
  Future<void> _startAgainWithNewEmail() async {
    await _signOut();
    if (mounted) setState(() => _showRegistration = true);
  }

  Future<void> _signOut() async {
    // Records the sign-out on the classroom server while the token is still
    // valid. Best effort and bounded, so signing out never waits on it.
    final roleClient = _roleClient;
    if (roleClient != null && roleClient.isConfigured) {
      try {
        await roleClient
            .recordSignInEvent('sign_out')
            .timeout(const Duration(seconds: 3));
      } on TimeoutException {
        // Signing out goes ahead without the record.
      }
    }
    try {
      await widget.gateway.signOut();
      if (mounted) {
        setState(() => _showRegistration = false);
      }
    } on AuthFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: TrText(error.message)));
      }
    }
  }

  /// Learners read and accept the privacy and security notice before the
  /// learner view opens (requirement 19). Administrators are routed to the
  /// admin dashboard and see it in the admin console instead.
  Widget _withNotice(String uid, Widget learnerView, {String? email}) {
    final gateway = widget.gateway;
    if (gateway is! PrivacyNoticeProvider) return learnerView;
    return PrivacyNoticeGate(
      key: ValueKey('notice:$uid'),
      uid: uid,
      email: email,
      store: (gateway as PrivacyNoticeProvider).privacyNotice,
      onSignOut: _signOut,
      child: learnerView,
    );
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
            const TrText(
              'Your profile could not be loaded.',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            TrText(message, textAlign: TextAlign.center),
            const SizedBox(height: 18),
            Wrap(
              spacing: 12,
              children: [
                OutlinedButton(
                  onPressed: onSignOut,
                  child: const TrText('Sign out'),
                ),
                FilledButton(
                  onPressed: onRetry,
                  child: const TrText('Try again'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
