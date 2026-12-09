import 'dart:async';
import 'dart:math' show min;

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../widgets/async_states.dart';
import '../../widgets/learnlite_card.dart';
import 'tutor_gateway.dart';
import '../../core/localization/app_language.dart';

/// Waits between progress checks while the classroom computer starts Ollama
/// or loads the Tutor model.
const tutorPreparePollDelays = [
  Duration(seconds: 2),
  Duration(seconds: 3),
  Duration(seconds: 5),
];

/// Longest time the app waits for the AI Tutor to become ready before it
/// says so and offers Retry.
const tutorPrepareGiveUpAfter = Duration(seconds: 150);

/// Waits before asking again after the classroom computer could not be
/// reached. After the last one the app stops and offers Retry.
const tutorReconnectDelays = [
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
  Duration(seconds: 16),
];

/// How long a "ready" answer is trusted before the next Tutor screen checks
/// again.
const tutorReadyFreshFor = Duration(minutes: 2);

/// Whether the AI Tutor can answer, shared by every Tutor screen that uses
/// the same gateway.
///
/// It asks the classroom computer only while a Tutor screen is open
/// ([attach]/[detach]), never at app start and never in the background.
/// Checks are bounded: progress polls stop after [tutorPrepareGiveUpAfter],
/// reconnects after [tutorReconnectDelays], and one check runs at a time.
class TutorAvailabilityController extends ChangeNotifier {
  TutorAvailabilityController(this.gateway, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static final _byGateway = Expando<TutorAvailabilityController>();

  /// The controller of [gateway], made on first use.
  static TutorAvailabilityController of(OllamaTutorGateway gateway) =>
      _byGateway[gateway] ??= TutorAvailabilityController(gateway);

  final OllamaTutorGateway gateway;
  final DateTime Function() _now;

  TutorAvailability _availability = const TutorAvailability(
    TutorServiceState.checking,
  );
  DateTime? _readyAt;
  Timer? _timer;
  bool _inFlight = false;
  int _screens = 0;
  int _polls = 0;
  int _reconnects = 0;
  Duration _waited = Duration.zero;
  AppLifecycleListener? _lifecycle;

  TutorAvailability get availability => _availability;

  /// A failed check will be repeated shortly by itself.
  bool get isWaitingToRetry =>
      _timer != null && _availability.state == TutorServiceState.unavailable;

  bool get _readyIsFresh =>
      _availability.state == TutorServiceState.ready &&
      _readyAt != null &&
      _now().difference(_readyAt!) < tutorReadyFreshFor;

  /// A Tutor screen opened: checks unless a recent "ready" is trusted.
  void attach() {
    _screens++;
    if (_screens == 1) {
      // Reconnects when the learner comes back to the app.
      _lifecycle = AppLifecycleListener(onResume: ensureChecked);
    }
    ensureChecked();
  }

  /// A Tutor screen closed. With none left, pending checks stop.
  void detach() {
    if (_screens == 0) return;
    _screens--;
    if (_screens == 0) {
      _timer?.cancel();
      _timer = null;
      _lifecycle?.dispose();
      _lifecycle = null;
    }
  }

  /// Starts a check unless one is running or waiting, or the Tutor was
  /// ready a moment ago.
  void ensureChecked() {
    if (_inFlight || _timer != null || _readyIsFresh) return;
    _beginRound();
  }

  /// A Tutor reply arrived, so the service is ready whatever was shown.
  void noteAnswered() {
    _timer?.cancel();
    _timer = null;
    _readyAt = _now();
    if (_availability.state != TutorServiceState.ready) {
      _set(const TutorAvailability(TutorServiceState.ready));
    }
  }

  /// The learner tapped Retry.
  void retry() {
    if (_inFlight) return;
    // Check the Internet and classroom Wi-Fi addresses again.
    gateway.resetEndpoints();
    _timer?.cancel();
    _timer = null;
    _beginRound();
  }

  void _beginRound() {
    _polls = 0;
    _reconnects = 0;
    _waited = Duration.zero;
    _set(const TutorAvailability(TutorServiceState.checking));
    unawaited(_check());
  }

  Future<void> _check() async {
    if (_inFlight) return;
    _inFlight = true;
    TutorAvailability result;
    try {
      result = await gateway.prepare();
    } finally {
      _inFlight = false;
    }
    _readyAt = result.state == TutorServiceState.ready ? _now() : null;
    if (!result.isFinal) {
      if (_waited >= tutorPrepareGiveUpAfter) {
        result = const TutorAvailability(
          TutorServiceState.unavailable,
          message:
              'The AI Tutor is taking too long to get ready. Try again in a '
              'minute.',
        );
      } else {
        _schedule(
          tutorPreparePollDelays[min(
            _polls++,
            tutorPreparePollDelays.length - 1,
          )],
        );
      }
    } else if (result.state == TutorServiceState.unavailable &&
        result.retryable &&
        _reconnects < tutorReconnectDelays.length) {
      _schedule(tutorReconnectDelays[_reconnects++]);
    }
    _set(result);
  }

  void _schedule(Duration delay) {
    if (_screens == 0) return;
    _waited += delay;
    _timer = Timer(delay, () {
      _timer = null;
      unawaited(_check());
    });
  }

  void _set(TutorAvailability value) {
    _availability = value;
    notifyListeners();
  }
}

/// The AI Tutor's connection state, with a spinner while it gets ready and
/// Retry when it cannot be used. Says plainly that the Tutor runs on the
/// classroom computer, not on the phone, and that lessons stay offline.
class TutorAvailabilityBanner extends StatelessWidget {
  const TutorAvailabilityBanner({required this.controller, super.key});

