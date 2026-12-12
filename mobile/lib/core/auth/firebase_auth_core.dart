import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, kReleaseMode, TargetPlatform;

import '../../features/auth/auth_models.dart';
import '../../firebase_options.dart';
import '../app_log.dart';
import 'emulator_sign_in_reset.dart';

/// The one Firebase Authentication integration of LearnLite.
///
/// The student interface (Android) and the admin interface (web) both start
/// Firebase here, sign in to the same project (`learnlite-f1dd5`) with the
/// same `firebase_auth` plugin, and map its errors with [FirebaseAuthErrors].
/// Roles are never decided here: the LearnLite server decides who is an
/// administrator (FIREBASE_ADMIN_UIDS and its admin registry).
abstract final class LearnLiteFirebase {
  /// `--dart-define=LEARNLITE_AUTH_EMULATOR=host:port` points a debug or
  /// profile build at the local Firebase Auth emulator, so registration and
  /// sign-in can be tested with throwaway accounts. Release builds ignore it.
  static const authEmulatorAddress = String.fromEnvironment(
    'LEARNLITE_AUTH_EMULATOR',
  );

  static ({String host, int port})? parseEmulatorAddress(
    String value, {
    bool releaseMode = kReleaseMode,
  }) {
    if (releaseMode || value.trim().isEmpty) return null;
    final separator = value.lastIndexOf(':');
    if (separator <= 0) return null;
    final port = int.tryParse(value.substring(separator + 1));
    if (port == null || port <= 0 || port > 65535) return null;
    return (host: value.substring(0, separator).trim(), port: port);
  }

  static Future<void> useAuthEmulatorIfRequested(FirebaseAuth auth) async {
    final address = parseEmulatorAddress(authEmulatorAddress);
    if (address == null) return;
    await auth.useAuthEmulator(address.host, address.port);
    appLog(
      'LearnLite: using the Firebase Auth emulator at '
      '${address.host}:${address.port}',
    );
  }

  /// `--dart-define=LEARNLITE_FIRESTORE_EMULATOR=host:port` does the same
  /// for the online backup (Cloud Firestore), so a backup made in a test
  /// never reaches the real project. Release builds ignore it, like
  /// [authEmulatorAddress]; test with a debug or profile build.
  static const firestoreEmulatorAddress = String.fromEnvironment(
    'LEARNLITE_FIRESTORE_EMULATOR',
  );

  /// Call after [FirebaseFirestore.settings] is set (setting it later keeps
  /// the emulator host, but this order does not depend on that).
  static void useFirestoreEmulatorIfRequested(FirebaseFirestore firestore) {
    final address = parseEmulatorAddress(firestoreEmulatorAddress);
    if (address == null) return;
    firestore.useFirestoreEmulator(address.host, address.port);
    appLog(
      'LearnLite: using the Cloud Firestore emulator at '
      '${address.host}:${address.port}',
    );
  }

  /// Starts Firebase for this platform. Returns the shared [FirebaseAuth],
  /// or the reason it is unavailable (never throws).
  static Future<({FirebaseAuth? auth, String? error})> initializeAuth() async {
    FirebaseAuth? auth;
    String? error;
    try {
      if (Firebase.apps.isNotEmpty) {
        final app = Firebase.app();
        if (!FirebaseOptionsConfig.matches(app.options)) {
          error =
              'Firebase is connected to a different project. Check the LearnLite Firebase configuration.';
        } else {
          auth = FirebaseAuth.instanceFor(app: app);
        }
      } else if (FirebaseOptionsConfig.isConfigured) {
        if (kIsWeb && parseEmulatorAddress(authEmulatorAddress) != null) {
          await forgetKeptSignInForEmulator();
        }
        await Firebase.initializeApp(options: FirebaseOptionsConfig.current);
        auth = FirebaseAuth.instance;
      } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        // Android reads google-services.json when no options are given.
        await Firebase.initializeApp();
        auth = FirebaseAuth.instance;
      } else {
        error = FirebaseOptionsConfig.configurationError;
      }
    } on FirebaseException catch (e) {
      error =
          'Firebase initialization failed (${e.code}). Check the LearnLite Firebase options and app registration.';
    }
    if (auth != null) await useAuthEmulatorIfRequested(auth);
    return (auth: auth, error: error);
  }
}

