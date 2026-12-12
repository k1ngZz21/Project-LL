import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/auth/auth_models.dart';
import 'models.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.code});
  final String message;
  final int? statusCode;

  /// Why the server refused, when it said so in the X-LearnLite-Error
  /// header (for example [reauthRequiredCode]); null otherwise.
  final String? code;

  /// The server needs a password typed in the last few minutes before it
  /// starts an admin session (admin_security.py REAUTH_REQUIRED_CODE).
  static const reauthRequiredCode = 'reauth_required';

  bool get isReauthRequired => statusCode == 401 && code == reauthRequiredCode;
  @override
  String toString() => message;
}

/// The text an administrator sees for [error]: the plain message of
/// LearnLite's own errors, never the internal text of other exceptions
/// (a parser, type or platform error), which can name code, addresses or
/// data (requirement 15).
String plainErrorText(Object? error, {String fallback = 'Something went wrong. Try again.'}) {
  if (error is ApiException) return error.message;
  if (error is AuthFailure) return error.message;
  return fallback;
}

/// Client for the admin routes of backend/learnlite_api.
///
/// Every admin call sends the Firebase ID token as a Bearer token; the
/// backend checks the token and that the account's UID is listed in
/// FIREBASE_ADMIN_UIDS.
class LearnLiteApi {
  LearnLiteApi({
    required this.baseUrl,
    required this.tokenProvider,
    this.sessionProvider,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// Header that carries the admin session secret (admin_security.py).
  static const sessionHeader = 'X-Admin-Session';

  final String baseUrl;
  final Future<String> Function() tokenProvider;

  /// Current admin session secret, or null before the session starts.
  final String? Function()? sessionProvider;
  final http.Client _client;

  static const _timeout = Duration(seconds: 20);

  // ---- Server ----

  Future<HealthStatus> health() async => HealthStatus.fromJson(
    await _send('GET', '/health', auth: false) as Map<String, dynamic>,
  );

  // ---- Admin session ----

  /// Starts a server session after Firebase sign-in. Refused (403) for an
  /// account that is not an active administrator, and (401,
  /// [ApiException.isReauthRequired]) when the password was not typed in
  /// the last few minutes.
  /// Starts an admin session. [replaces] is the id of the session this page
  /// or app started before; the server ends it if it is the same account's.
  Future<StartedSession> startSession({String? replaces}) async =>
      StartedSession.fromJson(
        await _send(
              'POST',
              '/admin/sessions',
              session: false,
              body: replaces == null ? null : {'replaces': replaces},
            )
            as Map<String, dynamic>,
      );

  /// Roles and permissions as the server sees them now.
  Future<AdminIdentity> whoAmI() async => AdminIdentity.fromJson(
    await _send('GET', '/admin/session') as Map<String, dynamic>,
  );

  /// Ends a session on the server. Takes the credentials explicitly because
  /// the app has already forgotten them locally when this runs.
  Future<void> endSession({
    required String idToken,
    required String secret,
  }) async {
    final request =
        http.Request('DELETE', Uri.parse('$baseUrl/admin/sessions/current'))
          ..headers['Authorization'] = 'Bearer $idToken'
          ..headers[sessionHeader] = secret;
    await _client.send(request).timeout(_timeout);
  }

  Future<List<AdminSessionInfo>> sessions({bool all = false}) async {
    final list = await _send(
      'GET',
      '/admin/sessions',
      query: {'scope': all ? 'all' : 'mine'},
    ) as List;
    return [
      for (final s in list)
        AdminSessionInfo.fromJson(s as Map<String, dynamic>),
    ];
  }

  Future<void> revokeSession(String id) =>
      _send('POST', '/admin/sessions/$id/revoke');

  Future<void> revokeAllSessions(String uid) =>
      _send('POST', '/admin/admins/$uid/sessions/revoke');

  // ---- Administrators ----

  Future<List<AdminAccount>> admins() async {
    final list = await _send('GET', '/admin/admins') as List;
    return [
      for (final a in list) AdminAccount.fromJson(a as Map<String, dynamic>),
    ];
  }

  Future<void> createAdmin({
    required String uid,
    String? email,
    required List<String> roles,
  }) => _send(
    'POST',
    '/admin/admins',
    body: {
      'uid': uid.trim(),
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      'roles': roles,
    },
  );

  Future<void> updateAdmin(
    String uid, {
    required int expectedVersion,
    List<String>? roles,
    String? status,
  }) => _send(
    'PATCH',
    '/admin/admins/$uid',
    body: {
      'expected_version': expectedVersion,
      'roles': ?roles,
      'status': ?status,
    },
  );

  // ---- Audit and security ----

  Future<AuditPage> audit({
    int limit = 50,
    int? beforeSeq,
    String outcome = '',
    String action = '',
  }) async => AuditPage.fromJson(
    await _send(
      'GET',
      '/admin/audit',
      query: {
        'limit': '$limit',
        if (beforeSeq != null) 'before_seq': '$beforeSeq',
        if (outcome.isNotEmpty) 'outcome': outcome,
        if (action.isNotEmpty) 'action': action,
      },
    ) as Map<String, dynamic>,
  );

  Future<AuditVerification> verifyAudit() async => AuditVerification.fromJson(
    await _send('GET', '/admin/audit/verify') as Map<String, dynamic>,
  );

  Future<SecurityOverview> securityOverview() async =>
      SecurityOverview.fromJson(
        await _send('GET', '/admin/security/overview') as Map<String, dynamic>,
      );

  Future<AdminSummary> summary() async => AdminSummary.fromJson(
    await _send('GET', '/admin/summary') as Map<String, dynamic>,
  );

  // ---- Modules ----

  Future<List<LearnModule>> modules() async {
    final list = await _send('GET', '/admin/modules') as List;
    return [
      for (final m in list) LearnModule.fromJson(m as Map<String, dynamic>),
    ];
  }

  Future<LearnModule> saveModule({
    int? id,
    required String title,
    required String description,
    required List<LessonDraft> lessons,
    String? expectedUpdatedAt,
  }) async {
    final body = {
      'title': title.trim(),
      'description': description.trim(),
      'lessons': [for (final l in lessons) l.toInput()],
      if (id != null && expectedUpdatedAt != null)
        'expected_updated_at': expectedUpdatedAt,
    };
    final json = id == null
        ? await _send('POST', '/admin/modules', body: body)
        : await _send('PUT', '/admin/modules/$id', body: body);
    return LearnModule.fromJson(json as Map<String, dynamic>);
  }

  /// Returns the module's new updated_at, or null when the server sent none.
  Future<String?> setPublished(int id, bool published) async {
    final json = await _send(
      'PATCH',
      '/admin/modules/$id/publication',
      body: {'is_published': published},
    );
    return json is Map && json['updated_at'] is String
        ? json['updated_at'] as String
        : null;
  }

  Future<void> deleteModule(int id) => _send('DELETE', '/admin/modules/$id');

  // ---- Dictionary ----

  Future<List<DictionaryEntry>> dictionary({String query = ''}) async {
    final list =
        await _send('GET', '/admin/dictionary', query: {'q': query}) as List;
    return [
      for (final e in list) DictionaryEntry.fromJson(e as Map<String, dynamic>),
    ];
  }

  Future<DictionaryEntry> createEntry(Map<String, Object?> fields) async =>
      DictionaryEntry.fromJson(
        await _send('POST', '/admin/dictionary', body: fields)
            as Map<String, dynamic>,
      );

  /// Sends only the fields that changed. The backend resets verification
  /// when any text field changes.
  Future<DictionaryEntry> updateEntry(
    int id,
    Map<String, Object?> changes,
  ) async => DictionaryEntry.fromJson(
    await _send('PATCH', '/admin/dictionary/$id', body: changes)
        as Map<String, dynamic>,
  );

  /// The backend deactivates (hides) the entry; it is not erased.
  Future<void> deactivateEntry(int id) =>
      _send('DELETE', '/admin/dictionary/$id');

  // ---- Learners (progress reports, D8) ----

  Future<List<LearnerSummary>> learners() async {
    final list = await _send('GET', '/admin/learners') as List;
    return [
      for (final l in list) LearnerSummary.fromJson(l as Map<String, dynamic>),
    ];
  }

  /// Learner accounts that have signed in to this server, with their status.
  Future<List<LearnerAccount>> learnerAccounts() async {
    final list = await _send('GET', '/admin/learner-accounts') as List;
    return [
      for (final a in list) LearnerAccount.fromJson(a as Map<String, dynamic>),
    ];
  }

  /// Deactivates or reactivates a learner account. Returns the server's
  /// answer; `firebase` is `done`, `skipped`, `failed` or `unavailable`.
  Future<Map<String, dynamic>> setLearnerStatus(
    String uid, {
    required bool deactivate,
    required String reason,
    required int expectedVersion,
  }) async => await _send(
    'POST',
    '/admin/learner-accounts/${Uri.encodeComponent(uid)}/${deactivate ? 'deactivate' : 'reactivate'}',
    body: {'reason': reason, 'expected_version': expectedVersion},
  ) as Map<String, dynamic>;

  // ---- Notifications ----

  Future<List<AdminNotification>> notifications() async {
    final list = await _send('GET', '/admin/notifications') as List;
    return [
      for (final n in list)
        AdminNotification.fromJson(n as Map<String, dynamic>),
    ];
  }

  /// Sends an announcement. [requestId] is chosen once per announcement, so
  /// sending again after a lost answer does not create a second one.
  Future<AdminNotification> sendNotification({
    required String requestId,
    required String title,
    required String body,
    String? targetUid,
    int expiresInDays = 14,
  }) async => AdminNotification.fromJson(
    await _send(
      'POST',
      '/admin/notifications',
      body: {
        'client_request_id': requestId,
        'title': title.trim(),
        'body': body.trim(),
        'target_uid': ?targetUid,
        'expires_in_days': expiresInDays,
      },
    ) as Map<String, dynamic>,
  );

  Future<AdminNotification> withdrawNotification(int id) async =>
      AdminNotification.fromJson(
        await _send('POST', '/admin/notifications/$id/withdraw')
            as Map<String, dynamic>,
      );

  // ---- Security reports and learner activity (stage 6) ----

  Future<List<SecurityReport>> securityReports() async {
    final list = await _send('GET', '/admin/security-reports') as List;
    return [
      for (final r in list) SecurityReport.fromJson(r as Map<String, dynamic>),
    ];
  }

  /// Moves a report to [status]. Closing needs a note; [expectedVersion]
  /// refuses a save over someone else's newer change (409).
  Future<SecurityReport> reviewSecurityReport(
    int id, {
    required String status,
    String? note,
    required int expectedVersion,
  }) async => SecurityReport.fromJson(
    await _send(
      'POST',
      '/admin/security-reports/$id',
      body: {
        'status': status,
        'resolution_note': ?note,
        'expected_version': expectedVersion,
      },
    ) as Map<String, dynamic>,
  );

  Future<LearnerActivity> learnerActivity() async => LearnerActivity.fromJson(
    await _send('GET', '/admin/security/learner-activity')
        as Map<String, dynamic>,
  );

  Future<LearnerDetail> learner(String uid) async => LearnerDetail.fromJson(
    await _send('GET', '/admin/learners/${Uri.encodeComponent(uid)}')
        as Map<String, dynamic>,
  );

  Future<ClassReport> classReport() async => ClassReport.fromJson(
    await _send('GET', '/admin/reports/class') as Map<String, dynamic>,
  );

  // ---- Resources (lesson and dictionary media) ----

  /// Uploads a file. Link it to a lesson or entry by saving its
  /// [AdminResource.url] as `audio_url` / `image_url`.
  Future<AdminResource> uploadResource({
    required String filename,
    required List<int> bytes,
    int? moduleId,
    int? lessonIndex,
    int? vocabularyId,
  }) async {
    final uri = Uri.parse('$baseUrl/admin/resources').replace(
      queryParameters: {
        if (moduleId != null) 'module_id': '$moduleId',
        if (lessonIndex != null) 'lesson_index': '$lessonIndex',
        if (vocabularyId != null) 'vocabulary_id': '$vocabularyId',
      },
    );
    final request = http.MultipartRequest('POST', uri)
      ..headers['Accept'] = 'application/json'
      ..headers['Authorization'] = 'Bearer ${await tokenProvider()}'
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
    final secret = sessionProvider?.call();
    if (secret != null && secret.isNotEmpty) {
      request.headers[sessionHeader] = secret;
    }
    final res = await _exchange(
      request,
      '/admin/resources',
      timeout: const Duration(minutes: 2),
    );
    return AdminResource.fromJson(
      _decode(res, '/admin/resources') as Map<String, dynamic>,
    );
  }

  /// The bytes of an uploaded file (`/resources/{id}`), for previews.
  Future<List<int>> resourceBytes(String url) async {
    final request = http.Request('GET', Uri.parse('$baseUrl$url'))
      ..headers['Authorization'] = 'Bearer ${await tokenProvider()}';
    final res = await _exchange(request, url);
    _decode(res, url); // throws for an error status
    return res.bodyBytes;
  }

  // ---- Transport ----

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool auth = true,
    bool session = true,
  }) async {
    final base = Uri.parse('$baseUrl$path');
    final uri = query == null ? base : base.replace(queryParameters: query);
    final request = http.Request(method, uri)
      ..headers['Accept'] = 'application/json';
    if (auth) {
      request.headers['Authorization'] = 'Bearer ${await tokenProvider()}';
      final secret = session ? sessionProvider?.call() : null;
      if (secret != null && secret.isNotEmpty) {
        request.headers[sessionHeader] = secret;
      }
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    return _decode(await _exchange(request, path), path);
  }

  Future<http.Response> _exchange(
    http.BaseRequest request,
    String path, {
    Duration timeout = _timeout,
  }) async {
    try {
      return await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      );
    } on TimeoutException {
      throw ApiException(
        'The LearnLite server at $baseUrl did not answer in time.',
      );
    } on Exception {
      throw ApiException(
        'Cannot reach the LearnLite server at $baseUrl. Make sure the backend is running.',
      );
    }
  }

