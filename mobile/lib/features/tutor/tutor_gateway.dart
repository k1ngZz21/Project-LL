import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show kIsWeb, kReleaseMode, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../../admin/learnlite/config.dart';
import '../../core/app_log.dart';
import '../auth/auth_models.dart';
import 'tutor_endpoints.dart';

abstract interface class TutorTokenProvider {
  /// The signed-in learner's Firebase ID token. [forceRefresh] asks Firebase
  /// for a new one even if the cached token has not expired.
  Future<String?> tutorIdToken({bool forceRefresh = false});
}

/// The bridge refused the sign-in (HTTP 401) before doing anything with the
/// question; carries the response for the learner's message.
class _Unauthorized implements Exception {
  const _Unauthorized(this.response);

  final http.Response response;
}

enum TutorMessageRole { user, assistant }

class TutorMessage {
  const TutorMessage({required this.role, required this.content});

  final TutorMessageRole role;
  final String content;

  Map<String, String> toJson() => {'role': role.name, 'content': content};
}

class TutorReply {
  const TutorReply({
    required this.content,
    this.model,
    this.language,
    this.truncated = false,
  });

  final String content;
  final String? model;

  /// The language the Tutor replied in (English, Cebuano or Filipino).
  final String? language;

  /// The reply stopped at the Tutor's length limit; the learner can ask it
  /// to continue.
  final bool truncated;
}

/// Reply languages the Tutor bridge accepts.
const tutorLanguages = ['English', 'Cebuano', 'Filipino'];

/// Learner levels the Tutor bridge accepts (see `learning_engine.dart`).
const tutorLevels = ['beginner', 'intermediate', 'advanced'];

/// Learning Room steps the Tutor bridge accepts.
const tutorLessonSteps = [
  'introduction',
  'explanation',
  'examples',
  'guided',
  'summary',
  'question',
  'simpler',
  'example',
  'hint',
  'feedback',
];

/// The Learning Room lesson a Tutor request belongs to.
class TutorLesson {
  const TutorLesson({required this.title, this.step = 'question'});

  final String title;

  /// One of [tutorLessonSteps].
  final String step;

  Map<String, String> toJson() => {'title': title, 'step': step};
}

/// Lets the learner stop a Tutor reply that is still being written.
class TutorCancellation {
  final _completer = Completer<void>();

  bool get isCancelled => _completer.isCompleted;

  Future<void> get whenCancelled => _completer.future;

  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// Why a Tutor request failed, for the screen and for tests. The message is
/// always learner-friendly and never contains exception text or tokens.
enum TutorFailureKind {
  other,
  secureConnection,
  hostLookup,
  connectionRefused,
  networkUnreachable,
  connectionTimeout,
  responseTimeout,
  serviceUnavailable,
  httpError,
  invalidResponse,

  /// The learner stopped the reply.
  cancelled,
}

class TutorFailure implements Exception {
  const TutorFailure(this.message, {this.kind = TutorFailureKind.other});

  final String message;
  final TutorFailureKind kind;

  @override
  String toString() => message;
}

/// How ready the classroom computer's AI service is (`/ai/prepare`).
enum TutorServiceState {
  /// The app is asking the classroom computer.
  checking,

  /// The classroom computer is starting Ollama.
  starting,

  /// Ollama is loading the Tutor model into memory.
  loadingModel,
  ready,

  /// The Tutor model is not installed on the classroom computer.
  modelMissing,
  unavailable,

  /// An older classroom server without `/ai/prepare`: questions are sent as
  /// before and any problem is reported then.
  unknown,
}

class TutorAvailability {
  const TutorAvailability(
    this.state, {
    this.message,
    this.model,
    this.retryable = false,
  });

  final TutorServiceState state;

  /// The problem may clear by itself (Wi-Fi, a busy or starting computer),
  /// so the app may ask again after a short wait.
  final bool retryable;

  /// Learner-friendly text from the app or the classroom server.
  final String? message;
  final String? model;

