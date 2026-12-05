import 'dart:async';

import 'package:http/http.dart' as http;

import '../../core/app_log.dart';

/// Chooses which LearnLite server the AI Tutor talks to.
///
/// The app may know two addresses: the classroom computer through the
/// Internet (the Cloudflare Tunnel, `LEARNLITE_API_BASE_URL`) and the same
/// computer on the classroom Wi-Fi (`LEARNLITE_LAN_API_BASE_URL`). They are
/// tried in that order with a quick `GET /health`; the first that answers
/// is used. When neither answers, [pick] returns null and the screen says
/// the Tutor needs a connection (lessons, vocabulary and quizzes keep
/// working offline).
///
/// Results are remembered ([healthyFor] after an answer, [failedFor] after
/// no answer), so a conversation does not probe before every question, and
/// probes running at the same time share one result. With a single
/// address nothing is probed: requests go straight to it, as before.
class TutorEndpointSelector {
  TutorEndpointSelector(
    List<String> candidates, {
    http.Client? client,
    this.probeTimeout = const Duration(seconds: 4),
    this.healthyFor = const Duration(seconds: 60),
    this.failedFor = const Duration(seconds: 15),
    DateTime Function()? clock,
  }) : candidates = List.unmodifiable(_distinct(candidates)),
       _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final List<String> candidates;
  final Duration probeTimeout;
  final Duration healthyFor;
  final Duration failedFor;
  final http.Client _client;
  final DateTime Function() _clock;

  final Map<String, ({bool healthy, DateTime at})> _results = {};
  Future<String?>? _picking;

  static List<String> _distinct(List<String> values) {
    final seen = <String>{};
    return [
      for (final value in values.map((value) => value.trim()))
        if (value.isNotEmpty && seen.add(_normalized(value))) value,
    ];
  }

  static String _normalized(String base) =>
      base.endsWith('/') ? base.substring(0, base.length - 1) : base;

  /// The address in use last, for tests and the status line.
  String? get current {
    for (final base in candidates) {
      final result = _results[base];
      if (result != null && result.healthy && _fresh(result)) return base;
    }
    return null;
  }

  /// True when the address is the classroom Wi-Fi one (not the first).
  bool isFallback(String base) =>
      candidates.length > 1 && base != candidates.first;

  bool _fresh(({bool healthy, DateTime at}) result) {
    final age = _clock().difference(result.at);
    return age < (result.healthy ? healthyFor : failedFor);
  }

  /// The first address that answers, or null when none does.
  Future<String?> pick() {
    if (candidates.isEmpty) return Future.value(null);
    if (candidates.length == 1) return Future.value(candidates.single);
    return _picking ??= _pick().whenComplete(() => _picking = null);
  }

  Future<String?> _pick() async {
    for (final base in candidates) {
      final known = _results[base];
      if (known != null && _fresh(known)) {
        if (known.healthy) return base;
        continue;
      }
      final healthy = await _probe(base);
      _results[base] = (healthy: healthy, at: _clock());
      if (healthy) return base;
    }
    return null;
  }

  Future<bool> _probe(String base) async {
    final uri = Uri.parse('${_normalized(base)}/health');
    try {
      final response = await _client.get(uri).timeout(probeTimeout);
      return response.statusCode == 200;
    } on Object catch (error) {
      // Logged by type only: the text can include the address.
      appLog('LearnLite: Tutor server check failed (${error.runtimeType})');
      return false;
    }
  }

  /// A request to [base] could not connect: the next [pick] tries the
  /// other address first instead of waiting for the result to expire.
  void markFailed(String base) {
    if (candidates.length > 1) {
      _results[base] = (healthy: false, at: _clock());
    }
  }

  /// Forgets every result (the learner pressed Retry).
  void reset() => _results.clear();

  void close() => _client.close();
}
