import 'dart:async';

import 'package:flutter/foundation.dart';

enum StartupStageState { pending, active, done, skipped, failed }

/// One real startup task (opening the database, starting Firebase, ...).
class StartupStage {
  StartupStage(this.id, this.label);

  final String id;

  /// What the learner sees while the stage runs ("Preparing lessons").
  final String label;
  StartupStageState state = StartupStageState.pending;

  bool get settled => state == StartupStageState.done || state == StartupStageState.skipped;
}

/// Progress of the app's startup, as a count of real stages.
///
/// The percentage is the share of known stages that have finished (or were
/// not needed, for example the role check for a signed-out account), with
/// the stage now running counted as half done so the bar moves as soon as
/// startup begins. It is never based on time and reaches 100% only when
/// every stage has settled.
class StartupProgress extends ChangeNotifier {
  StartupProgress(
    List<(String, String)> stages, {
    this.slowAfter = const Duration(seconds: 12),
  }) : stages = [for (final (id, label) in stages) StartupStage(id, label)];

  /// Stages of the student build (Android), in order.
  factory StartupProgress.student() => StartupProgress(const [
        (database, 'Opening your learning database'),
        (vocabulary, 'Checking the vocabulary list'),
        (savedData, 'Checking saved learning data'),
        (lessons, 'Preparing lessons'),
        (firebase, 'Starting secure sign-in'),
        (session, 'Restoring your sign-in'),
        (profile, 'Loading your profile'),
        (role, 'Checking your account'),
      ]);

  /// Stages of the admin build (web), in order.
  factory StartupProgress.admin() => StartupProgress(const [
        (firebase, 'Starting secure sign-in'),
        (session, 'Checking your saved session'),
      ]);

  static const database = 'database';
  static const vocabulary = 'vocabulary';
  static const savedData = 'saved-data';
  static const lessons = 'lessons';
  static const firebase = 'firebase';
  static const session = 'session';
  static const profile = 'profile';
  static const role = 'role';

  final List<StartupStage> stages;

  /// After this long in one stage the screen says it is taking longer than
  /// usual. Nothing is cancelled: each stage has its own timeout or fallback.
  final Duration slowAfter;

  String? _error;
  String? _notice;
  bool _slow = false;
  Timer? _slowTimer;
  bool _notifyScheduled = false;
  bool _disposed = false;

  /// Why startup stopped (shown with a retry button), or null.
  String? get error => _error;
  bool get failed => _error != null;

  /// A non-blocking note, for example that sign-in is unavailable offline.
  String? get notice => _notice;

  bool get slow => _slow;

  int get total => stages.length;
  int get settledCount => stages.where((s) => s.settled).length;
  bool get finished => stages.every((s) => s.settled);

  /// 0 to 1: settled stages, plus half of the stage now running.
  double get fraction {
    if (total == 0) return 1;
    final running = stages.any((s) => s.state == StartupStageState.active);
    return (settledCount + (running ? 0.5 : 0)) / total;
  }

  /// Whole percent, rounded down so 100 appears only when [finished].
  int get percent => finished ? 100 : (fraction * 100).floor();

  StartupStage? get active {
    for (final stage in stages) {
      if (stage.state == StartupStageState.active || stage.state == StartupStageState.failed) {
        return stage;
      }
    }
    return null;
  }

  /// One-based number of the stage now running, for "Step 3 of 8".
  int get step {
    final current = active;
    if (current != null) return stages.indexOf(current) + 1;
    return finished ? total : settledCount + 1;
  }

  String get status {
    if (finished) return 'Ready';
    return active?.label ?? _next?.label ?? 'Starting LearnLite';
  }

  StartupStage? get _next {
    for (final stage in stages) {
      if (!stage.settled) return stage;
    }
    return null;
  }

  StartupStage? _stage(String id) {
    for (final stage in stages) {
      if (stage.id == id) return stage;
    }
    return null;
  }

  void begin(String id) {
    final stage = _stage(id);
    if (stage == null || stage.settled || stage.state == StartupStageState.active) return;
    stage.state = StartupStageState.active;
    _error = null;
    _restartSlowTimer();
    _changed();
  }

  void complete(String id) => _settle(id, StartupStageState.done);

  /// The stage is not needed this time (for example no account is signed in).
  void skip(String id) => _settle(id, StartupStageState.skipped);

  /// Marks every stage that is not needed any more as skipped, when the app
  /// leaves the startup screen early (login screen, verification screen).
  void finishRemaining() {
    var changed = false;
    for (final stage in stages) {
      if (!stage.settled && stage.state != StartupStageState.failed) {
        stage.state = StartupStageState.skipped;
        changed = true;
      }
    }
    if (changed) {
      _stopSlowTimer();
      _changed();
    }
  }

  void fail(String id, String message) {
    final stage = _stage(id);
    if (stage == null) return;
    stage.state = StartupStageState.failed;
    _error = message;
    _stopSlowTimer();
    _changed();
  }

  /// Before a retry: the failed stage runs again.
  void clearFailure() {
    for (final stage in stages) {
      if (stage.state == StartupStageState.failed) stage.state = StartupStageState.pending;
    }
    _error = null;
    _changed();
  }

  void note(String message) {
    _notice = message;
    _changed();
  }

  /// Runs [task] as stage [id]: begin, then complete, or fail and rethrow.
  Future<T> run<T>(String id, Future<T> Function() task, {String? failure}) async {
    begin(id);
    try {
      final result = await task();
      complete(id);
      return result;
    } catch (_) {
      fail(id, failure ?? '${_stage(id)?.label ?? 'Startup'} failed.');
      rethrow;
    }
  }

  void _settle(String id, StartupStageState state) {
    final stage = _stage(id);
    if (stage == null || stage.settled) return;
    stage.state = state;
    _stopSlowTimer();
    if (stages.any((s) => s.state == StartupStageState.active)) _restartSlowTimer();
    _changed();
  }

  void _restartSlowTimer() {
    _slowTimer?.cancel();
    _slow = false;
    _slowTimer = Timer(slowAfter, () {
      _slow = true;
      _changed();
    });
  }

  void _stopSlowTimer() {
    _slowTimer?.cancel();
    _slowTimer = null;
    _slow = false;
  }

  /// Stages are often reported from inside `build` (the auth gate reports
  /// what it is about to show), so listeners are told in a microtask, never
  /// during a build. Several changes in a row cause one notification.
  void _changed() {
    if (_notifyScheduled || _disposed) return;
    _notifyScheduled = true;
    scheduleMicrotask(() {
      _notifyScheduled = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _slowTimer?.cancel();
    super.dispose();
  }
}
