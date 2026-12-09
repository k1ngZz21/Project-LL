import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../app_log.dart';

/// Whether one online service answered the last check.
enum Reachability {
  /// Not checked yet.
  unknown,
  reachable,
  unreachable,

  /// This build has no address for the service, so it is never checked.
  notConfigured,
}

/// The app-wide connection state shown to the learner.
enum ConnectionMode {
  /// The first check has not finished yet.
  checking,

  /// The Internet answers, and so does the classroom server (or this build
  /// has none).
  online,

  /// The Internet answers but the classroom server does not.
  limited,

  /// No Internet. The classroom server may still answer on the classroom
  /// Wi-Fi, which the feature list reports separately.
  offline,
}

/// One result of [ConnectivityMonitor]: each service is checked on its own,
/// because a Wi-Fi connection does not prove Internet access and Internet
/// access does not prove the classroom server or Firebase answer.
@immutable
class ConnectivitySnapshot {
  const ConnectivitySnapshot({
    this.hasNetwork = false,
    this.internet = Reachability.unknown,
    this.classroomServer = Reachability.unknown,
    this.firebase = Reachability.unknown,
    this.checkedAt,
  });

  /// The device reports a Wi-Fi, mobile data or Ethernet link.
  final bool hasNetwork;
  final Reachability internet;
  final Reachability classroomServer;
  final Reachability firebase;

  /// When the last check finished; null before the first one.
  final DateTime? checkedAt;

  ConnectionMode get mode {
    if (checkedAt == null) return ConnectionMode.checking;
    if (internet != Reachability.reachable) return ConnectionMode.offline;
    if (classroomServer == Reachability.unreachable) {
      return ConnectionMode.limited;
    }
    return ConnectionMode.online;
  }

  @override
  bool operator ==(Object other) =>
      other is ConnectivitySnapshot &&
      other.hasNetwork == hasNetwork &&
      other.internet == internet &&
      other.classroomServer == classroomServer &&
      other.firebase == firebase &&
      other.checkedAt == checkedAt;

  @override
  int get hashCode =>
      Object.hash(hasNetwork, internet, classroomServer, firebase, checkedAt);
}

/// The device's network link: Wi-Fi, mobile data, Ethernet or none.
/// Abstracted so tests do not need the platform plugin.
abstract interface class NetworkLinkSource {
  Future<bool> hasLink();
  Stream<bool> get changes;
}

/// [NetworkLinkSource] from `connectivity_plus`.
class PluginNetworkLinkSource implements NetworkLinkSource {
  PluginNetworkLinkSource([Connectivity? connectivity])
    : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  static bool _linked(List<ConnectivityResult> results) =>
      results.any((result) => result != ConnectivityResult.none);

  @override
  Future<bool> hasLink() async {
    try {
      return _linked(await _connectivity.checkConnectivity());
    } on Object catch (error) {
      // Unknown link: let the reachability checks decide.
      appLog('LearnLite: network link check failed (${error.runtimeType})');
      return true;
    }
  }

  @override
  Stream<bool> get changes => _connectivity.onConnectivityChanged.map(_linked);
}

/// Answers whether one service can be reached. Never throws.
typedef ReachabilityProbe = Future<bool> Function();

/// HTTP checks used by [ConnectivityMonitor]. Each request is a plain GET
/// with no learner data, no account and no token.
class HttpReachabilityProbes {
  HttpReachabilityProbes({http.Client? client, this.timeout = _timeout})
    : _client = client ?? http.Client();

  static const _timeout = Duration(seconds: 5);

  /// Public "connectivity check" pages that answer 204 (or 200) without a
  /// body. Two providers, so one being blocked does not look like no
  /// Internet.
  static final internetCheckUrls = [
    Uri.parse('https://www.gstatic.com/generate_204'),
    Uri.parse('https://cp.cloudflare.com/generate_204'),
  ];

  /// Firebase Authentication and Cloud Firestore hosts. Any HTTP answer
  /// (even 404) proves the service can be reached; only a failed
  /// connection or a server error does not.
  static final firebaseCheckUrls = [
    Uri.parse('https://identitytoolkit.googleapis.com/'),
    Uri.parse('https://firestore.googleapis.com/'),
  ];

