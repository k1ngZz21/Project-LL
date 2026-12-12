import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/app_log.dart';
import '../../core/auth/firebase_auth_core.dart';
import '../../features/auth/auth_models.dart';
import '../learnlite/config.dart';
import '../learnlite/learnlite_api.dart';
import '../learnlite/models.dart';
import '../platform/file_chooser.dart';
import 'session_vault.dart';

/// Data that loads from the server: value, error and loading flag.
class Loadable<T> {
  const Loadable({this.data, this.error, this.loading = false});
  final T? data;
  final String? error;
  final bool loading;

  Loadable<T> start() => Loadable(data: data, loading: true);
}

/// Where the admin app is in signing in. Only [authenticated] opens the
/// admin interface; every other state shows the login screen (or, while
/// [initializing], a neutral restore screen), so the dashboard can never
/// appear before the backend has accepted the administrator.
enum AdminAuthState {
  /// Looking for a stored session to resume (app start).
  initializing,

  /// No session. The login screen is shown.
  unauthenticated,

  /// Checking the email and password with Firebase.
  authenticating,

  /// Checking that the Firebase account's email is verified.
  verifyingAccess,

  /// Backend checks the administrator and starts (or resumes) the session.
  establishingSession,

  /// The backend accepted the administrator: the admin interface is shown.
  authenticated,

  /// The session reached its time limit, timed out, or was revoked.
  sessionExpired,

  /// Firebase or the backend refused this account.
  accessDenied,

  /// Firebase or the backend could not be reached; nothing was granted.
  error,
}

/// The password was right but the email is not verified yet. The Firebase
/// account stays signed in only so the login screen can resend the
/// verification email; no admin session exists.
class EmailNotVerifiedException extends AuthFailure {
  const EmailNotVerifiedException()
    : super(
        'Verify your email before signing in. Open the link Firebase sent '
        'to your inbox, then sign in again.',
      );
}

/// App state, backed by the LearnLite backend and the shared Firebase
/// Authentication of the app ([FirebaseIdentity]).
class AdminStore extends ChangeNotifier {
  AdminStore({
    LearnLiteConfig? config,
    http.Client? httpClient,
    SessionVault? vault,
    FirebaseIdentity? identity,
    this._identityError,
  }) : config = config ?? LearnLiteConfig.fromEnvironment(),
       _vault = vault ?? defaultSessionVault(),
       _firebase = identity {
    api = LearnLiteApi(
      baseUrl: this.config.normalizedBaseUrl,
      tokenProvider: _idToken,
      sessionProvider: () => _adminSession?.secret,
      client: httpClient,
    );
  }

  final LearnLiteConfig config;
  final FirebaseIdentity? _firebase;
  final String? _identityError;
  late final LearnLiteApi api;
  final SessionVault _vault;

  /// Why sign-in cannot work in this build, or null when it can.
  String? get configurationError =>
      config.configurationError ??
      (_firebase == null
          ? (_identityError ??
                'Firebase Authentication is not configured for this build.')
          : null);

  AdminAuthState _authState = AdminAuthState.initializing;
  AdminAuthState get authState => _authState;

  /// True for the states in which a sign-in is in progress.
  bool get busy => const {
    AdminAuthState.initializing,
    AdminAuthState.authenticating,
    AdminAuthState.verifyingAccess,
    AdminAuthState.establishingSession,
  }.contains(_authState);

  void _setState(AdminAuthState s) {
    if (_authState == s) return;
    _authState = s;
    notifyListeners();
  }

  /// Whether to keep the session on this device for the next app start.
  bool rememberDevice = true;

  /// True when the current session was resumed from the device on start.
  bool restoredSession = false;

  /// A stored session could not be checked (server unreachable) and is kept
  /// so [restore] can be tried again. Nothing is granted meanwhile.
  bool canRetryRestore = false;

  /// The signed-in Firebase account (uid and email).
  AuthSession? _session;
  AuthSession? get session => _session;

  StartedSession? _adminSession;

  /// The server-side admin session (id, expiry, idle limit).
  StartedSession? get adminSession => _adminSession;

  /// Roles and permissions assigned by the server.
  AdminIdentity? get identity => _identity;
  AdminIdentity? _identity;

  /// Only after the backend accepted the administrator and the session.
  bool get signedIn =>
      _authState == AdminAuthState.authenticated &&
      _session != null &&
      _adminSession != null &&
      _identity != null;

  bool can(String permission) => _identity?.can(permission) ?? false;
  bool canAny(Iterable<String> permissions) =>
      _identity?.canAny(permissions) ?? false;