  final TutorAvailabilityController controller;

  static String titleFor(TutorServiceState state) => switch (state) {
    TutorServiceState.checking => 'Checking AI availability...',
    TutorServiceState.starting => 'Starting local AI service...',
    TutorServiceState.loadingModel => 'Loading Qwen model...',
    TutorServiceState.ready => 'AI Tutor ready.',
    TutorServiceState.modelMissing ||
    TutorServiceState.unavailable => 'AI service unavailable.',
    TutorServiceState.unknown => '',
  };

  /// Whether [state] means the AI cannot be used until it is fixed or retried.
  static bool isFailure(TutorServiceState state) =>
      state == TutorServiceState.unavailable ||
      state == TutorServiceState.modelMissing;

  /// The explanation under the title: how long a start takes, or why the AI
  /// cannot be used and what still works offline.
  static String detailFor(TutorAvailabilityController controller) {
    final availability = controller.availability;
    return switch (availability.state) {
      TutorServiceState.checking ||
      TutorServiceState.starting ||
      TutorServiceState.loadingModel =>
        'The first start can take up to a minute.',
      TutorServiceState.ready =>
        'It runs on your classroom computer over Wi-Fi; no internet needed.',
      _ =>
        '${availability.message ?? 'The classroom computer cannot be reached.'}'
            '${controller.isWaitingToRetry ? ' Trying again shortly.' : ''}'
            ' Lessons, quizzes and the dictionary still work offline.',
    };
  }

  /// [detailFor] in the learner's interface language, sentence by sentence
  /// so each part comes from the shared translation tables.
  static String localizedDetailFor(
    BuildContext context,
    TutorAvailabilityController controller,
  ) {
    final availability = controller.availability;
    return switch (availability.state) {
      TutorServiceState.checking ||
      TutorServiceState.starting ||
      TutorServiceState.loadingModel => context.tr(
        'The first start can take up to a minute.',
      ),
      TutorServiceState.ready => context.tr(
        'It runs on your classroom computer over Wi-Fi; no internet needed.',
      ),
      _ => [
        context.tr(
          availability.message ?? 'The classroom computer cannot be reached.',
        ),
        if (controller.isWaitingToRetry) context.tr('Trying again shortly.'),
        context.tr('Lessons, quizzes and the dictionary still work offline.'),
      ].join(' '),
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final availability = controller.availability;
      final state = availability.state;
      if (state == TutorServiceState.unknown) return const SizedBox.shrink();
      final failed = isFailure(state);
      final detail = localizedDetailFor(context, controller);
      final theme = Theme.of(context);
      return Semantics(
        liveRegion: true,
        child: LearnLiteCard(
          key: const ValueKey('tutor-service-status'),
          backgroundColor: failed
              ? AppColors.lightPink
              : state == TutorServiceState.ready
              ? AppColors.successSoft
              : AppColors.cream,
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: switch (state) {
                  TutorServiceState.ready => const Icon(
                    Icons.check_circle_outline,
                    color: AppColors.primary,
                  ),
                  _ when failed => const Icon(
                    Icons.cloud_off_outlined,
                    color: AppColors.primary,
                  ),
                  _ => const InlineSpinner(label: 'Getting the AI Tutor ready'),
                },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(titleFor(state)),
                      key: const ValueKey('tutor-service-title'),
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(detail, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              if (failed)
                TextButton(
                  key: const ValueKey('tutor-service-retry'),
                  onPressed: controller.retry,
                  child: const TrText('Retry'),
                ),
            ],
          ),
        ),
      );
    },
  );
}