  final http.Client _client;
  final Duration timeout;

  Future<int?> _status(Uri uri) async {
    try {
      final response = await _client.get(uri).timeout(timeout);
      return response.statusCode;
    } on Object catch (error) {
      // Logged by type only: the text can include the address.
      appLog('LearnLite: reachability check failed (${error.runtimeType})');
      return null;
    }
  }

  /// True when any check page answers as expected.
  Future<bool> internet() =>
      _any(internetCheckUrls, (status) => status == 204 || status == 200);

  /// True when both Firebase hosts answer.
  Future<bool> firebase() async {
    final results = await Future.wait(
      firebaseCheckUrls.map((uri) => _status(uri)),
    );
    return results.every((status) => status != null && status < 500);
  }

  /// True when `GET {base}/health` answers 200 for any address.
  ReachabilityProbe classroomServer(List<String> addresses) =>
      () => _any([
        for (final base in addresses)
          Uri.parse(
            '${base.endsWith('/') ? base.substring(0, base.length - 1) : base}'
            '/health',
          ),
      ], (status) => status == 200);

  Future<bool> _any(List<Uri> uris, bool Function(int status) ok) async {
    if (uris.isEmpty) return false;
    final completer = Completer<bool>();
    var pending = uris.length;
    for (final uri in uris) {
      unawaited(
        _status(uri).then((status) {
          pending--;
          if (completer.isCompleted) return;
          if (status != null && ok(status)) {
            completer.complete(true);
          } else if (pending == 0) {
            completer.complete(false);
          }
        }),
      );
    }
    return completer.future;
  }

  void close() => _client.close();
}

/// The one source of truth for LearnLite's Online, Limited and Offline
/// states. Screens read [snapshot] (through `ConnectivityScope`) instead of
/// running their own checks.
///
/// Checks run at start, when the network link changes (after a short
/// settle delay), when the app returns to the foreground, and on [recheck].
/// One check runs at a time; each probe has its own timeout, so nothing
/// waits forever. While the Internet or the classroom server does not
/// answer, a few spaced retries follow, then it waits for the next event.
///
/// Local lessons, quizzes, the dictionary and saved progress never depend
/// on this: it only reports, it never blocks or clears anything.
class ConnectivityMonitor extends ChangeNotifier {
  ConnectivityMonitor({
    required this._link,
    required this._internetProbe,
    ReachabilityProbe? classroomServerProbe,
    this._firebaseProbe,
    this.settleDelay = const Duration(milliseconds: 1500),
    this.retryDelays = const [
      Duration(seconds: 10),
      Duration(seconds: 30),
      Duration(seconds: 90),
    ],
    DateTime Function()? clock,
    this._listenToLifecycle = true,
  }) : _serverProbe = classroomServerProbe,
       _clock = clock ?? DateTime.now;

  /// The production monitor: `connectivity_plus` for the link, HTTP checks
  /// for the Internet, the classroom server [serverAddresses] (empty: none
  /// configured) and Firebase (when [firebaseConfigured]).
  factory ConnectivityMonitor.forDevice({
    required List<String> serverAddresses,
    required bool firebaseConfigured,
  }) {
    final probes = HttpReachabilityProbes();
    // A browser blocks the check pages (no CORS headers) and reports its
    // own online state, so the web build trusts that state instead.
    Future<bool> online() async => true;
    return ConnectivityMonitor(
      link: PluginNetworkLinkSource(),
      internetProbe: kIsWeb ? online : probes.internet,
      classroomServerProbe: serverAddresses.isEmpty
          ? null
          : probes.classroomServer(serverAddresses),
      firebaseProbe: !firebaseConfigured
          ? null
          : (kIsWeb ? online : probes.firebase),
    ).._onDispose = probes.close;
  }

  final NetworkLinkSource _link;
  final ReachabilityProbe _internetProbe;
  final ReachabilityProbe? _serverProbe;
  final ReachabilityProbe? _firebaseProbe;
  final DateTime Function() _clock;
  final bool _listenToLifecycle;

  /// Wait after a link change before checking, so a flapping Wi-Fi
  /// produces one check instead of many.
  final Duration settleDelay;