  /// Time of the last request this app sent with the session. The server
  /// ends a session that stays idle longer than [StartedSession.idleTimeout].
  DateTime _lastActivity = DateTime.now();
  DateTime get lastActivity => _lastActivity;

  /// Idle time before the latest request, to explain a server idle timeout.
  Duration _gapBeforeLastRequest = Duration.zero;

  Loadable<AdminSummary> summary = const Loadable();
  Loadable<HealthStatus> health = const Loadable();
  Loadable<List<LearnModule>> modules = const Loadable();
  Loadable<List<DictionaryEntry>> dictionary = const Loadable();
  String dictionaryQuery = '';

  Loadable<List<LearnerSummary>> learners = const Loadable();
  Loadable<ClassReport> classReport = const Loadable();

  /// Account status per learner UID. Loaded with [learners], best effort:
  /// an older server without learner accounts leaves it empty.
  Map<String, LearnerAccount> learnerAccounts = const {};

  /// Plain reason the account list could not be loaded, or null.
  String? learnerAccountsError;

  Loadable<List<AdminNotification>> notifications = const Loadable();

  Loadable<List<SecurityReport>> securityReports = const Loadable();
  Loadable<LearnerActivity> learnerActivity = const Loadable();

  Loadable<SecurityOverview> security = const Loadable();
  Loadable<List<AdminSessionInfo>> sessions = const Loadable();
  bool sessionsShowAll = false;
  Loadable<List<AdminAccount>> admins = const Loadable();
  Loadable<AuditPage> audit = const Loadable();
  String auditOutcome = '';
  Loadable<AuditVerification> auditCheck = const Loadable();

  // ---- Session ----

  /// Why the last session ended without the admin signing out (for example
  /// an expired token). Shown on the login screen, cleared on sign-in.
  String? signOutReason;

  /// Flow: Firebase email/password -> verified email -> backend
  /// POST /admin/sessions, which refuses accounts that are not active
  /// administrators and returns their roles. Kept only when every step passes.
  /// Throws the reason on failure (shown by the login screen).
  Future<void> signIn(String email, String password) async {
    final problem = configurationError;
    if (problem != null) throw AuthFailure(problem);
    final firebase = _firebase!;
    if (busy && _authState != AdminAuthState.initializing) {
      return; // no double submit
    }
    _clearLocal();
    signOutReason = null;
    canRetryRestore = false;
    _setState(AdminAuthState.authenticating);
    await _forget(); // a new sign-in replaces any stored session
    try {
      final user = await firebase.signIn(email.trim(), password);
      _setState(AdminAuthState.verifyingAccess);
      if (!user.emailVerified) throw const EmailNotVerifiedException();
      _setState(AdminAuthState.establishingSession);
      _session = AuthSession(user.uid, email: user.email, emailVerified: true);
      final started = await api.startSession();
      if (started.secret.isEmpty || started.identity.uid != user.uid) {
        throw const ApiException(
          'The LearnLite server returned an invalid admin session.',
        );
      }
      _adminSession = started;
      _identity = started.identity;
    } catch (e) {
      _clearLocal();
      // Only an unverified account stays signed in to Firebase, so the
      // verification email can be resent. Every account the server did not
      // accept is signed out of Firebase in this browser too.
      if (e is! EmailNotVerifiedException) unawaited(_firebaseSignOut());
      _setState(_failureState(e));
      if (isLearnerRefusal(e)) {
        throw const ApiException(learnerAccountMessage, statusCode: 403);
      }
      rethrow;
    }
    _lastActivity = DateTime.now();
    restoredSession = false;
    await _persist();
    _setState(AdminAuthState.authenticated);
  }

  /// Shown when a learner account (no administrator role on the server) signs
  /// in to the admin web app. Learner dashboards are in the Android app,
  /// because they need the device's offline database.
  static const learnerAccountMessage =
      'This is a learner account, so it has no admin access. Learners use the '
      'LearnLite app on Android with the same email and password.';

  /// True when the server refused an admin session because the account has
  /// no administrator role (not suspended, not a server problem).
  static bool isLearnerRefusal(Object e) =>
      e is ApiException &&
      e.statusCode == 403 &&
      e.message.contains('not a LearnLite administrator');

