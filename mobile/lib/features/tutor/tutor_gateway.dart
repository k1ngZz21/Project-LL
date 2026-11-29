import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode, visibleForTesting;
import 'package:http/http.dart' as http;

import '../../admin/learnlite/config.dart';
import '../../core/app_log.dart';

abstract interface class TutorTokenProvider {
  Future<String?> tutorIdToken();
}

enum TutorMessageRole { user, assistant }

class TutorMessage {
  const TutorMessage({required this.role, required this.content});

  final TutorMessageRole role;
  final String content;

  Map<String, String> toJson() => {'role': role.name, 'content': content};
}

class TutorReply {
  const TutorReply({required this.content, this.model, this.language});

  final String content;
  final String? model;

  /// The language the Tutor replied in (English, Cebuano or Filipino).
  final String? language;
}

/// Reply languages the Tutor bridge accepts.
const tutorLanguages = ['English', 'Cebuano', 'Filipino'];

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
}

class TutorFailure implements Exception {
  const TutorFailure(this.message, {this.kind = TutorFailureKind.other});

  final String message;
  final TutorFailureKind kind;

  @override
  String toString() => message;
}

class OllamaTutorGateway {
  OllamaTutorGateway({
    required this.idTokenProvider,
    String? apiBaseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 100),
    bool? releaseMode,
    bool? allowLanHttp,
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

  final Future<String?> Function() idTokenProvider;
  final String _apiBaseUrl;
  final bool _releaseMode;

  /// Release builds require HTTPS. When the build sets
  /// `--dart-define=LEARNLITE_ALLOW_LAN_HTTP=true`, plain HTTP is also allowed,
  /// but only to a private-network IPv4 address (the classroom computer, D6).
  final bool _allowLanHttp;
  final http.Client _client;
  final Duration timeout;

  /// True for 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16 IPv4 literals.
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
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 192 && octets[1] == 168);
  }

  String? get configurationMessage {
    if (_apiBaseUrl.isEmpty) {
      return 'The AI Tutor is not configured on this device yet. It needs '
          'the LearnLite classroom computer. Your lessons, vocabulary and '
          'quizzes still work offline.';
    }
    final uri = Uri.tryParse(_apiBaseUrl);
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
  /// [classroomTopic] switches the Tutor to Classroom mode, where it teaches
  /// that workbook topic. [language] fixes the reply language; otherwise the
  /// Tutor follows the language of the learner's message.
  Future<TutorReply> sendMessages(
    List<TutorMessage> messages, {
    List<Map<String, String>> context = const [],
    String? classroomTopic,
    String? language,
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
    final topic = classroomTopic?.replaceAll('"', '').trim();
    if (classroomTopic != null &&
        (topic == null || topic.isEmpty || topic.length > 80)) {
      throw const TutorFailure('Choose a lesson topic for the Classroom.');
    }
    if (language != null && !tutorLanguages.contains(language)) {
      throw const TutorFailure('Choose English, Cebuano or Filipino.');
    }

    final token = await idTokenProvider();
    if (token == null || token.trim().isEmpty) {
      throw const TutorFailure(
        'Sign in with a verified LearnLite account to use the AI Tutor.',
      );
    }

    final baseUri = Uri.parse(_apiBaseUrl);
    final path = baseUri.path.endsWith('/')
        ? '${baseUri.path}ai/chat'
        : '${baseUri.path}/ai/chat';
    final endpoint = baseUri.replace(path: path);
    late final http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'messages': messages.map((message) => message.toJson()).toList(),
              if (context.isNotEmpty) 'context': context.take(12).toList(),
              if (topic != null) ...{'mode': 'classroom', 'topic': topic},
              'language': ?language,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      appLog('LearnLite: Tutor request timed out after ${timeout.inSeconds}s');
      throw const TutorFailure(
        'The Tutor service timed out. Check that the local Ollama model is running and try again.',
        kind: TutorFailureKind.responseTimeout,
      );
    } on Exception catch (error) {
      // Logged by type only: the text can include the address and request.
      appLog('LearnLite: Tutor request failed (${error.runtimeType})');
      throw networkFailure(error);
    }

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
    final model = body['model'];
    final replyLanguage = body['language'];
    return TutorReply(
      content: content.trim(),
      model: model is String && model.trim().isNotEmpty ? model.trim() : null,
      language:
          replyLanguage is String && tutorLanguages.contains(replyLanguage)
          ? replyLanguage
          : null,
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
      429 =>
        'You are asking questions very quickly. Wait a minute and try again.',
      >= 500 && < 600 =>
        'The Tutor service had a problem (HTTP $statusCode). Try again shortly.',
      _ => 'The Tutor request failed (HTTP $statusCode).',
    };
    return TutorFailure(message, kind: TutorFailureKind.httpError);
  }
}
