import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode;
import 'package:http/http.dart' as http;

import '../admin/learnlite/config.dart';
import '../features/tutor/tutor_gateway.dart';
import 'app_log.dart';
import 'learning_database.dart';

/// Why a content sync did not run or failed. [message] is learner-friendly
/// and never contains exception text, addresses with credentials, or tokens.
class ContentSyncFailure implements Exception {
  const ContentSyncFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Result of a successful sync.
class ContentSyncResult {
  const ContentSyncResult({
    required this.counts,
    required this.syncedAt,
    this.progressReported = false,
  });
  final ServerSyncCounts counts;
  final DateTime syncedAt;

  /// Whether the learner's progress summary reached the classroom server.
  final bool progressReported;

  String get summary {
    final parts = [
      '${counts.modules} module${counts.modules == 1 ? '' : 's'}',
      '${counts.entries} dictionary entr${counts.entries == 1 ? 'y' : 'ies'}',
      if (counts.mediaDownloaded > 0)
        '${counts.mediaDownloaded} audio or picture file${counts.mediaDownloaded == 1 ? '' : 's'}',
    ];
    if (parts.length == 3) {
      return 'Updated ${parts[0]}, ${parts[1]} and ${parts[2]} from the '
          'classroom server.';
    }
    return 'Updated ${parts.join(' and ')} from the classroom server.';
  }

  /// [summary] in the learner's interface language. [t] translates English
  /// text with `{placeholders}` (see `core/localization`).
  String localizedSummary(
    String Function(String english, Map<String, Object?> args) t,
  ) {
    final parts = [
      t(counts.modules == 1 ? '{count} module' : '{count} modules', {
        'count': counts.modules,
      }),
      t(
        counts.entries == 1
            ? '{count} dictionary entry'
            : '{count} dictionary entries',
        {'count': counts.entries},
      ),
      if (counts.mediaDownloaded > 0)
        t(
          counts.mediaDownloaded == 1
              ? '{count} audio or picture file'
              : '{count} audio or picture files',
          {'count': counts.mediaDownloaded},
        ),
    ];
    if (parts.length == 3) {
      return t('Updated {a}, {b} and {c} from the classroom server.', {
        'a': parts[0],
        'b': parts[1],
        'c': parts[2],
      });
    }
    return t('Updated {a} and {b} from the classroom server.', {
      'a': parts[0],
      'b': parts[1],
    });
  }
}

/// Downloads published modules and dictionary entries from the LearnLite
/// server (`GET /content/sync`) and stores them in the device database, so
/// they keep working offline.
///
/// It uses the same server and rules as the AI Tutor:
/// `LEARNLITE_API_BASE_URL`, HTTPS in release builds unless
/// `LEARNLITE_ALLOW_LAN_HTTP=true` and the address is on a private network,
/// and a verified Firebase sign-in.
class ServerContentSync {
  ServerContentSync({
    required this.database,
    required this.idTokenProvider,
    String? apiBaseUrl,
    http.Client? client,
    bool? releaseMode,
    bool? allowLanHttp,
    this.timeout = const Duration(seconds: 30),
    this.progressReport,
  }) : _apiBaseUrl =
           (apiBaseUrl ??
                   LearnLiteConfig.resolveApiBaseUrl(
                     const String.fromEnvironment('LEARNLITE_API_BASE_URL'),
                     isWeb: kIsWeb,
                     pageUri: Uri.base,
                     webDefault: '',
                   ))
               .trim(),
       _releaseMode = releaseMode ?? kReleaseMode,
       _allowLanHttp =
           allowLanHttp ??
           const bool.fromEnvironment('LEARNLITE_ALLOW_LAN_HTTP'),
       _client = client ?? http.Client();

  final LearningDatabase database;
  final Future<String?> Function() idTokenProvider;
  final Duration timeout;

  /// The signed-in learner's progress summary (decision D8), sent to the
  /// classroom server after each successful sync. Null: nothing is sent.
  final Future<Map<String, Object?>?> Function()? progressReport;
  final String _apiBaseUrl;
  final bool _releaseMode;
  final bool _allowLanHttp;
  final http.Client _client;

  /// Whether this build sends learner progress summaries (D8) at all.
  /// Off unless built with `--dart-define=LEARNLITE_PROGRESS_REPORTS=true`:
  /// learners may be children, and this release has no privacy notice,
  /// guardian consent or learner-side deletion, so progress stays on the
  /// phone. The server refuses reports unless it opts in too.
  static const progressReportsEnabled = bool.fromEnvironment(
    'LEARNLITE_PROGRESS_REPORTS',
  );

  /// How long an automatic sync waits after the last successful one.
  static const autoSyncInterval = Duration(minutes: 30);