  /// Shared sign-in (student build): the account already signed in with
  /// Firebase on the one LearnLite login screen, and the server's role check
  /// said it is an administrator. Starts an admin session for that account
  /// without asking for the password again. The server decides once more
  /// (POST /admin/sessions refuses anyone who is not an active administrator).
  ///
  /// On failure Firebase stays signed in, so the learner view continues; the
  /// error is rethrown for the caller to show. The session is not stored on
  /// the device: the next app start checks the role again.
  Future<void> continueWithSignedInAccount() async {
    final problem = configurationError;
    if (problem != null) throw AuthFailure(problem);
    final firebase = _firebase!;
    if (busy && _authState != AdminAuthState.initializing) return;
    _clearLocal();
    signOutReason = null;
    canRetryRestore = false;
    rememberDevice = false;
    _setState(AdminAuthState.verifyingAccess);
    try {
      final user = await firebase.restoredUser();
      if (user == null) {
        throw const AuthFailure('You are signed out. Sign in again.');
      }
      if (!user.emailVerified) throw const EmailNotVerifiedException();
      _setState(AdminAuthState.establishingSession);
      _session = AuthSession(user.uid, email: user.email, emailVerified: true);
      final started = await api.startSession();
      if (started.secret.isEmpty || started.identity.uid != user.uid) {
        throw const ApiException(
          'The LearnLite server returned an invalid admin session.',
        );
      }
      _adminSession = started;
      _identity = started.identity;
    } catch (e) {
      _clearLocal();
      _setState(_failureState(e));
      rethrow;
    }
    _lastActivity = DateTime.now();
    restoredSession = false;
    await _forget();
    _setState(AdminAuthState.authenticated);
  }

  /// After the server asked for the password again
  /// ([ApiException.isReauthRequired]): confirms it with Firebase, which
  /// gives the account a fresh sign-in time, then opens the dashboard as
  /// [continueWithSignedInAccount] does. A wrong password throws the
  /// [AuthFailure] to show.
  Future<void> confirmPasswordAndContinue(String password) async {
    final problem = configurationError;
    if (problem != null) throw AuthFailure(problem);
    await _firebase!.reauthenticate(password);
    await continueWithSignedInAccount();
  }

  /// Email of the account Firebase holds on this device, for the password
  /// prompt; null when nobody is signed in.
  Future<String?> signedInEmail() async =>
      (await _firebase?.restoredUser())?.email;

  /// Leaves the admin dashboard but keeps the Firebase sign-in (student
  /// build: back to the learner view). The server session is ended.
  void leaveDashboard() {
    final admin = _adminSession;
    final firebase = _firebase;
    if (admin != null && firebase != null) {
      unawaited(() async {
        try {
          await api.endSession(
            idToken: await firebase.idToken(),
            secret: admin.secret,
          );
        } catch (_) {
          // The server ends the session at its idle or time limit anyway.
        }
      }());
    }
    _clearLocal();
    unawaited(_forget());
    signOutReason = null;
    _setState(AdminAuthState.unauthenticated);
  }

  /// Resumes a stored session on app start, but only once Firebase still
  /// holds the same account, issues a fresh ID token, and the backend
  /// accepts the stored session secret (GET /admin/session). The backend has
  /// no renewal route, so the stored session keeps its original time limit;
  /// an expired, idle, revoked or otherwise refused session sends the admin
  /// to the login screen.
  Future<void> restore() async {
    if (_authState != AdminAuthState.initializing &&
        _authState != AdminAuthState.error) {
      return;
    }
    canRetryRestore = false;
    _setState(AdminAuthState.initializing);
    StoredAdminSession? stored;
    try {
      stored = await _vault.read();
    } catch (_) {
      stored = null; // storage unavailable: nothing to resume
    }
    final firebase = _firebase;
    if (stored == null || firebase == null || configurationError != null) {
      _setState(AdminAuthState.unauthenticated);
      return;
    }
    final now = DateTime.now();
    if (!now.isBefore(stored.expiresAt)) {
      return _restoreFailed(
        AdminAuthState.sessionExpired,
        'Your last session reached the time limit set on the server. Sign in again.',
      );
    }
    if (now.difference(stored.lastActivity) >= stored.idleTimeout) {
      return _restoreFailed(
        AdminAuthState.sessionExpired,
        'Your last session ended after ${stored.idleTimeout.inMinutes} minutes without activity. '
        'Sign in again.',
      );
    }

    _setState(AdminAuthState.establishingSession);
    try {
      final user = await firebase.restoredUser();
      if (user == null || user.uid != stored.uid) {
        throw const AuthFailure(
          'Your saved sign-in is not valid. Sign in again.',
        );
      }
      // Asks Firebase now: fails for a disabled or revoked account.
      await firebase.idToken(forceRefresh: true);
      _session = AuthSession(
        user.uid,
        email: user.email,
        emailVerified: user.emailVerified,
      );
      _adminSession = StartedSession(
        secret: stored.sessionSecret,
        id: stored.sessionId,
        startedAt: stored.startedAt,
        expiresAt: stored.expiresAt,
        idleTimeout: stored.idleTimeout,
        identity: const AdminIdentity(
          uid: '',
          email: null,
          roles: [],
          permissions: {},
          bootstrap: false,
        ),
      );
      final who = await api.whoAmI();
      if (who.uid != stored.uid) {
        throw const ApiException(
          'Your saved session is not valid.',
          statusCode: 401,
        );
      }
      _identity = who;
    } catch (e) {
      final network = _isNetworkFailure(e);
      _clearLocal();
      if (network) {
        // Keep the stored session: the admin can retry once the server is back.
        signOutReason = plainErrorText(e);
        canRetryRestore = true;
        _setState(AdminAuthState.error);
        return;
      }
      final denied =
          (e is ApiException && e.statusCode == 403) ||
          (e is AuthFailure && e.message.contains('disabled'));
      unawaited(_firebaseSignOut());
      return _restoreFailed(
        denied ? AdminAuthState.accessDenied : AdminAuthState.sessionExpired,
        denied
            ? plainErrorText(e)
            : e is ApiException && e.statusCode == 401
            ? 'Your last session is no longer valid. It may have expired or been revoked. Sign in again.'
            : plainErrorText(e),
      );
    }
    _lastActivity = DateTime.now();
    restoredSession = true;
    signOutReason = null;
    await _persist();
    _setState(AdminAuthState.authenticated);
  }

