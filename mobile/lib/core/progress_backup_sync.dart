import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'app_log.dart';
import 'learning_database.dart';
import 'progress_backup_store.dart';

enum BackupSyncState {
  /// Nothing tried yet in this session.
  idle,

  /// This build has no classroom server, or the learner is a guest.
  unavailable,
  syncing,
  synced,

  /// The last try failed (offline, server off, school network not joined).
  /// Progress stays on this phone and is sent on the next successful try.
  notSynced,
}

@immutable
class BackupSyncStatus {
  const BackupSyncStatus(this.state, {this.lastSynced, this.restored});

  final BackupSyncState state;
  final DateTime? lastSynced;

  /// What the last successful sync brought onto this phone.
  final BackupApplyResult? restored;

  /// One plain sentence for the learner.
  String get message => switch (state) {
    BackupSyncState.idle ||
    BackupSyncState.syncing => 'Saving your progress to the classroom server…',
    BackupSyncState.unavailable => 'Your progress is saved on this phone only. This app is not connected to a classroom server.',
    BackupSyncState.synced =>
      'Your progress is backed up on the classroom server.',
    BackupSyncState.notSynced => 'Not synced yet. Your progress is safe on this phone and will be backed up when the classroom server can be reached.',
  };
}

/// Keeps the signed-in learner's progress backed up on the classroom server
/// and restores it on a fresh install or another phone.
///
/// Each sync sends this phone's full snapshot and applies the merged backup
/// the server returns, so offline work needs no separate queue: it stays in
/// the local database and goes up with the next successful sync. A failed
/// sync is retried every [retryInterval] while the app is open, and on
/// [syncSoon] (after a lesson, a quiz, a profile save, or when the app
/// returns to the foreground).
class ProgressBackupSync {
  ProgressBackupSync({
    required this.database,
    required this.endpoint,
    required this.idTokenProvider,
    required this.uidProvider,
    http.Client? client,
    this.timeout = const Duration(seconds: 12),
    this.debounce = const Duration(seconds: 3),
    this.retryInterval = const Duration(minutes: 2),
  }) : _client = client ?? http.Client();

  final LearningDatabase database;

  /// The `learner/backup` address, or null without a usable server.
  final Uri? Function() endpoint;
  final Future<String?> Function() idTokenProvider;

  /// The signed-in learner's uid, or null for guests (never backed up).
  final String? Function() uidProvider;
  final Duration timeout;
  final Duration debounce;
  final Duration retryInterval;
  final http.Client _client;

  final status = ValueNotifier(const BackupSyncStatus(BackupSyncState.idle));

  Future<BackupSyncStatus>? _running;
  Timer? _debounceTimer;
  Timer? _retryTimer;
  bool _again = false;

  /// Syncs now. Never throws: a failure is reported through [status] and
  /// retried later. Calls during a sync run once more after it.
  Future<BackupSyncStatus> sync() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _syncOnce().whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        unawaited(sync());
      }
    });
  }

  /// Syncs after [debounce], so a burst of answers sends one request.
  void syncSoon() {
    if (uidProvider() == null || endpoint() == null) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () => unawaited(sync()));
  }

  Future<BackupSyncStatus> _syncOnce() async {
    final uid = uidProvider();
    final address = endpoint();
    if (uid == null || address == null) {
      return _set(const BackupSyncStatus(BackupSyncState.unavailable));
    }
    _set(
      BackupSyncStatus(
        BackupSyncState.syncing,
        lastSynced: status.value.lastSynced,
      ),
    );
    try {
      final token = await idTokenProvider();
      if (token == null || token.trim().isEmpty) {
        throw StateError('no sign-in token');
      }
      final snapshot = await database.progressSnapshot(uid);
      final response = await _client
          .put(
            address,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(snapshot),
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final body = jsonDecode(response.body);
      final backup = body is Map ? body['backup'] : null;
      // The learner may have signed out while the request was running.
      if (uidProvider() != uid) {
        return _set(const BackupSyncStatus(BackupSyncState.idle));
      }
      final restored = backup is Map<String, dynamic>
          ? await database.applyProgressBackup(uid, backup)
          : null;
      _retryTimer?.cancel();
      _retryTimer = null;
      return _set(
        BackupSyncStatus(
          BackupSyncState.synced,
          lastSynced: DateTime.now(),
          restored: restored,
        ),
      );
    } on Object catch (error) {
      appLog(
        'LearnLite: progress backup not synced (${error.runtimeType}: $error)',
      );
      _retryTimer ??= Timer.periodic(retryInterval, (_) => unawaited(sync()));
      return _set(
        BackupSyncStatus(
          BackupSyncState.notSynced,
          lastSynced: status.value.lastSynced,
        ),
      );
    }
  }

  BackupSyncStatus _set(BackupSyncStatus value) {
    status.value = value;
    return value;
  }

  /// Stops retries (sign-out).
  void reset() {
    _debounceTimer?.cancel();
    _retryTimer?.cancel();
    _debounceTimer = null;
    _retryTimer = null;
    status.value = const BackupSyncStatus(BackupSyncState.idle);
  }
}

/// Implemented by gateways that back up a signed-in learner's progress.
abstract interface class ProgressBackupProvider {
  ProgressBackupSync get backupSync;
}
