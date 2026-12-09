import 'package:flutter/foundation.dart';

import '../app_log.dart';

/// Where an interface preference is kept: one value per account, plus the
/// value last used on this device (for the sign-in screens before anyone is
/// signed in).
abstract class AccountPreferenceStore<T> {
  Future<T?> read(String uid);
  Future<void> write(String uid, T value);
  Future<T?> readDeviceDefault();
  Future<void> writeDeviceDefault(T value);
}

/// One interface preference (Learning Experience, language) that belongs to
/// the signed-in account and is remembered on the device.
///
/// Shared by every per-account preference so they all behave the same way:
/// - [loadDeviceDefault] shows the value last used on this phone on the
///   sign-in screens;
/// - [bindAccount] loads the signed-in account's own value; an account
///   without one gets [fallback];
/// - signing out keeps the value on screen and never deletes what accounts
///   saved;
/// - a sign-up choice ([beginSignup]) is saved only for the account that
///   sign-up creates.
///
/// Storage failures are logged and never block the app.
class AccountPreferenceController<T> extends ChangeNotifier {
  AccountPreferenceController({
    required AccountPreferenceStore<T> store,
    required this.fallback,
    required String logLabel,
  }) : _store = store, // ignore: prefer_initializing_formals
       _value = fallback,
       _logLabel = logLabel; // ignore: prefer_initializing_formals

  final AccountPreferenceStore<T> _store;
  final String _logLabel;

  /// The value for accounts (and devices) that never chose one.
  final T fallback;

  T _value;
  String? _uid;

  /// The sign-up choice waiting for the new account's uid.
  T? _pendingSignup;

  /// The normalized email used for that sign-up. The choice is given only
  /// to an account signing in with this email (null: given to no one).
  String? _pendingEmail;

  /// The normalized email of the bound account (null when unknown).
  String? _email;

  /// Bumped on every explicit change, so a slower load never overwrites it.
  int _revision = 0;

  T get value => _value;

  /// The account the current value belongs to (null when signed out).
  String? get uid => _uid;

  /// Loads the value last used on this device, for the sign-in screens.
  /// Called once at startup.
  Future<void> loadDeviceDefault() async {
    final revision = _revision;
    final stored = await guard(_store.readDeviceDefault);
    if (stored == null || revision != _revision || _uid != null) return;
    _set(stored);
  }

  /// Makes [uid]'s saved value current. Signing out (null) keeps the value
  /// on screen, so the sign-in screen looks as the learner left it.
  ///
  /// A waiting sign-up choice is settled here, once: it is given to this
  /// account only when [email] matches the sign-up email (trimmed, any
  /// case) and the account has no saved value yet. Otherwise it is
  /// discarded, so it can never reach a different account.
  Future<void> bindAccount(String? uid, {String? email}) async {
    if (uid == _uid) return;
    _uid = uid;
    _email = _normalizeEmail(email);
    if (uid == null) return;
    final revision = ++_revision;
    // Claimed before the read, so a sign-up that finishes meanwhile cannot
    // save it a second time or to another account.
    final pending = _pendingSignup;
    final pendingMatches = _pendingEmail != null && _pendingEmail == _email;
    _clearPendingSignup();
    final stored = await guard(() => _store.read(uid));
    if (revision != _revision || _uid != uid) return;
    if (stored != null) {
      // A saved choice always wins over a sign-up choice.
      _set(stored);
      return;
    }
    if (pending != null && pendingMatches) {
      await guard(() => _store.write(uid, pending));
      await guard(() => _store.writeDeviceDefault(pending));
      _set(pending);
      return;
    }
    // An account from before this setting existed.
    _set(fallback);
  }

  /// Shows [value] on the sign-up screen straight away, before an account
  /// exists. Nothing is saved for any account yet.
  void previewSignupChoice(T value) {
    _revision++;
    _set(value);
  }

  /// Called just before the account is created: the choice is kept for the
  /// account that sign-up is about to sign in, identified by [email] (the
  /// address used to sign up). Without an email it is given to no account.
  void beginSignup(T value, {String? email}) {
    _pendingSignup = value;
    _pendingEmail = _normalizeEmail(email);
    previewSignupChoice(value);
  }

  /// Sign-up finished. If the new account is already bound (with the
  /// sign-up email), its choice is saved now; otherwise [bindAccount]
  /// settles it when an account arrives.
  Future<void> finishSignup() async {
    final pending = _pendingSignup;
    final uid = _uid;
    if (pending == null || uid == null) return;
    final matches = _pendingEmail != null && _pendingEmail == _email;
    _clearPendingSignup();
    if (!matches) return;
    await guard(() => _store.write(uid, pending));
    await guard(() => _store.writeDeviceDefault(pending));
  }

  /// Sign-up failed: the choice must not be given to another account.
  void cancelSignup() => _clearPendingSignup();

  /// Whether a sign-up choice is still waiting for its account.
  @visibleForTesting
  bool get hasPendingSignup => _pendingSignup != null;

  void _clearPendingSignup() {
    _pendingSignup = null;
    _pendingEmail = null;
  }

  /// Trimmed and lower-cased; null when missing or not an email address.
  static String? _normalizeEmail(String? email) {
    final value = email?.trim().toLowerCase();
    if (value == null || value.isEmpty) return null;
    final at = value.indexOf('@');
    if (at <= 0 || at == value.length - 1 || value.contains(' ')) return null;
    return value;
  }

  /// The learner changed the setting. Saved for the signed-in account (and
  /// as this device's default). Learning data is not touched.
  Future<void> setValue(T value) async {
    _revision++;
    _set(value);
    final uid = _uid;
    if (uid != null) await guard(() => _store.write(uid, value));
    await guard(() => _store.writeDeviceDefault(value));
  }

  void _set(T value) {
    if (value == _value) return;
    _value = value;
    notifyListeners();
  }

  /// Runs a storage call; a failure is logged and gives null.
  @protected
  Future<R?> guard<R>(Future<R> Function() action) async {
    try {
      return await action();
    } on Object catch (error) {
      appLog('LearnLite: $_logLabel storage skipped: $error');
      return null;
    }
  }
}