  /// Why syncing is impossible on this build, or null when it can run.
  String? get configurationMessage {
    if (_apiBaseUrl.isEmpty) {
      return 'This device is not connected to a LearnLite classroom server. '
          'Lessons and the dictionary still work offline.';
    }
    final uri = Uri.tryParse(_apiBaseUrl);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return 'The classroom server address is invalid. Check '
          'LEARNLITE_API_BASE_URL.';
    }
    if (_releaseMode &&
        uri.scheme != 'https' &&
        !(_allowLanHttp &&
            OllamaTutorGateway.isPrivateNetworkAddress(uri.host))) {
      return 'The classroom server must use HTTPS in release builds.';
    }
    return null;
  }

  bool get isConfigured => configurationMessage == null;

  /// [path] on the classroom server, or null when this build has no usable
  /// server address (same HTTPS rules as the sync itself).
  Uri? endpoint(String path) {
    if (!isConfigured) return null;
    final base = Uri.parse(_apiBaseUrl);
    return base.replace(
      path: base.path.endsWith('/') ? '${base.path}$path' : '${base.path}/$path',
    );
  }

  Future<DateTime?> lastSync() => database.lastServerSync();

  /// Syncs only when configured, signed in, and the last sync is older than
  /// [autoSyncInterval]. Never throws; returns null when nothing ran.
  Future<ContentSyncResult?> syncIfDue() async {
    if (!isConfigured) return null;
    try {
      final last = await database.lastServerSync();
      if (last != null && DateTime.now().difference(last) < autoSyncInterval) {
        return null;
      }
      return await sync();
    } on Object catch (error) {
      appLog(
        'LearnLite: automatic content sync skipped (${error.runtimeType})',
      );
      return null;
    }
  }

  /// Sends the progress summary. Best effort: a failure never fails the
  /// sync, and nothing is retried until the next sync.
  Future<bool> _reportProgress(Uri base, String token) async {
    final build = progressReport;
    if (build == null) return false;
    try {
      final report = await build();
      if (report == null) return false;
      final endpoint = base.replace(
        path: base.path.endsWith('/')
            ? '${base.path}content/progress'
            : '${base.path}/content/progress',
      );
      final response = await _client
          .post(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(report),
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        appLog(
          'LearnLite: progress report refused (HTTP ${response.statusCode})',
        );
        return false;
      }
      return true;
    } on Object catch (error) {
      appLog('LearnLite: progress report not sent (${error.runtimeType})');
      return false;
    }
  }

  /// Downloads the latest content. [onProgress] reports each stage; while
  /// lesson files download it carries the measured count of files done out
  /// of the files that actually need downloading.
  Future<ContentSyncResult> sync({
    void Function(ContentSyncProgress progress)? onProgress,
  }) async {
    final problem = configurationMessage;
    if (problem != null) throw ContentSyncFailure(problem);

    String? token;
    try {
      token = await idTokenProvider();
    } on Object {
      token = null;
    }
    if (token == null || token.trim().isEmpty) {
      throw const ContentSyncFailure(
        'Sign in with a verified LearnLite account to get new lessons from '
        'the classroom server.',
      );
    }

    final base = Uri.parse(_apiBaseUrl);
    final endpoint = base.replace(
      path: base.path.endsWith('/')
          ? '${base.path}content/sync'
          : '${base.path}/content/sync',
    );
    onProgress?.call(const ContentSyncProgress(ContentSyncStage.checking));
    final http.Response response;
    try {
      response = await _client
          .get(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const ContentSyncFailure(
        'The classroom server took too long to answer. Try again on the '
        'classroom Wi-Fi.',
      );
    } on Exception catch (error) {
      appLog('LearnLite: content sync request failed (${error.runtimeType})');
      throw const ContentSyncFailure(
        'The classroom server could not be reached. Connect to the classroom '
        'Wi-Fi and try again.',
      );
    }

    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      decoded = null;
    }
    if (response.statusCode != 200) {
      final detail = decoded is Map ? decoded['detail'] : null;
      throw ContentSyncFailure(switch (response.statusCode) {
        401 => 'Your sign-in has expired. Sign out and sign in again.',
        403 => 'Verify your email before getting new lessons.',
        404 =>
          'This classroom server does not offer content sync yet. Ask '
              'your teacher to update the LearnLite server.',
        429 => 'Too many requests. Wait a minute and try again.',
        _ when detail is String && detail.trim().isNotEmpty => detail,
        _ =>
          'The classroom server had a problem (HTTP ${response.statusCode}).',
      });
    }
    if (decoded is! Map ||
        decoded['modules'] is! List ||
        decoded['dictionary'] is! List) {
      throw const ContentSyncFailure(
        'The classroom server sent content this app cannot read.',
      );
    }

    List<Map<String, dynamic>> maps(Object? list) => [
      for (final item in list! as List)
        if (item is Map) Map<String, dynamic>.from(item),
    ];

    final media = await _downloadMedia(
      base,
      token,
      decoded['resources'] is List ? maps(decoded['resources']) : const [],
      onProgress,
    );

    onProgress?.call(const ContentSyncProgress(ContentSyncStage.saving));
    final syncedAt = DateTime.now();
    try {
      final counts = await database.applyServerContent(
        modules: maps(decoded['modules']),
        dictionary: maps(decoded['dictionary']),
        media: media,
        syncedAt: syncedAt,
      );
      return ContentSyncResult(
        counts: counts,
        syncedAt: syncedAt,
        progressReported: await _reportProgress(base, token),
      );
    } on FormatException catch (error) {
      appLog('LearnLite: server content rejected: ${error.message}');
      throw const ContentSyncFailure(
        'Some content on the classroom server is incomplete, so nothing was '
        'changed. Ask your teacher to check the latest edits.',
      );
    }
  }