  /// JSON body of [res], or an [ApiException] for an error status.
  Object? _decode(http.Response res, String path) {
    Object? decoded;
    final type = res.headers['content-type'] ?? '';
    final binary =
        type.startsWith('image/') ||
        type.startsWith('audio/') ||
        type.contains('pdf') ||
        type.contains('octet-stream');
    if (res.bodyBytes.isNotEmpty && (!binary || res.statusCode >= 400)) {
      try {
        decoded = jsonDecode(utf8.decode(res.bodyBytes));
      } on FormatException {
        decoded = null;
      }
    }
    if (res.statusCode >= 400) {
      final code = res.headers['x-learnlite-error'];
      throw ApiException(
        _errorMessage(res.statusCode, decoded, path),
        statusCode: res.statusCode,
        code: code == null || code.isEmpty ? null : code,
      );
    }
    return decoded;
  }

  static String _errorMessage(int status, Object? decoded, String path) {
    final detail = decoded is Map ? decoded['detail'] : null;
    // FastAPI answers "Not Found" when the route itself is missing: the
    // backend runs in bridge-only mode with the admin routes switched off.
    if (status == 404 &&
        (detail == null || detail == 'Not Found') &&
        path.startsWith('/admin')) {
      return 'Admin routes are off on the LearnLite server. Start it with backend\\start_admin_server.ps1 (LEARNLITE_ADMIN_ROUTES=true).';
    }
    if (status == 403 && detail == 'Administrator access is required.') {
      return 'This account is not a LearnLite administrator. Add its UID to FIREBASE_ADMIN_UIDS on the server.';
    }
    if (status == 403 && detail == 'This administrator account is suspended.') {
      return 'This administrator account is suspended. Ask a Super Admin to restore it.';
    }
    if (detail is String && detail.isNotEmpty) return detail;
    return switch (status) {
      401 => 'Your session is not valid. Sign in again.',
      403 => 'Access denied.',
      404 => 'Not found.',
      422 => 'Some fields are invalid.',
      503 => 'The LearnLite server is not fully configured.',
      _ => 'The LearnLite server returned an error ($status).',
    };
  }
}
