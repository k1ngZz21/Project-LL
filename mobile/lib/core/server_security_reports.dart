import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';
import 'server_content_sync.dart';

/// What a learner can report (the server accepts exactly these).
const securityReportCategories = <(String, String)>[
  ('account_access', 'Someone else used or tried to use my account'),
  ('suspicious_message', 'A message or link asked for my password'),
  ('lost_device', 'My phone was lost or stolen'),
  ('data_privacy', 'My information was shown or shared wrongly'),
  ('other', 'Something else'),
];

const securityReportMinLength = 10;
const securityReportMaxLength = 2000;

/// A report written on this phone and not yet accepted by the server.
class PendingSecurityReport {
  const PendingSecurityReport({
    required this.clientReportId,
    required this.category,
    required this.description,
    required this.createdAt,
  });

  static PendingSecurityReport? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['client_report_id'];
    final category = json['category'];
    final description = json['description'];
    final created = json['created_at'] is String
        ? DateTime.tryParse(json['created_at'] as String)
        : null;
    if (id is! String ||
        category is! String ||
        description is! String ||
        created == null) {
      return null;
    }
    return PendingSecurityReport(
      clientReportId: id,
      category: category,
      description: description,
      createdAt: created,
    );
  }

  final String clientReportId;
  final String category;
  final String description;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'client_report_id': clientReportId,
    'category': category,
    'description': description,
    'created_at': createdAt.toIso8601String(),
  };
}

/// A report the server has, with its review status.
class SentSecurityReport {
  const SentSecurityReport({
    required this.category,
    required this.status,
    required this.createdAt,
  });

  static SentSecurityReport? fromJson(Object? json) {
    if (json is! Map) return null;
    final category = json['category'];
    final status = json['status'];
    final created = json['created_at'] is String
        ? DateTime.tryParse(json['created_at'] as String)
        : null;
    if (category is! String || status is! String || created == null) {
      return null;
    }
    return SentSecurityReport(
      category: category,
      status: status,
      createdAt: created,
    );
  }

  final String category;

  /// open, reviewing or closed.
  final String status;
  final DateTime createdAt;
}

enum SecurityReportOutcome {
  /// The server stored it.
  sent,

  /// Kept on this phone; sent the next time the server can be reached.
  queued,
}

/// Suspected-incident reports to the classroom server (`POST
/// /security-reports`). A report is first stored on the phone with an ID
/// made here, then sent; a report that could not be sent stays queued and
/// is sent again later with the same ID, so the server stores it once.
///
/// The server takes the reporter from the verified sign-in, never from the
/// report. Nothing here throws.
class ServerSecurityReports {
  ServerSecurityReports({
    required this.server,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    Random? random,
  }) : _client = client ?? http.Client(),
       _random = random ?? Random.secure();

  final ServerContentSync server;
  final Duration timeout;
  final http.Client _client;
  final Random _random;

  static String _key(String uid) => 'pending_security_reports:$uid';

  String _newId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<List<PendingSecurityReport>> pending(String uid) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key(uid));
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded) ?PendingSecurityReport.fromJson(item),
      ];
    } on Object catch (error) {
      appLog('LearnLite: queued reports unreadable (${error.runtimeType})');
      return const [];
    }
  }

  Future<void> _storePending(
    String uid,
    List<PendingSecurityReport> list,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (list.isEmpty) {
      await prefs.remove(_key(uid));
    } else {
      await prefs.setString(
        _key(uid),
        jsonEncode([for (final r in list) r.toJson()]),
      );
    }
  }

  Future<String?> _token() async {
    try {
      final token = await server.idTokenProvider();
      return token == null || token.trim().isEmpty ? null : token;
    } on Object {
      return null;
    }
  }

  /// Queues the report on this phone, then tries to send everything queued.
  Future<SecurityReportOutcome> submit(
    String uid, {
    required String category,
    required String description,
  }) async {
    final report = PendingSecurityReport(
      clientReportId: _newId(),
      category: category,
      description: description.trim(),
      createdAt: DateTime.now(),
    );
    try {
      await _storePending(uid, [...await pending(uid), report]);
    } on Object catch (error) {
      appLog('LearnLite: report not queued (${error.runtimeType})');
    }
    final sent = await flush(uid);
    return sent.contains(report.clientReportId)
        ? SecurityReportOutcome.sent
        : SecurityReportOutcome.queued;
  }

  /// Sends queued reports. Returns the IDs the server accepted (or already
  /// had). A report the server refuses as invalid (400, 409, 422) is
  /// dropped, because sending it again cannot succeed.
  Future<Set<String>> flush(String uid) async {
    final queued = await pending(uid);
    if (queued.isEmpty) return const {};
    final endpoint = server.endpoint('security-reports');
    final token = await _token();
    if (endpoint == null || token == null) return const {};
    final done = <String>{};
    final dropped = <String>{};
    for (final report in queued) {
      try {
        final response = await _client
            .post(
              endpoint,
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode({
                'client_report_id': report.clientReportId,
                'category': report.category,
                'description': report.description,
              }),
            )
            .timeout(timeout);
        if (response.statusCode == 200 || response.statusCode == 201) {
          done.add(report.clientReportId);
        } else if (const {400, 409, 422}.contains(response.statusCode)) {
          dropped.add(report.clientReportId);
          appLog('LearnLite: report refused (HTTP ${response.statusCode})');
        } else {
          appLog('LearnLite: report not sent (HTTP ${response.statusCode})');
          break; // server down, rate limit or account problem: try later
        }
      } on Object catch (error) {
        appLog('LearnLite: report not sent (${error.runtimeType})');
        break;
      }
    }
    if (done.isNotEmpty || dropped.isNotEmpty) {
      try {
        // Read again: another report may have been queued meanwhile.
        await _storePending(uid, [
          for (final r in await pending(uid))
            if (!done.contains(r.clientReportId) &&
                !dropped.contains(r.clientReportId))
              r,
        ]);
      } on Object catch (error) {
        appLog('LearnLite: report queue not updated (${error.runtimeType})');
      }
    }
    return done;
  }

  /// The learner's own reports and their status, or null when the server
  /// could not be asked.
  Future<List<SentSecurityReport>?> sent() async {
    final endpoint = server.endpoint('security-reports');
    final token = await _token();
    if (endpoint == null || token == null) return null;
    try {
      final response = await _client
          .get(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List) return null;
      return [for (final item in decoded) ?SentSecurityReport.fromJson(item)];
    } on Object catch (error) {
      appLog('LearnLite: reports not fetched (${error.runtimeType})');
      return null;
    }
  }
}

/// Implemented by gateways that can send security reports.
abstract interface class SecurityReportsProvider {
  ServerSecurityReports get securityReports;

  /// The signed-in, verified account, or null.
  String? get securityReportsUid;
}
