import 'dart:async';
import 'dart:convert';

import 'app_log.dart';
import 'learner_backup.dart';
import 'learner_cloud_store.dart';
import 'learning_database.dart';

/// Implemented by gateways that keep a learner backup online, so the app
/// shell can sync it when the app returns to the foreground or the phone
/// gets back online.
abstract interface class LearnerBackupSyncProvider {
  /// Pulls the signed-in account's backup, merges it and uploads the result.
  /// Returns whether this phone's data changed. Never throws.
  Future<bool> refreshLearnerBackup({bool force = false});

  /// Uploads changes not yet saved online. Never throws.
  Future<void> flushLearnerBackup();

  /// The signed-in account's backup could not be loaded yet in this app
  /// session, so progress from its other devices may be missing.
  bool get learnerBackupRestorePending;
}

/// When and how this phone's learner data is synced with the account's
/// online backup ([LearnerCloudStore] plus [LearnerBackup]).
///
/// Every sync reads before it writes, so a fresh, empty phone never
/// overwrites the backup, and runs one at a time. A change that could not be
/// uploaded stays pending for its account and is retried at the next sync
/// (another change, app resume, reconnection or the next launch).
class LearnerBackupSync {
  LearnerBackupSync({
    required this.database,
    required this.store,
    required this.verifiedUid,
    this.timeout = const Duration(seconds: 10),
    this.pushDelay = const Duration(seconds: 3),
    this.restoreRetry = const Duration(minutes: 1),
    this.refreshInterval = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LearningDatabase database;
  final LearnerCloudStore store;

  /// The signed-in account when it may use the backup (verified email, as
  /// firestore.rules require), otherwise `null`.
  final String? Function() verifiedUid;

  final Duration timeout;
  final Duration pushDelay;

  /// How long after a failed restore the next profile load tries again.
  final Duration restoreRetry;

  /// Shortest time between two refreshes that are not forced.
  final Duration refreshInterval;

  final DateTime Function() _clock;

  Future<void> _queue = Future.value();
  Timer? _pushTimer;

  /// Accounts whose backup was merged in this app session.
  final Set<String> _restored = {};

  /// When each account's last restore failed (per account, so one
  /// account's failure never delays another's).
  final Map<String, DateTime> _restoreFailedAt = {};

  /// Changes not yet uploaded, counted per account.
  final Map<String, int> _pending = {};

  final Map<String, DateTime> _lastSyncAt = {};

  bool hasPendingChanges(String uid) => (_pending[uid] ?? 0) > 0;

  bool restorePending(String uid) =>
      !_restored.contains(uid) && _restoreFailedAt.containsKey(uid);

  bool get currentRestorePending {
    final uid = verifiedUid();
    return uid != null && restorePending(uid);
  }

  /// Merges the account's backup once per app session, before the profile
  /// is read. Offline, the phone's own data is used and the restore is
  /// retried at the next profile load after [restoreRetry], or at the next
  /// refresh.
  Future<void> restoreOnce() async {
    final uid = verifiedUid();
    if (uid == null || _restored.contains(uid)) return;
    final failedAt = _restoreFailedAt[uid];
    if (failedAt != null && _clock().difference(failedAt) < restoreRetry) {
      return;
    }
    await _trySync(uid, what: 'restored');
  }

  /// Uploads the current account's changes [pushDelay] after the last one.
  void schedulePush() {
    final uid = verifiedUid();
    if (uid == null) return;
    _pending[uid] = (_pending[uid] ?? 0) + 1;
    _pushTimer?.cancel();
    _pushTimer = Timer(pushDelay, () => unawaited(flush()));
  }

  /// Uploads the current account's pending changes now.
  Future<void> flush() async {
    _pushTimer?.cancel();
    _pushTimer = null;
    final uid = verifiedUid();
    if (uid == null || !hasPendingChanges(uid)) return;
    await _trySync(uid, what: 'saved');
  }

  /// Syncs the current account (app resumed or back online). Unless
  /// [force] is set, skipped when the last sync is under [refreshInterval]
  /// old and nothing is pending. Returns whether this phone's data changed.
  Future<bool> refresh({bool force = false}) async {
    final uid = verifiedUid();
    if (uid == null) return false;
    final last = _lastSyncAt[uid];
    if (!force &&
        last != null &&
        _clock().difference(last) < refreshInterval &&
        !hasPendingChanges(uid) &&
        !restorePending(uid)) {
      return false;
    }
    _pushTimer?.cancel();
    _pushTimer = null;
    return _trySync(uid, what: 'refreshed');
  }

  /// Drops an account's pending upload (its account is being deleted).
  void discard(String uid) {
    _pushTimer?.cancel();
    _pushTimer = null;
    _pending.remove(uid);
  }

  Future<bool> _trySync(String uid, {required String what}) async {
    final pendingAtStart = _pending[uid] ?? 0;
    try {
      final changed = await _sync(uid);
      _restored.add(uid);
      _restoreFailedAt.remove(uid);
      _lastSyncAt[uid] = _clock();
      // Changes made while this sync ran stay pending for the next one.
      final remaining = (_pending[uid] ?? 0) - pendingAtStart;
      if (remaining > 0) {
        _pending[uid] = remaining;
      } else {
        _pending.remove(uid);
      }
      return changed;
    } on Object catch (error) {
      if (!_restored.contains(uid)) _restoreFailedAt[uid] = _clock();
      appLog(
        error is LearnerBackupTooLargeException
            // Says what was refused and that nothing was lost.
            ? 'LearnLite: online backup not $what ($error)'
            : 'LearnLite: online backup not $what (${error.runtimeType})',
      );
      return false;
    }
  }

  /// Pulls the backup, merges it, then uploads the merged result when it
  /// differs. Returns whether the merge changed this phone's data.
  Future<bool> _sync(String uid) {
    final run = _queue.then((_) async {
      final remote = await store.read(uid).timeout(timeout);
      var changed = false;
      if (remote != null) {
        final before = jsonEncode(await database.exportLearnerBackup(uid));
        await database.mergeLearnerBackup(uid, remote);
        final after = await database.exportLearnerBackup(uid);
        changed = before != jsonEncode(after);
        if (jsonEncode(remote) != jsonEncode(after)) {
          await store.write(uid, after).timeout(timeout);
        }
      } else {
        await store
            .write(uid, await database.exportLearnerBackup(uid))
            .timeout(timeout);
      }
      return changed;
    });
    _queue = run.then((_) {}, onError: (Object _) {});
    return run;
  }
}