  bool get isFinal =>
      state != TutorServiceState.checking &&
      state != TutorServiceState.starting &&
      state != TutorServiceState.loadingModel;
}

class OllamaTutorGateway {
  OllamaTutorGateway({
    required this.idTokenProvider,
    this.refreshIdTokenProvider,
    String? apiBaseUrl,
    String? lanApiBaseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 100),
    bool? releaseMode,
    bool? allowLanHttp,
    TutorEndpointSelector? endpoints,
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
       _lanApiBaseUrl =
           (lanApiBaseUrl ??
                   // Explicit test addresses never pick up the build's
                   // classroom Wi-Fi address.
                   (apiBaseUrl != null
                       ? ''
                       : const String.fromEnvironment(
                           'LEARNLITE_LAN_API_BASE_URL',
                         )))
               .trim(),
       _client = client ?? http.Client(),
       _injectedEndpoints = endpoints;

  final Future<String?> Function() idTokenProvider;

  /// A new ID token from Firebase (forced refresh). Used once when the
  /// bridge answers a question with 401, so a token that went stale is
  /// replaced without the learner signing in again. Null: no retry.
  final Future<String?> Function()? refreshIdTokenProvider;

  /// The classroom computer through the Internet (Cloudflare Tunnel), or the
  /// only address of a classroom-Wi-Fi build.
  final String _apiBaseUrl;

  /// The same computer on the classroom Wi-Fi, tried when [_apiBaseUrl]
  /// does not answer. Empty: no fallback.
  final String _lanApiBaseUrl;
  final TutorEndpointSelector? _injectedEndpoints;
  late final TutorEndpointSelector _endpoints =
      _injectedEndpoints ?? TutorEndpointSelector(_candidates, client: _client);

  List<String> get _candidates => [
    if (_apiBaseUrl.isNotEmpty) _apiBaseUrl,
    if (_lanApiBaseUrl.isNotEmpty) _lanApiBaseUrl,
  ];

  /// Shown when no LearnLite server answers.
  static const offlineMessage =
      'The AI Tutor needs the Internet or the classroom Wi-Fi, and neither '
      'can reach the Tutor computer right now. Your lessons, vocabulary and '
      'quizzes still work offline.';
  final bool _releaseMode;

  /// Release builds require HTTPS. When the build sets
  /// `--dart-define=LEARNLITE_ALLOW_LAN_HTTP=true`, plain HTTP is also allowed,
  /// but only to a private-network IPv4 address (the classroom computer, D6).
  final bool _allowLanHttp;
  final http.Client _client;
  final Duration timeout;

  /// True for 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16 IPv4 literals,
  /// and for 127.0.0.0/8: a phone on a USB cable reaches the classroom
  /// computer at 127.0.0.1 through `adb reverse tcp:8000 tcp:8000` (needed
  /// when the Wi-Fi router isolates devices from each other).
  static bool isPrivateNetworkAddress(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part);
      if (value == null || value < 0 || value > 255 || part != '$value') {
        return false;
      }
      octets.add(value);
    }
    return octets[0] == 10 ||
        octets[0] == 127 ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 192 && octets[1] == 168);
  }

  String? get configurationMessage {
    if (_candidates.isEmpty) {
      return 'The AI Tutor is not configured on this device yet. It needs '
          'the LearnLite classroom computer. Your lessons, vocabulary and '
          'quizzes still work offline.';
    }
    for (final base in _candidates) {
      final problem = _addressProblem(base);
      if (problem != null) return problem;
    }
    return null;
  }

  /// The configured classroom-computer addresses this build is allowed to
  /// use (Internet address first, classroom Wi-Fi second). The connection
  /// status checks these, so it never reports a server the Tutor would
  /// refuse to talk to.
  List<String> get usableServerAddresses => [
    for (final base in _candidates)
      if (_addressProblem(base) == null) base,
  ];

  String? _addressProblem(String base) {
    final uri = Uri.tryParse(base);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return 'The Tutor API address is invalid. Check '
          'LEARNLITE_API_BASE_URL and try again.';
    }
    if (_releaseMode && uri.scheme != 'https') {
      final lanHttpAllowed = _allowLanHttp && isPrivateNetworkAddress(uri.host);
      if (!lanHttpAllowed) {
        return _allowLanHttp
            ? 'The Tutor API must use HTTPS unless it is a classroom '
                  'computer on the local network (for example 192.168.1.10).'
            : 'The Tutor API must use HTTPS in release builds.';
      }
    }
    return null;
  }

  /// Sends the chat. [context] optionally carries workbook entries
  /// (`english`, `subanen`, `status`) related to the question; the backend
  /// passes them to the model labelled as pending review.
  ///
  /// [language] fixes the reply language; otherwise the Tutor follows the
  /// language the learner is writing in.
  ///
  /// With [onPartial], the reply is streamed from `/ai/chat/stream` and
  /// [onPartial] gets the text written so far after each piece. The returned
  /// reply is the final checked text, which may differ from the last partial
  /// text. A bridge without the stream endpoint is asked the normal way.
  ///
  /// [passages] are pieces of the learner's own lessons that match the
  /// question (at most three are sent); the Tutor answers from them first.
  ///
  /// [lesson] marks a Learning Room request (the Tutor teaches that lesson's
  /// step), and [level] tells the Tutor how much to explain. Bridges that do
  /// not know these optional fields ignore them.
  ///
  /// [cancellation] stops the request; the call then throws a
  /// [TutorFailure] of kind [TutorFailureKind.cancelled].
  Future<TutorReply> sendMessages(
    List<TutorMessage> messages, {
    List<Map<String, String>> context = const [],
    List<Map<String, String>> passages = const [],
    String? language,
    TutorLesson? lesson,
    String? level,
    TutorCancellation? cancellation,
    void Function(String textSoFar)? onPartial,
  }) async {
    final configurationError = configurationMessage;
    if (configurationError != null) {
      throw TutorFailure(configurationError);
    }
    if (messages.isEmpty || messages.length > 10) {
      throw const TutorFailure('A chat request must contain 1 to 10 messages.');
    }
    for (final message in messages) {
      final content = message.content.trim();
      if (content.isEmpty || content.length > 4000) {
        throw const TutorFailure(
          'Each message must contain 1 to 4,000 characters.',
        );
      }
    }
    if (messages.last.role != TutorMessageRole.user) {
      throw const TutorFailure('Send a learner message to continue.');
    }
    if (language != null && !tutorLanguages.contains(language)) {
      throw const TutorFailure('Choose English, Cebuano or Filipino.');
    }
    if (level != null && !tutorLevels.contains(level)) {
      throw const TutorFailure(
        'Choose a beginner, intermediate or advanced level.',
      );
    }
    if (lesson != null &&
        (lesson.title.trim().isEmpty ||
            lesson.title.length > 80 ||
            !tutorLessonSteps.contains(lesson.step))) {
      throw const TutorFailure('This lesson cannot be sent to the Tutor.');
    }

    final token = await idTokenProvider();
    if (cancellation?.isCancelled ?? false) throw cancelled;
    if (token == null || token.trim().isEmpty) {
      throw const TutorFailure(
        'Sign in with a verified LearnLite account to use the AI Tutor.',
      );
    }

    final base = await _endpoints.pick();
    if (cancellation?.isCancelled ?? false) throw cancelled;
    if (base == null) {
      throw const TutorFailure(
        offlineMessage,
        kind: TutorFailureKind.networkUnreachable,
      );
    }

    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      // One ID per question. The bridge answers an ID once, so a double tap
      // or a replayed request is never answered twice. The app never resends
      // a question by itself; Retry is the learner's choice and gets a new ID.
      requestIdHeader: const Uuid().v4(),
    };
    final requestBody = jsonEncode({
      'messages': messages.map((message) => message.toJson()).toList(),
      if (context.isNotEmpty) 'context': context.take(12).toList(),
      if (passages.isNotEmpty) 'passages': passages.take(3).toList(),
      'language': ?language,
      'level': ?level,
      if (lesson != null) 'lesson': lesson.toJson(),
    });

    try {
      return await _send(
        base,
        headers,
        requestBody,
        onPartial,
        cancellation,
        refuseUnauthorized: true,
      );
    } on _Unauthorized catch (refused) {
      // 401 comes from the sign-in check, before the question is recorded or
      // reaches Ollama, so asking once more with a fresh token cannot answer
      // it twice. Same X-Request-ID; at most once; never after a reply
      // started, and never for 403 or any other error.
      final refresh = refreshIdTokenProvider;
      final fresh = refresh == null ? null : await refresh();
      if (cancellation?.isCancelled ?? false) throw cancelled;
      if (fresh == null || fresh.trim().isEmpty) {
        return _parseReply(refused.response);
      }
      return _send(
        base,
        {...headers, 'Authorization': 'Bearer $fresh'},
        requestBody,
        onPartial,
        cancellation,
        refuseUnauthorized: false,
      );
    }
  }

  /// Sends one question (streamed when [onPartial] is given). With
  /// [refuseUnauthorized], a 401 answer throws [_Unauthorized] instead of a
  /// [TutorFailure], so the caller may refresh the token.
  Future<TutorReply> _send(
    String base,
    Map<String, String> headers,
    String requestBody,
    void Function(String textSoFar)? onPartial,
    TutorCancellation? cancellation, {
    required bool refuseUnauthorized,
  }) async {
    if (onPartial != null) {
      final streamed = await _sendStreaming(
        base,
        headers,
        requestBody,
        onPartial,
        cancellation,
        refuseUnauthorized: refuseUnauthorized,
      );
      if (streamed != null) return streamed;
      // null: this bridge has no stream endpoint yet; ask the normal way.
    }

    late final http.Response response;
    try {
      final request = _client
          .post(_endpoint(base, 'ai/chat'), headers: headers, body: requestBody)
          .timeout(timeout);
      response = cancellation == null
          ? await request
          : await Future.any([
              request,
              cancellation.whenCancelled.then<http.Response>(
                (_) => throw cancelled,
              ),
            ]);
    } on TutorFailure {
      rethrow;
    } on TimeoutException {
      throw _timedOut();
    } on Exception catch (error) {
      // Logged by type only: the text can include the address and request.
      appLog('LearnLite: Tutor request failed (${error.runtimeType})');
      _endpoints.markFailed(base);
      throw networkFailure(error);
    }
    if (refuseUnauthorized && response.statusCode == 401) {
      throw _Unauthorized(response);
    }
    return _parseReply(response);
  }

  /// Asks the classroom computer to get the AI Tutor ready: it starts Ollama
  /// and loads the model when needed, and answers at once with how far it
  /// got. Call again for progress. Never throws.
  Future<TutorAvailability> prepare({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (configurationMessage case final message?) {
      return TutorAvailability(TutorServiceState.unavailable, message: message);
    }
    String? token;
    try {
      token = await idTokenProvider();
    } on AuthFailure catch (error) {
      // Its own reason (offline, email not verified, session ended), not
      // "sign in"; only a connection problem may clear by itself.
      return TutorAvailability(
        TutorServiceState.unavailable,
        message: error.message,
        retryable: error.isOffline,
      );
    } on Object {
      token = null;
    }
    if (token == null || token.trim().isEmpty) {
      return const TutorAvailability(
        TutorServiceState.unavailable,
        message:
            'Sign in with a verified LearnLite account to use the AI Tutor.',
      );
    }
    final base = await _endpoints.pick();
    if (base == null) {
      return const TutorAvailability(
        TutorServiceState.unavailable,
        message: offlineMessage,
        retryable: true,
      );
    }
    late final http.Response response;
    try {
      response = await _client
          .post(
            _endpoint(base, 'ai/prepare'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(timeout);
    } on TimeoutException {
      _endpoints.markFailed(base);
      return const TutorAvailability(
        TutorServiceState.unavailable,
        message:
            'Connecting to the Tutor computer took too long. Check that you '
            'are on the same Wi-Fi network and try again.',
        retryable: true,
      );
    } on Exception catch (error) {
      appLog('LearnLite: Tutor status check failed (${error.runtimeType})');
      _endpoints.markFailed(base);
      return TutorAvailability(
        TutorServiceState.unavailable,
        message: networkFailure(error).message,
        retryable: true,
      );
    }
    final body = _jsonMap(response.body);
    if (response.statusCode == 404 || response.statusCode == 405) {
      final detail = body?['detail'];
      if (detail == null ||
          detail == 'Not Found' ||
          detail == 'Method Not Allowed') {
        return const TutorAvailability(TutorServiceState.unknown);
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = body?['detail'];
      return TutorAvailability(
        TutorServiceState.unavailable,
        message: detail is String && detail.trim().isNotEmpty
            ? detail
            : httpStatusFailure(response.statusCode).message,
        retryable: response.statusCode == 429 || response.statusCode >= 500,
      );
    }
    final state = switch (body?['state']) {
      'ready' => TutorServiceState.ready,
      'starting' => TutorServiceState.starting,
      'loading_model' => TutorServiceState.loadingModel,
      'model_missing' => TutorServiceState.modelMissing,
      'unavailable' => TutorServiceState.unavailable,
      _ => TutorServiceState.unknown,
    };
    return TutorAvailability(
      state,
      message: _text(body?['message']),
      model: _text(body?['model']),
      // The classroom computer could not start Ollama yet; it may on a
      // later try (it waits a minute between attempts).
      retryable: state == TutorServiceState.unavailable,
    );
  }

  /// Header carrying the question's ID (see the bridge's RequestDeduplicator).
  static const requestIdHeader = 'X-Request-ID';

  /// Forgets which address answered, so the next request checks both again
  /// (the learner pressed Retry).
  void resetEndpoints() => _endpoints.reset();

  Uri _endpoint(String base, String route) {
    final baseUri = Uri.parse(base);
    final path = baseUri.path.endsWith('/')
        ? '${baseUri.path}$route'
        : '${baseUri.path}/$route';
    return baseUri.replace(path: path);
  }

  TutorFailure _timedOut() {
    appLog('LearnLite: Tutor request timed out after ${timeout.inSeconds}s');
    return const TutorFailure(
      'The Tutor service timed out. Check that the local Ollama model is running and try again.',
      kind: TutorFailureKind.responseTimeout,
    );
  }

  /// Streams the reply from `/ai/chat/stream` (one JSON event per line).
  /// Returns null when the bridge has no such endpoint (HTTP 404 or 405).
  ///
  /// [timeout] applies to the wait for the response and to each gap between
  /// events, so a long reply that keeps arriving is never cut off.
  Future<TutorReply?> _sendStreaming(
    String base,
    Map<String, String> headers,
    String requestBody,
    void Function(String textSoFar) onPartial,
    TutorCancellation? cancellation, {
    required bool refuseUnauthorized,
  }) async {
    final request = http.Request('POST', _endpoint(base, 'ai/chat/stream'))
      ..headers.addAll(headers)
      ..body = requestBody;
    late final http.StreamedResponse response;
    try {
      final sent = _client.send(request).timeout(timeout);
      response = cancellation == null
          ? await sent
          : await Future.any([
              sent,
              cancellation.whenCancelled.then<http.StreamedResponse>(
                (_) => throw cancelled,
              ),
            ]);
    } on TutorFailure {
      rethrow;
    } on TimeoutException {
      throw _timedOut();
    } on Exception catch (error) {
      appLog('LearnLite: Tutor stream failed (${error.runtimeType})');
      _endpoints.markFailed(base);
      throw networkFailure(error);
    }

    if (refuseUnauthorized && response.statusCode == 401) {
      // Refused before any reply was written.
      throw _Unauthorized(await http.Response.fromStream(response));
    }
    if (response.statusCode == 404 || response.statusCode == 405) {
      final body = await http.Response.fromStream(response);
      // FastAPI's "Not Found" for a missing route, not a missing model (503).
      final detail = _jsonMap(body.body)?['detail'];
      if (detail == null ||
          detail == 'Not Found' ||
          detail == 'Method Not Allowed') {
        return null;
      }
      return _parseReply(body);
    }
    final contentType = response.headers['content-type'] ?? '';
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        !contentType.contains('ndjson')) {
      // An error, or a plain JSON reply (a proxy that buffered the stream):
      // read it like a normal /ai/chat answer.
      return _parseReply(await http.Response.fromStream(response));
    }

    final text = StringBuffer();
    final result = Completer<TutorReply>();
    String? model;
    String? language;
    late final StreamSubscription<String> subscription;

    // Settles the reply once and stops reading. The cancel is not awaited:
    // closing the connection must not hold up a reply that is already known.
    void finish({TutorReply? reply, Object? failure}) {
      if (result.isCompleted) return;
      if (reply != null) {
        result.complete(reply);
      } else {
        result.completeError(failure!);
      }
      unawaited(subscription.cancel());
    }

    subscription = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(timeout)
        .listen(
          (line) {
            final event = _jsonMap(line);
            if (event == null) return;
            switch (event['type']) {
              case 'start':
                model = _text(event['model']);
                language = _language(event['language']);
              case 'delta':
                final piece = event['text'];
                if (piece is String && piece.isNotEmpty) {
                  text.write(piece);
                  onPartial(text.toString());
                }
              case 'done':
                final content = event['response'];
                if (content is String && content.trim().isNotEmpty) {
                  finish(
                    reply: TutorReply(
                      content: content.trim(),
                      model: _text(event['model']) ?? model,
                      language: _language(event['language']) ?? language,
                      truncated: event['truncated'] == true,
                    ),
                  );
                }
              case 'error':
                final detail = event['detail'];
                finish(
                  failure: TutorFailure(
                    detail is String && detail.trim().isNotEmpty
                        ? detail
                        : 'The Tutor service had a problem. Try again shortly.',
                    kind: TutorFailureKind.httpError,
                  ),
                );
            }
          },
          onError: (Object error) {
            if (error is TimeoutException) {
              finish(failure: _timedOut());
            } else {
              appLog('LearnLite: Tutor stream broke (${error.runtimeType})');
              finish(failure: networkFailure(error));
            }
          },
          onDone: () => finish(
            failure: const TutorFailure(
              'The Tutor stopped before finishing its reply. Try again.',
              kind: TutorFailureKind.invalidResponse,
            ),
          ),
          cancelOnError: true,
        );
    // Stopping closes the connection, which also frees the bridge's slot.
    cancellation?.whenCancelled.then((_) => finish(failure: cancelled));
    return result.future;
  }

  /// Thrown when the learner stops a reply.
  static const cancelled = TutorFailure(
    'You stopped the Tutor.',
    kind: TutorFailureKind.cancelled,
  );

  static Map<String, dynamic>? _jsonMap(String source) {
    if (source.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(source);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  static String? _language(Object? value) =>
      value is String && tutorLanguages.contains(value) ? value : null;

  TutorReply _parseReply(http.Response response) {
    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map) body = Map<String, dynamic>.from(decoded);
    } on FormatException {
      body = null;
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = body?['detail'];
      if (detail is String && detail.trim().isNotEmpty) {
        throw TutorFailure(detail, kind: TutorFailureKind.httpError);
      }
      throw httpStatusFailure(response.statusCode);
    }
    if (body == null) {
      throw const TutorFailure(
        'The Tutor service returned an invalid response.',
        kind: TutorFailureKind.invalidResponse,
      );
    }

    final content = body['response'];
    if (content is! String || content.trim().isEmpty) {
      throw const TutorFailure(
        'The Tutor service returned an empty response. Try again.',
        kind: TutorFailureKind.invalidResponse,
      );
    }
    return TutorReply(
      content: content.trim(),
      model: _text(body['model']),
      language: _language(body['language']),
      truncated: body['truncated'] == true,
    );
  }

  void close() => _client.close();

  /// Turns a transport error into a learner-friendly [TutorFailure].
  ///
  /// `dart:io` types are not imported (the app also builds for the web), so
  /// the error is recognised by its type name and the operating system's
  /// wording, which `http` keeps in [http.ClientException.message].
  @visibleForTesting
  static TutorFailure networkFailure(Object error) {
    final text = error.toString().toLowerCase();
    bool has(List<String> parts) => parts.any(text.contains);
    if (has([
      'handshakeexception',
      'tlsexception',
      'certificate',
      'handshake',
    ])) {
      return const TutorFailure(
        'A secure connection to the Tutor computer could not be made. Ask '
        'your teacher to check the Tutor address and its certificate.',
        kind: TutorFailureKind.secureConnection,
      );
    }
    if (has([
      'failed host lookup',
      'no address associated',
      'name or service not known',
      'nodename nor servname',
    ])) {
      return const TutorFailure(
        'The Tutor computer could not be found. Check your Wi-Fi connection '
        'and the Tutor address.',
        kind: TutorFailureKind.hostLookup,
      );
    }
    if (has(['refused', 'errno = 111', 'errno = 1225', 'errno = 10061'])) {
      return const TutorFailure(
        'The Tutor computer refused the connection. Make sure the LearnLite '
        'Tutor bridge is running on it.',
        kind: TutorFailureKind.connectionRefused,
      );
    }
    if (has([
      'network is unreachable',
      'no route to host',
      'host is unreachable',
      'errno = 101',
      'errno = 113',
      'errno = 10051',
      'errno = 10065',
    ])) {
      return const TutorFailure(
        'The Tutor computer cannot be reached. Connect to the same Wi-Fi '
        'network as the classroom computer.',
        kind: TutorFailureKind.networkUnreachable,
      );
    }
    if (has(['timed out', 'errno = 110', 'errno = 10060'])) {
      return const TutorFailure(
        'Connecting to the Tutor computer took too long. Check that you are '
        'on the same Wi-Fi network and try again.',
        kind: TutorFailureKind.connectionTimeout,
      );
    }
    return const TutorFailure(
      'The Tutor service is unavailable. Check your connection and that the existing LearnLite API is running.',
      kind: TutorFailureKind.serviceUnavailable,
    );
  }

  /// A message for an error response that carries no `detail` text, such as
  /// an HTML error page from a proxy.
  @visibleForTesting
  static TutorFailure httpStatusFailure(int statusCode) {
    final message = switch (statusCode) {
      401 => 'Your sign-in has expired. Sign out and sign in again to use the AI Tutor.',
      403 => 'Verify your email before using the AI Tutor.',
      404 => 'The Tutor service was not found at this address. Check the Tutor address.',
      413 => 'Your message is too long to send. Shorten it and try again.',
      422 => 'The Tutor could not read this message. Try rephrasing it.',
      409 =>
        'This question was already sent. Wait for the answer, or ask it again.',
      429 =>
        'You are asking questions very quickly. Wait a minute and try again.',
      >= 500 && < 600 =>
        'The Tutor service had a problem (HTTP $statusCode). Try again shortly.',
      _ => 'The Tutor request failed (HTTP $statusCode).',
    };
    return TutorFailure(message, kind: TutorFailureKind.httpError);
  }
}