/// Learner- and admin-facing messages for Firebase Auth error codes.
abstract final class FirebaseAuthErrors {
  static String signInMessage(String code) => switch (code) {
    'network-request-failed' => 'Check your internet connection.',
    'email-already-in-use' =>
      'An account already uses this email address. Try signing in instead.',
    'invalid-email' => 'Enter a valid email address.',
    'weak-password' =>
      'Use a stronger password that meets Firebase password policy.',
    'user-not-found' ||
    'wrong-password' ||
    'invalid-login-credentials' ||
    'invalid-credential' => 'Email or password is incorrect.',
    'user-disabled' => 'This account is disabled. Contact LearnLite support.',
    'operation-not-allowed' =>
      'Email/password sign-in is not enabled for this Firebase project.',
    'requires-recent-login' =>
      'Sign in again before changing your account details.',
    'too-many-requests' => 'Too many attempts. Wait a little and try again.',
    'user-token-expired' ||
    'invalid-user-token' ||
    'user-mismatch' => 'Your session expired. Sign in again.',
    _ => _unmapped(code),
  };

  static String _unmapped(String code) {
    appLog('LearnLite: unmapped Firebase Auth error code "$code"');
    return 'Firebase sign-in could not be completed. Please try again.';
  }

  static String verificationMessage(String code) => switch (code) {
    'network-request-failed' => 'Check your internet connection.',
    'expired-action-code' =>
      'This verification link has expired. Request a new verification email.',
    'invalid-action-code' =>
      'This verification link is invalid or was already used. Request a new verification email.',
    'email-already-verified' =>
      'This email is already verified. Try signing in again.',
    'too-many-requests' =>
      'Too many verification attempts. Wait a little before trying again.',
    'operation-not-allowed' =>
      'Email verification is not available for this Firebase project. Contact LearnLite support.',
    _ =>
      'Firebase could not send or check your verification email. Please try again.',
  };

  /// Some platform paths report a lost connection as `unknown` or
  /// `internal-error` instead of `network-request-failed` (seen on Android
  /// when the auth server refuses the connection). Those are treated as
  /// offline so learners get the offline guidance, not a vague failure.
  static String normalizedCode(String code, String? message) {
    if (code == 'unknown' || code == 'internal-error') {
      final text = (message ?? '').toLowerCase();
      if (_networkErrorText.hasMatch(text)) return 'network-request-failed';
    }
    return code;
  }

  static final _networkErrorText = RegExp(
    r'network|connect|unreachable|timed? ?out|timeout|unable to resolve host|'
    r'failed to resolve|socket|i/o error|no address associated',
  );

  static String codeOf(FirebaseAuthException error) {
    final code = normalizedCode(error.code, error.message);
    if (code != error.code) {
      appLog(
        'LearnLite: Firebase Auth "${error.code}" treated as offline '
        '(${error.message})',
      );
    } else if (code == 'unknown') {
      appLog('LearnLite: Firebase Auth "unknown": ${error.message}');
    }
    return code;
  }

  static AuthFailure signInFailure(FirebaseAuthException error) {
    final code = codeOf(error);
    return AuthFailure(
      signInMessage(code),
      isOffline: code == 'network-request-failed',
    );
  }

  static AuthFailure verificationFailure(FirebaseAuthException error) {
    final code = codeOf(error);
    return AuthFailure(
      verificationMessage(code),
      isOffline: code == 'network-request-failed',
    );
  }
}