  Future<void> _restoreFailed(AdminAuthState state, String reason) async {
    _clearLocal();
    await _forget();
    signOutReason = reason;
    _setState(state);
  }

  static bool _isNetworkFailure(Object e) =>
      (e is ApiException && e.statusCode == null) ||
      (e is AuthFailure && e.isOffline) ||
      (e is ApiException && (e.statusCode ?? 0) >= 500);

  AdminAuthState _failureState(Object e) {
    if (_isNetworkFailure(e)) return AdminAuthState.error;
    if (e is ApiException && (e.statusCode == 403 || e.statusCode == 404)) {
      return AdminAuthState.accessDenied;
    }
    if (e is EmailNotVerifiedException) return AdminAuthState.accessDenied;
    if (e is AuthFailure && e.message.contains('disabled')) {
      return AdminAuthState.accessDenied;
    }
    return AdminAuthState.unauthenticated;
  }

  void _clearLocal() {
    _session = null;
    _adminSession = null;
    _identity = null;
  }

  Future<void> _firebaseSignOut() async {
    try {
      await _firebase?.signOut();
    } catch (_) {
      // Best effort: the admin session is already gone locally.
    }
  }

  /// Saves what is needed to resume the session after a restart.
  Future<void> _persist() async {
    final s = _session, a = _adminSession;
    if (s == null || a == null) return;
    if (!rememberDevice) return _forget();
    _lastPersist = DateTime.now();
    try {
      await _vault.write(
        StoredAdminSession(
          uid: s.uid,
          email: s.email ?? '',
          sessionSecret: a.secret,
          sessionId: a.id,
          startedAt: a.startedAt,
          expiresAt: a.expiresAt,
          idleTimeout: a.idleTimeout,
          lastActivity: _lastActivity,
        ),
      );
    } catch (_) {
      // Storage unavailable: the session still works, just not after a restart.
    }
  }

  DateTime _lastPersist = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _forget() async {
    try {
      await _vault.clear();
    } catch (_) {}
  }

  /// Time left before the server's maximum session length is reached.
  Duration? get sessionRemaining =>
      _adminSession?.expiresAt.difference(DateTime.now());

  /// Time left before the server ends the session for inactivity.
  Duration? get idleRemaining {
    final s = _adminSession;
    if (s == null) return null;
    return s.idleTimeout - DateTime.now().difference(_lastActivity);
  }

  /// Called regularly by the shell: signs out with an explanation as soon
  /// as the session cannot be valid any more, instead of on the next click.
  void checkSessionClock() {
    if (!signedIn) return;
    final remaining = sessionRemaining!;
    final idle = idleRemaining!;
    if (remaining <= Duration.zero || idle <= Duration.zero) {
      signOut(reason: _endedReason());
    }
  }

  /// Keeps the session from timing out (any accepted request counts as
  /// activity on the server), and refreshes roles while at it.
  Future<void> stayActive() => refreshIdentity();

