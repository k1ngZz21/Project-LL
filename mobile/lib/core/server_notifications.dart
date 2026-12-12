import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';
import 'server_content_sync.dart';

/// An announcement from the classroom's administrators.
class LearnerNotification {
  const LearnerNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.createdAt,
    this.expiresAt,
    this.read = false,
  });

  /// Null when [json] is not a complete announcement.
  static LearnerNotification? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final title = json['title'];
    final body = json['body'];
    final created = json['created_at'] is String
        ? DateTime.tryParse(json['created_at'] as String)
        : null;
    if (id is! int || title is! String || body is! String || created == null) {
      return null;
    }
    final expires = json['expires_at'] is String
        ? DateTime.tryParse(json['expires_at'] as String)
        : null;
    return LearnerNotification(
      id: id,
      title: title,
      body: body,
      createdAt: created,
      expiresAt: expires,
      read: json['read_at'] != null || json['read'] == true,
    );
  }

  final int id;
  final String title;
  final String body;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final bool read;

  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());

  LearnerNotification asRead() => LearnerNotification(
    id: id,
    title: title,
    body: body,
    createdAt: createdAt,
    expiresAt: expiresAt,
    read: true,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'body': body,
    'created_at': createdAt.toIso8601String(),
    'expires_at': expiresAt?.toIso8601String(),
    'read': read,
  };
}

/// In-app announcements from the classroom server (`GET /notifications`).
/// There are no push messages: the app asks when it can reach the server
/// and keeps the last answer on the phone, per account, so announcements
/// can still be read offline until they expire.
///
/// Nothing here throws: a missing server, an expired sign-in or a refused
/// account leaves the stored copy as it is.
class ServerNotifications {
  ServerNotifications({
    required this.server,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  /// Gives the server address, the HTTPS rules and the verified sign-in.
  final ServerContentSync server;
  final Duration timeout;
  final http.Client _client;

  static String _key(String uid) => 'server_notifications:$uid';

  /// The announcements stored on this phone for [uid], newest first.
  Future<List<LearnerNotification>> cached(String uid) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key(uid));
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (LearnerNotification.fromJson(item) case final n?)
            if (!n.isExpired) n,
      ];
    } on Object catch (error) {
      appLog('LearnLite: stored announcements unreadable (${error.runtimeType})');
      return const [];
    }
  }

  Future<void> _store(String uid, List<LearnerNotification> list) async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        _key(uid),
        jsonEncode([for (final n in list) n.toJson()]),
      );
    } on Object catch (error) {
      appLog('LearnLite: announcements not stored (${error.runtimeType})');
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

  /// Asks the server for [uid]'s current announcements and stores them.
  /// Returns null when the server could not be asked; the stored copy is
  /// then unchanged. Read marks made offline are kept.
  Future<List<LearnerNotification>?> refresh(String uid) async {
    final endpoint = server.endpoint('notifications');
    if (endpoint == null) return null;
    final token = await _token();
    if (token == null) return null;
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
      if (response.statusCode != 200) {
        appLog(
          'LearnLite: announcements not fetched (HTTP ${response.statusCode})',
        );
        return null;
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! List) return null;
      final readHere = {
        for (final n in await cached(uid))
          if (n.read) n.id,
      };
      final fromServer = [
        for (final item in decoded) ?LearnerNotification.fromJson(item),
      ];
      final list = [
        for (final n in fromServer) readHere.contains(n.id) ? n.asRead() : n,
      ];
      await _store(uid, list);
      // Read marks made while offline reach the server now.
      for (final n in fromServer) {
        if (!n.read && readHere.contains(n.id)) {
          unawaited(_sendRead(n.id, token));
        }
      }
      return list;
    } on Object catch (error) {
      appLog('LearnLite: announcements not fetched (${error.runtimeType})');
      return null;
    }
  }

  /// Marks [id] read on this phone at once, and on the server when it can
  /// be reached (otherwise at the next [refresh]).
  Future<void> markRead(String uid, int id) async {
    final list = await cached(uid);
    await _store(uid, [for (final n in list) n.id == id ? n.asRead() : n]);
    final token = await _token();
    if (token != null) await _sendRead(id, token);
  }

  Future<void> _sendRead(int id, String token) async {
    final endpoint = server.endpoint('notifications/$id/read');
    if (endpoint == null) return;
    try {
      await _client
          .post(endpoint, headers: {'Authorization': 'Bearer $token'})
          .timeout(timeout);
    } on Object catch (error) {
      appLog('LearnLite: read mark not sent (${error.runtimeType})');
    }
  }
}

/// Implemented by gateways that can show classroom announcements.
abstract interface class NotificationsProvider {
  ServerNotifications get notifications;

  /// The signed-in account whose announcements are shown, or null.
  String? get notificationsUid;
}