/// A Firebase account as the admin interface needs it.
class IdentityUser {
  const IdentityUser({
    required this.uid,
    required this.email,
    required this.emailVerified,
  });

  final String uid;
  final String email;
  final bool emailVerified;
}

/// The account operations the admin interface uses. Implemented over the
/// shared [FirebaseAuth] by [PluginFirebaseIdentity]; tests pass a fake.
/// Every failure is an [AuthFailure].
abstract class FirebaseIdentity {
  /// The signed-in account after Firebase restored any persisted sign-in
  /// (on the web it is restored asynchronously from the browser profile).
  Future<IdentityUser?> restoredUser();

  /// Signs in and reloads the account so [IdentityUser.emailVerified] is
  /// current.
  Future<IdentityUser> signIn(String email, String password);

  /// A Firebase ID token for the signed-in account. The plugin refreshes it
  /// when it is about to expire; [forceRefresh] asks Firebase now, which
  /// fails for a disabled or revoked account.
  Future<String> idToken({bool forceRefresh = false});

  Future<void> sendEmailVerification();

  /// Confirms the signed-in account's password with Firebase, so the next
  /// ID token carries a fresh sign-in time (auth_time). The server needs
  /// one, minutes old, to start an admin session.
  Future<void> reauthenticate(String password);

  /// Firebase answers the same way whether or not the address has an
  /// account, so a missing account is not reported.
  Future<void> sendPasswordReset(String email);

  Future<void> signOut();
}

class PluginFirebaseIdentity implements FirebaseIdentity {
  PluginFirebaseIdentity(this._auth);

  final FirebaseAuth _auth;

  static IdentityUser _user(User u) =>
      IdentityUser(uid: u.uid, email: u.email ?? '', emailVerified: u.emailVerified);

  @override
  Future<IdentityUser?> restoredUser() async {
    final user = await _auth.authStateChanges().first;
    return user == null ? null : _user(user);
  }

  @override
  Future<IdentityUser> signIn(String email, String password) async {
    try {
      final credential = await _auth.signInWithEmailAndPassword(
        email: email.trim().toLowerCase(),
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        throw const AuthFailure('Firebase did not return your account.');
      }
      await user.reload();
      final current = _auth.currentUser;
      if (current == null) {
        throw const AuthFailure('Your session expired. Sign in again.');
      }
      return _user(current);
    } on FirebaseAuthException catch (e) {
      throw FirebaseAuthErrors.signInFailure(e);
    }
  }

  @override
  Future<String> idToken({bool forceRefresh = false}) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AuthFailure('You are signed out. Sign in again.');
    }
    try {
      final token = await user.getIdToken(forceRefresh);
      if (token == null || token.isEmpty) {
        throw const AuthFailure('Your session expired. Sign in again.');
      }
      return token;
    } on FirebaseAuthException catch (e) {
      throw FirebaseAuthErrors.signInFailure(e);
    }
  }

  @override
  Future<void> sendEmailVerification() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AuthFailure('Sign in again to resend the verification email.');
    }
    try {
      await user.sendEmailVerification();
    } on FirebaseAuthException catch (e) {
      throw FirebaseAuthErrors.verificationFailure(e);
    }
  }

  @override
  Future<void> reauthenticate(String password) async {
    final user = _auth.currentUser;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      throw const AuthFailure('You are signed out. Sign in again.');
    }
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
      // A new token now, so the server sees the new sign-in time.
      await user.getIdToken(true);
    } on FirebaseAuthException catch (e) {
      throw FirebaseAuthErrors.signInFailure(e);
    }
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim().toLowerCase());
    } on FirebaseAuthException catch (e) {
      if (FirebaseAuthErrors.codeOf(e) == 'user-not-found') return;
      throw FirebaseAuthErrors.signInFailure(e);
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } on FirebaseAuthException catch (e) {
      throw FirebaseAuthErrors.signInFailure(e);
    }
  }
}