  /// Reloads roles and permissions, for example after the server refused an
  /// action because the account's role changed.
  Future<void> refreshIdentity() async {
    try {
      _identity = await api.whoAmI();
      notifyListeners();
    } catch (e) {
      _handleError(e);
    }
  }

  String _endedReason() {
    final s = _adminSession;
    if (s == null) return 'Your session ended. Sign in again.';
    final now = DateTime.now();
    if (!now.isBefore(s.expiresAt)) {
      return 'Your session reached the time limit set on the server. Sign in again to continue.';
    }
    if (now.difference(_lastActivity) >= s.idleTimeout ||
        _gapBeforeLastRequest >= s.idleTimeout) {
      return 'You were signed out after ${s.idleTimeout.inMinutes} minutes without activity. '
          'Sign in again to continue.';
    }
    return 'Your session was ended on the server. It may have been revoked by an '
        'administrator or from another device. Sign in again.';
  }

  Future<void> sendPasswordReset(String email) {
    final problem = configurationError;
    if (problem != null) throw AuthFailure(problem);
    return _firebase!.sendPasswordReset(email.trim());
  }

  /// Resends the verification email to the account that just signed in
  /// with an unverified address.
  Future<void> resendVerification() {
    final problem = configurationError;
    if (problem != null) throw AuthFailure(problem);
    return _firebase!.sendEmailVerification();
  }

  /// Without [reason] this is the admin signing out: the server session is
  /// ended too. With a reason the session already ended (or must end), and
  /// the reason is shown on the login screen. Either way the browser's
  /// Firebase sign-in ends as well.
  void signOut({String? reason}) {
    final firebase = _firebase;
    final admin = _adminSession;
    if (reason == null &&
        _session != null &&
        admin != null &&
        firebase != null) {
      // Best effort: the local sign-out happens even if the server is down.
      // The token is read before Firebase signs out.
      unawaited(() async {
        try {
          final token = await firebase.idToken();
          await api.endSession(idToken: token, secret: admin.secret);
        } catch (_) {
          // The server ends the session at its idle or time limit anyway.
        } finally {
          await _firebaseSignOut();
        }
      }());
    } else {
      unawaited(_firebaseSignOut());
    }
    _clearLocal();
    // A session that ended (or that the admin closed) is never resumed.
    unawaited(_forget());
    restoredSession = false;
    signOutReason = reason;
    _authState = reason == null
        ? AdminAuthState.unauthenticated
        : reason.contains('suspended') ||
              reason.contains('not a LearnLite administrator')
        ? AdminAuthState.accessDenied
        : AdminAuthState.sessionExpired;
    summary = const Loadable();
    health = const Loadable();
    modules = const Loadable();
    dictionary = const Loadable();
    dictionaryQuery = '';
    learners = const Loadable();
    classReport = const Loadable();
    learnerAccounts = const {};
    learnerAccountsError = null;
    notifications = const Loadable();
    securityReports = const Loadable();
    learnerActivity = const Loadable();
    security = const Loadable();
    sessions = const Loadable();
    sessionsShowAll = false;
    admins = const Loadable();
    audit = const Loadable();
    auditOutcome = '';
    auditCheck = const Loadable();
    notifyListeners();
  }

  /// Reacts to the server ending or narrowing this admin's access.
  void _handleError(Object e) {
    if (!signedIn || e is! ApiException) return;
    if (e.statusCode == 401) {
      signOut(reason: _endedReason());
    } else if (e.statusCode == 403) {
      if (e.message.contains('suspended') ||
          e.message.contains('not a LearnLite administrator')) {
        signOut(reason: e.message);
      } else if (e.message == 'Your role does not allow this action.') {
        // Roles may have changed on the server: show what is allowed now.
        unawaited(refreshIdentity());
      }
    }
  }