  /// Server resource IDs are UUIDs; anything else is refused before it is
  /// used in a URL or a database key.
  static final _resourceId = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  /// Downloads the lesson and dictionary media the server lists. Files
  /// already on the device with the same size are not downloaded again. Any
  /// failure stops the sync, so a lesson never points at a missing file.
  Future<Map<String, ServerMedia>> _downloadMedia(
    Uri base,
    String token,
    List<Map<String, dynamic>> listed,
    void Function(ContentSyncProgress progress)? onProgress,
  ) async {
    final stored = await database.serverMediaSizes();
    final media = <String, ServerMedia>{};
    final total = listed.where((item) {
      final size = item['size_bytes'];
      return !(size is int && stored[item['id']] == size);
    }).length;
    var done = 0;
    if (total > 0) {
      onProgress?.call(
        ContentSyncProgress(ContentSyncStage.downloading, total: total),
      );
    }
    for (final item in listed) {
      final id = item['id'];
      final mediaType = item['media_type'];
      final size = item['size_bytes'];
      if (id is! String || !_resourceId.hasMatch(id) || mediaType is! String) {
        throw const ContentSyncFailure(
          'The classroom server sent content this app cannot read.',
        );
      }
      if (size is int && stored[id] == size) {
        media[id] = ServerMedia(mediaType: mediaType);
        continue;
      }
      final endpoint = base.replace(
        path: base.path.endsWith('/')
            ? '${base.path}content/resources/$id'
            : '${base.path}/content/resources/$id',
      );
      final http.Response response;
      try {
        response = await _client
            .get(endpoint, headers: {'Authorization': 'Bearer $token'})
            .timeout(timeout);
      } on Exception catch (error) {
        appLog('LearnLite: media download failed (${error.runtimeType})');
        throw const ContentSyncFailure(
          'Lesson audio or pictures could not be downloaded, so nothing was '
          'changed. Stay on the classroom Wi-Fi and try again.',
        );
      }
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        throw ContentSyncFailure(
          response.statusCode == 429
              ? 'Too many downloads. Wait a minute and try again.'
              : 'A lesson file is missing on the classroom server (HTTP '
                    '${response.statusCode}), so nothing was changed. Ask '
                    'your teacher to check the lesson media.',
        );
      }
      media[id] = ServerMedia(mediaType: mediaType, bytes: response.bodyBytes);
      done++;
      onProgress?.call(
        ContentSyncProgress(
          ContentSyncStage.downloading,
          done: done,
          total: total,
        ),
      );
    }
    return media;
  }

  void close() => _client.close();
}

enum ContentSyncStage { checking, downloading, saving }

/// Where a content sync is. Only the download stage has a measurable
/// amount of work ([done] of [total] files); the others are indeterminate.
class ContentSyncProgress {
  const ContentSyncProgress(this.stage, {this.done = 0, this.total = 0});

  final ContentSyncStage stage;
  final int done;
  final int total;

  /// Fraction of files downloaded, or null when it cannot be measured.
  double? get fraction =>
      stage == ContentSyncStage.downloading && total > 0 ? done / total : null;

  String get label => switch (stage) {
    ContentSyncStage.checking => 'Checking the classroom server',
    ContentSyncStage.downloading => 'Downloading lesson files',
    ContentSyncStage.saving => 'Saving lessons on this device',
  };

  String? get detail => stage == ContentSyncStage.downloading && total > 0
      ? '$done of $total ${total == 1 ? 'file' : 'files'}'
      : null;
}

/// Implemented by gateways that can download content from the server.
abstract interface class ContentSyncProvider {
  ServerContentSync get contentSync;
}