  /// Waits between retries while the Internet or server does not answer.
  final List<Duration> retryDelays;

  ConnectivitySnapshot _snapshot = const ConnectivitySnapshot();
  StreamSubscription<bool>? _linkSubscription;
  AppLifecycleListener? _lifecycle;
  Timer? _settleTimer;
  Timer? _retryTimer;
  int _retries = 0;
  Future<void>? _running;
  bool _again = false;
  bool _started = false;
  bool _disposed = false;
  VoidCallback? _onDispose;

  ConnectivitySnapshot get snapshot => _snapshot;
  ConnectionMode get mode => _snapshot.mode;

  /// A check is running (the last result stays on screen meanwhile).
  bool get isChecking => _running != null;

  /// Starts listening and runs the first check. Safe to call twice.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _linkSubscription = _link.changes.listen(
      (_) => _scheduleSettled(),
      onError: (Object error) =>
          appLog('LearnLite: network change stream failed ($error)'),
    );
    if (_listenToLifecycle) {
      _lifecycle = AppLifecycleListener(onResume: recheck);
    }
    unawaited(recheck());
  }

  void _scheduleSettled() {
    _settleTimer?.cancel();
    _settleTimer = Timer(settleDelay, () {
      _settleTimer = null;
      _retries = 0;
      unawaited(recheck());
    });
  }

  /// Checks every service now. A call during a check runs one more check
  /// right after it instead of a second one in parallel.
  Future<void> recheck() {
    if (_disposed) return Future.value();
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    _retryTimer?.cancel();
    _retryTimer = null;
    final future = _checkLoop();
    _running = future;
    notifyListeners();
    return future;
  }

  Future<void> _checkLoop() async {
    try {
      do {
        _again = false;
        await _checkOnce();
      } while (_again && !_disposed);
    } finally {
      _running = null;
      if (!_disposed) {
        _scheduleRetryIfNeeded();
        notifyListeners();
      }
    }
  }

  Future<void> _checkOnce() async {
    final hasNetwork = await _link.hasLink();
    Reachability internet;
    Reachability server;
    Reachability firebase;
    if (!hasNetwork) {
      // No link at all: nothing can answer, so no request is sent.
      internet = Reachability.unreachable;
      server = _serverProbe == null
          ? Reachability.notConfigured
          : Reachability.unreachable;
      firebase = _firebaseProbe == null
          ? Reachability.notConfigured
          : Reachability.unreachable;
    } else {
      final results = await Future.wait([
        _run(_internetProbe),
        _run(_serverProbe),
        _run(_firebaseProbe),
      ]);
      internet = results[0];
      server = results[1];
      // Firebase cannot be reached without the Internet, whatever a cached
      // answer says.
      firebase = internet == Reachability.reachable
          ? results[2]
          : (_firebaseProbe == null
                ? Reachability.notConfigured
                : Reachability.unreachable);
    }
    if (_disposed) return;
    _snapshot = ConnectivitySnapshot(
      hasNetwork: hasNetwork,
      internet: internet,
      classroomServer: server,
      firebase: firebase,
      checkedAt: _clock(),
    );
  }

  static Future<Reachability> _run(ReachabilityProbe? probe) async {
    if (probe == null) return Reachability.notConfigured;
    try {
      return await probe() ? Reachability.reachable : Reachability.unreachable;
    } on Object catch (error) {
      appLog('LearnLite: reachability probe failed (${error.runtimeType})');
      return Reachability.unreachable;
    }
  }

  void _scheduleRetryIfNeeded() {
    final s = _snapshot;
    final needsRetry =
        s.hasNetwork &&
        (s.internet == Reachability.unreachable ||
            s.classroomServer == Reachability.unreachable);
    if (!needsRetry) {
      _retries = 0;
      return;
    }
    if (_retries >= retryDelays.length) return;
    _retryTimer = Timer(retryDelays[_retries++], () {
      _retryTimer = null;
      unawaited(recheck());
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _settleTimer?.cancel();
    _retryTimer?.cancel();
    unawaited(_linkSubscription?.cancel());
    _lifecycle?.dispose();
    _onDispose?.call();
    super.dispose();
  }
}