  /// Runs an admin action and applies [_handleError] before rethrowing.
  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } catch (e) {
      _handleError(e);
      rethrow;
    }
  }

  Future<String> _idToken() async {
    final firebase = _firebase;
    if (_session == null || firebase == null) {
      throw const ApiException('You are signed out.', statusCode: 401);
    }
    final now = DateTime.now();
    _gapBeforeLastRequest = now.difference(_lastActivity);
    _lastActivity = now;
    final String token;
    try {
      // The plugin refreshes the token itself when it is about to expire.
      token = await firebase.idToken();
    } on AuthFailure catch (e) {
      // Offline: keep the session and let the caller show the error.
      if (!e.isOffline) signOut(reason: e.message);
      rethrow;
    }
    if (signedIn && now.difference(_lastPersist) > const Duration(minutes: 1)) {
      // Activity time, so a restart can tell an idle-expired session apart.
      unawaited(_persist());
    }
    return token;
  }

  // ---- Loading ----

  Future<void> loadDashboard() async {
    await Future.wait([
      if (can('dashboard.view')) loadSummary(),
      checkHealth(),
      if (can('security.view')) loadSecurity(),
    ]);
  }

  Future<void> loadSummary() async {
    summary = summary.start();
    notifyListeners();
    try {
      summary = Loadable(data: await api.summary());
    } catch (e) {
      summary = Loadable(data: summary.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  Future<void> checkHealth() async {
    health = health.start();
    notifyListeners();
    try {
      health = Loadable(data: await api.health());
    } catch (e) {
      health = Loadable(error: plainErrorText(e));
    }
    notifyListeners();
  }

  Future<void> loadModules() async {
    modules = modules.start();
    notifyListeners();
    try {
      modules = Loadable(data: await api.modules());
    } catch (e) {
      modules = Loadable(data: modules.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  Future<void> loadDictionary([String? query]) async {
    if (query != null) dictionaryQuery = query;
    dictionary = dictionary.start();
    notifyListeners();
    try {
      dictionary = Loadable(data: await api.dictionary(query: dictionaryQuery));
    } catch (e) {
      dictionary = Loadable(data: dictionary.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  // ---- Modules ----

  Future<void> saveModule({
    int? id,
    required String title,
    required String description,
    required List<LessonDraft> lessons,
    String? expectedUpdatedAt,
  }) async {
    final saved = await _guard(
      () => api.saveModule(
        id: id,
        title: title,
        description: description,
        lessons: lessons,
        expectedUpdatedAt: expectedUpdatedAt,
      ),
    );
    final list = [...?modules.data];
    final i = list.indexWhere((m) => m.id == saved.id);
    if (i >= 0) {
      list[i] = saved;
    } else {
      list.insert(0, saved);
    }
    modules = Loadable(data: list);
    notifyListeners();
  }

  Future<void> setPublished(LearnModule module, bool published) async {
    final updatedAt = await _guard(
      () => api.setPublished(module.id, published),
    );
    modules = Loadable(
      data: [
        for (final m in modules.data ?? const <LearnModule>[])
          m.id == module.id
              ? LearnModule(
                  id: m.id,
                  title: m.title,
                  description: m.description,
                  isPublished: published,
                  lessons: m.lessons,
                  updatedAt: updatedAt ?? m.updatedAt,
                )
              : m,
      ],
    );
    notifyListeners();
  }

  Future<void> deleteModule(LearnModule module) async {
    await _guard(() => api.deleteModule(module.id));
    modules = Loadable(
      data: [
        for (final m in modules.data ?? const <LearnModule>[])
          if (m.id != module.id) m,
      ],
    );
    notifyListeners();
  }

  // ---- Dictionary ----

  Future<DictionaryEntry> createEntry(Map<String, Object?> fields) async {
    final entry = await _guard(() => api.createEntry(fields));
    dictionary = Loadable(data: [entry, ...?dictionary.data]);
    notifyListeners();
    return entry;
  }

  /// Records [source] (when it changed) and then marks the entry verified.
  /// Two requests, because the server sets an entry back to pending review
  /// whenever its text, including the source, changes.
  Future<DictionaryEntry> verifyWithSource(
    DictionaryEntry entry,
    String source,
  ) async {
    var current = entry;
    if (source.trim() != (entry.source ?? '').trim()) {
      current = await updateEntry(entry, {'source': source.trim()});
    }
    return updateEntry(current, {'is_verified': true});
  }

  Future<DictionaryEntry> updateEntry(
    DictionaryEntry entry,
    Map<String, Object?> changes,
  ) async {
    final updated = await _guard(() => api.updateEntry(entry.id, changes));
    _replaceEntry(updated);
    return updated;
  }

  // ---- Learners (D8) ----

  /// The learner list and the class report, loaded together.
  Future<void> loadLearners() async {
    if (!can('learners.view')) return;
    learners = learners.start();
    classReport = classReport.start();
    notifyListeners();
    try {
      final results = await Future.wait([api.learners(), api.classReport()]);
      learners = Loadable(data: results[0] as List<LearnerSummary>);
      classReport = Loadable(data: results[1] as ClassReport);
      unawaited(loadLearnerAccounts());
    } catch (e) {
      learners = Loadable(data: learners.data, error: plainErrorText(e));
      classReport = Loadable(data: classReport.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  Future<LearnerDetail> learnerDetail(String uid) =>
      _guard(() => api.learner(uid));

  /// Reads account status for every learner. Failures are only logged: the
  /// progress list still works, and a learner without a known account shows
  /// no status controls.
  Future<void> loadLearnerAccounts() async {
    if (!can('learners.view')) return;
    try {
      final list = await api.learnerAccounts();
      learnerAccounts = {for (final a in list) a.uid: a};
      learnerAccountsError = null;
    } on ApiException catch (e) {
      if (e.statusCode == 401) _handleError(e);
      learnerAccountsError = e.message;
      appLog('LearnLite admin: learner accounts not loaded: ${e.message}');
    } catch (e) {
      learnerAccountsError = 'The account list could not be loaded. Try again.';
      appLog('LearnLite admin: learner accounts not loaded: ${e.runtimeType}');
    }
    notifyListeners();
  }

  /// Deactivates or reactivates [account]. Returns the Firebase outcome
  /// (`done`, `skipped`, `failed`, `unavailable`); the account list is
  /// reloaded either way so the version stays current.
  Future<String> setLearnerStatus(
    LearnerAccount account, {
    required bool deactivate,
    required String reason,
  }) async {
    try {
      final result = await _guard(
        () => api.setLearnerStatus(
          account.uid,
          deactivate: deactivate,
          reason: reason,
          expectedVersion: account.version,
        ),
      );
      return '${result['firebase'] ?? 'skipped'}';
    } finally {
      await loadLearnerAccounts();
    }
  }

  // ---- Notifications ----

  Future<void> loadNotifications() async {
    if (!can('notifications.send')) return;
    notifications = notifications.start();
    notifyListeners();
    try {
      notifications = Loadable(data: await api.notifications());
    } catch (e) {
      notifications = Loadable(
        data: notifications.data,
        error: e is ApiException
            ? e.message
            : 'The announcements could not be loaded.',
      );
      _handleError(e);
    }
    notifyListeners();
  }

  Future<AdminNotification> sendNotification({
    required String requestId,
    required String title,
    required String body,
    String? targetUid,
    int expiresInDays = 14,
  }) async {
    final sent = await _guard(
      () => api.sendNotification(
        requestId: requestId,
        title: title,
        body: body,
        targetUid: targetUid,
        expiresInDays: expiresInDays,
      ),
    );
    notifications = Loadable(
      data: [
        sent,
        for (final n in notifications.data ?? const <AdminNotification>[])
          if (n.id != sent.id) n,
      ],
    );
    notifyListeners();
    return sent;
  }

  Future<void> withdrawNotification(AdminNotification notification) async {
    final updated = await _guard(
      () => api.withdrawNotification(notification.id),
    );
    notifications = Loadable(
      data: [
        for (final n in notifications.data ?? const <AdminNotification>[])
          n.id == updated.id ? updated : n,
      ],
    );
    notifyListeners();
  }

  // ---- Security reports and learner activity ----

  Future<void> loadIncidents() async {
    final tasks = <Future<void>>[];
    if (can('incidents.view')) {
      securityReports = securityReports.start();
      tasks.add(() async {
        try {
          securityReports = Loadable(data: await api.securityReports());
        } catch (e) {
          securityReports = Loadable(
            data: securityReports.data,
            error: e is ApiException
                ? e.message
                : 'The security reports could not be loaded.',
          );
          _handleError(e);
        }
      }());
    }
    if (can('security.view')) {
      learnerActivity = learnerActivity.start();
      tasks.add(() async {
        try {
          learnerActivity = Loadable(data: await api.learnerActivity());
        } catch (e) {
          learnerActivity = Loadable(
            data: learnerActivity.data,
            error: e is ApiException
                ? e.message
                : 'Learner activity could not be loaded.',
          );
          _handleError(e);
        }
      }());
    }
    notifyListeners();
    await Future.wait(tasks);
    notifyListeners();
  }

  Future<void> reviewSecurityReport(
    SecurityReport report, {
    required String status,
    String? note,
  }) async {
    try {
      final updated = await _guard(
        () => api.reviewSecurityReport(
          report.id,
          status: status,
          note: note,
          expectedVersion: report.version,
        ),
      );
      securityReports = Loadable(
        data: [
          for (final r in securityReports.data ?? const <SecurityReport>[])
            r.id == updated.id ? updated : r,
        ],
      );
      notifyListeners();
    } on ApiException catch (e) {
      // Someone else changed it: show the newer version.
      if (e.statusCode == 409) unawaited(loadIncidents());
      rethrow;
    }
  }

  // ---- Media ----

  /// Uploads a lesson or dictionary file; the caller stores the returned
  /// URL on the lesson or entry when it saves.
  Future<AdminResource> uploadResource(
    ChosenFile file, {
    int? moduleId,
    int? lessonIndex,
    int? vocabularyId,
  }) async {
    if (file.bytes.isEmpty) {
      throw const ApiException('The chosen file is empty.');
    }
    if (file.bytes.length > maxUploadBytes) {
      throw const ApiException('Files must be 25 MB or smaller.');
    }
    return await _guard(
      () => api.uploadResource(
        filename: file.name,
        bytes: file.bytes,
        moduleId: moduleId,
        lessonIndex: lessonIndex,
        vocabularyId: vocabularyId,
      ),
    );
  }

  /// Bytes of an uploaded file, for previews. Cached for this session.
  Future<List<int>> resourceBytes(String url) =>
      _resourceCache[url] ??= api.resourceBytes(url).catchError((Object e) {
        _resourceCache.remove(url);
        throw e;
      });
  final _resourceCache = <String, Future<List<int>>>{};

  Future<void> deactivateEntry(DictionaryEntry entry) async {
    await _guard(() => api.deactivateEntry(entry.id));
    await loadDictionary();
  }

  // ---- Security Center ----

  Future<void> loadSecurity() async {
    if (!can('security.view')) return;
    security = security.start();
    notifyListeners();
    try {
      security = Loadable(data: await api.securityOverview());
    } catch (e) {
      security = Loadable(data: security.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  Future<void> loadSessions({bool? all}) async {
    if (all != null) sessionsShowAll = all && can('sessions.view_all');
    sessions = sessions.start();
    notifyListeners();
    try {
      sessions = Loadable(data: await api.sessions(all: sessionsShowAll));
    } catch (e) {
      sessions = Loadable(data: sessions.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  /// Revokes one session. Revoking the current one signs this app out.
  Future<void> revokeSession(AdminSessionInfo s) async {
    await _guard(() => api.revokeSession(s.id));
    if (s.current || s.id == _adminSession?.id) {
      signOut(reason: 'You ended this session from the Security Center.');
      return;
    }
    await loadSessions();
  }

  /// Ends every session of [uid]. For your own account this signs you out.
  Future<void> revokeAllSessions(String uid) async {
    await _guard(() => api.revokeAllSessions(uid));
    if (uid == _identity?.uid) {
      signOut(
        reason: 'You signed out all your sessions from the Security Center.',
      );
      return;
    }
    await Future.wait([loadSessions(), loadAdmins()]);
  }

  Future<void> loadAdmins() async {
    if (!can('admins.view')) return;
    admins = admins.start();
    notifyListeners();
    try {
      admins = Loadable(data: await api.admins());
    } catch (e) {
      admins = Loadable(data: admins.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  Future<void> createAdmin({
    required String uid,
    String? email,
    required List<String> roles,
  }) async {
    await _guard(() => api.createAdmin(uid: uid, email: email, roles: roles));
    await loadAdmins();
  }

  Future<void> updateAdmin(
    AdminAccount a, {
    List<String>? roles,
    String? status,
  }) async {
    try {
      await _guard(
        () => api.updateAdmin(
          a.uid,
          expectedVersion: a.version,
          roles: roles,
          status: status,
        ),
      );
    } finally {
      // Also after a conflict (409): show the current version.
      await loadAdmins();
    }
  }

  /// First page of the audit log, or the next older page with [more].
  Future<void> loadAudit({bool more = false, String? outcome}) async {
    if (!can('audit.view')) return;
    if (outcome != null) auditOutcome = outcome;
    final before = more ? audit.data?.nextBeforeSeq : null;
    if (more && before == null) return;
    audit = audit.start();
    notifyListeners();
    try {
      final page = await api.audit(beforeSeq: before, outcome: auditOutcome);
      audit = Loadable(
        data: more
            ? AuditPage(
                items: [...?audit.data?.items, ...page.items],
                nextBeforeSeq: page.nextBeforeSeq,
              )
            : page,
      );
    } catch (e) {
      audit = Loadable(data: audit.data, error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  Future<void> verifyAudit() async {
    auditCheck = auditCheck.start();
    notifyListeners();
    try {
      auditCheck = Loadable(data: await api.verifyAudit());
    } catch (e) {
      auditCheck = Loadable(error: plainErrorText(e));
      _handleError(e);
    }
    notifyListeners();
  }

  void _replaceEntry(DictionaryEntry updated) {
    dictionary = Loadable(
      data: [
        for (final e in dictionary.data ?? const <DictionaryEntry>[])
          e.id == updated.id ? updated : e,
      ],
    );
    notifyListeners();
  }
}
