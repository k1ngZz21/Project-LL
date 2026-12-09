import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../core/connectivity/connectivity_monitor.dart';
import '../../core/connectivity/feature_availability.dart';
import '../../core/localization/app_language.dart';

/// Gives every screen below it the app's one [ConnectivityMonitor].
/// Without a scope (tests, the admin app) the status widgets show nothing.
class ConnectivityScope extends InheritedNotifier<ConnectivityMonitor> {
  const ConnectivityScope({
    required ConnectivityMonitor monitor,
    required super.child,
    super.key,
  }) : super(notifier: monitor);

  /// The monitor, rebuilding [context] when it changes; null without one.
  static ConnectivityMonitor? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConnectivityScope>()?.notifier;
}

/// Wording and look of each [ConnectionMode].
extension ConnectionModeText on ConnectionMode {
  String get label => switch (this) {
    ConnectionMode.checking => 'Checking',
    ConnectionMode.online => 'Online',
    ConnectionMode.limited => 'Limited',
    ConnectionMode.offline => 'Offline',
  };

  IconData get icon => switch (this) {
    ConnectionMode.checking => Icons.sync,
    ConnectionMode.online => Icons.wifi,
    ConnectionMode.limited => Icons.cloud_off_outlined,
    ConnectionMode.offline => Icons.wifi_off,
  };

  String get summary => switch (this) {
    ConnectionMode.checking => 'Checking your connection...',
    ConnectionMode.online =>
      'Connected. Online services work when their own servers answer.',
    ConnectionMode.limited =>
      'The Internet works, but the classroom computer cannot be reached. '
          'Services that need it are unavailable.',
    ConnectionMode.offline =>
      'No Internet. Your downloaded lessons, quizzes, dictionary and saved '
          'progress still work.',
  };
}

/// Small, always-visible connection indicator for the app bar. Tapping it
/// opens [showConnectivityDetails].
class ConnectionStatusChip extends StatelessWidget {
  const ConnectionStatusChip({super.key});

  @override
  Widget build(BuildContext context) {
    final monitor = ConnectivityScope.maybeOf(context);
    if (monitor == null) return const SizedBox.shrink();
    final mode = monitor.mode;
    final muted =
        mode == ConnectionMode.offline || mode == ConnectionMode.limited;
    final color = muted ? AppColors.cream : AppColors.gold;
    return Semantics(
      button: true,
      label: context.tr('Connection: {mode}. Show what works.', {
        'mode': context.tr(mode.label),
      }),
      excludeSemantics: true,
      child: Tooltip(
        message: context.tr('Connection status'),
        child: InkWell(
          key: const ValueKey('connection-status-chip'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => showConnectivityDetails(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withValues(alpha: 0.6)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(mode.icon, size: 16, color: color),
                const SizedBox(width: 6),
                Text(
                  context.tr(mode.label),
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet with the current state, what works in it, and a manual
/// "Check again".
Future<void> showConnectivityDetails(BuildContext context) {
  final monitor = ConnectivityScope.maybeOf(context);
  if (monitor == null) return Future.value();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => ConnectivityDetails(monitor: monitor),
  );
}

class ConnectivityDetails extends StatelessWidget {
  const ConnectivityDetails({required this.monitor, super.key});

  final ConnectivityMonitor monitor;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: monitor,
    builder: (context, _) {
      final theme = Theme.of(context);
      final snapshot = monitor.snapshot;
      final features = FeatureAvailability.all(snapshot);
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(snapshot.mode.icon, color: AppColors.primary),
                  const SizedBox(width: 10),
                  TrText(
                    snapshot.mode.label,
                    style: theme.textTheme.titleLarge,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              TrText(snapshot.mode.summary, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
              for (final entry in features.entries)
                _FeatureRow(feature: entry.key, status: entry.value),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const ValueKey('connection-check-again'),
                  onPressed: monitor.isChecking ? null : monitor.recheck,
                  icon: const Icon(Icons.refresh),
                  label: TrText(
                    monitor.isChecking ? 'Checking...' : 'Check again',
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({required this.feature, required this.status});

  final LearnLiteFeature feature;
  final FeatureStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, color, word) = switch (status.state) {
      FeatureState.available => (
        Icons.check_circle_outline,
        AppColors.success,
        'Available',
      ),
      FeatureState.unavailable => (
        Icons.block,
        AppColors.danger,
        'Unavailable',
      ),
      FeatureState.checking => (Icons.sync, AppColors.inkSoft, 'Checking'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Semantics(
        label:
            '${context.tr(feature.label)}: ${context.tr(word)}. '
            '${context.tr(status.reason)}',
        excludeSemantics: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TrText(feature.label, style: theme.textTheme.titleSmall),
                  TrText(status.reason, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows a short message when the connection state changes, never on
/// every screen.
///
/// The state must hold for [settle] before it is announced, and two
/// messages are at least [minGap] apart, so an unstable connection does not
/// keep showing messages. "Online" is never announced at start; "Offline"
/// and "Limited" are, once.
class ConnectivityAnnouncer extends StatefulWidget {
  const ConnectivityAnnouncer({
    required this.monitor,
    required this.messengerKey,
    required this.child,
    this.settle = const Duration(seconds: 3),
    this.minGap = const Duration(seconds: 30),
    super.key,
  });

  final ConnectivityMonitor monitor;
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final Widget child;
  final Duration settle;
  final Duration minGap;

  @override
  State<ConnectivityAnnouncer> createState() => _ConnectivityAnnouncerState();
}

class _ConnectivityAnnouncerState extends State<ConnectivityAnnouncer> {
  /// The state last shown to the learner (null: nothing yet).
  ConnectionMode? _announced;
  ConnectionMode? _pending;
  Timer? _settleTimer;
  DateTime? _lastShownAt;

  @override
  void initState() {
    super.initState();
    widget.monitor.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(covariant ConnectivityAnnouncer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.monitor != widget.monitor) {
      oldWidget.monitor.removeListener(_changed);
      widget.monitor.addListener(_changed);
    }
  }

  void _changed() {
    final mode = widget.monitor.mode;
    if (mode == ConnectionMode.checking || mode == _pending) return;
    _pending = mode;
    _settleTimer?.cancel();
    _settleTimer = Timer(widget.settle, _announce);
  }

  void _announce() {
    _settleTimer = null;
    final mode = _pending;
    if (!mounted || mode == null || mode == _announced) return;
    final previous = _announced;
    // Silent first "Online": that is the normal state.
    if (previous == null && mode == ConnectionMode.online) {
      _announced = mode;
      return;
    }
    final now = DateTime.now();
    final last = _lastShownAt;
    if (last != null && now.difference(last) < widget.minGap) {
      // Too soon after the last message: try again when the gap is over,
      // if the state still differs then.
      _settleTimer = Timer(widget.minGap - now.difference(last), _announce);
      return;
    }
    final message = _messageFor(mode, previous);
    _announced = mode;
    if (message == null) return;
    _lastShownAt = now;
    final messenger = widget.messengerKey.currentState;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(_snackBar(message));
  }

  static ({String title, String body, ConnectionMode mode})? _messageFor(
    ConnectionMode mode,
    ConnectionMode? previous,
  ) => switch (mode) {
    ConnectionMode.offline => (
      title: "You're currently offline",
      body:
          'You can still use your downloaded lessons, quizzes, dictionary '
          'and saved progress.',
      mode: mode,
    ),
    ConnectionMode.online when previous == ConnectionMode.offline => (
      title: "You're back online!",
      body:
          'Your Internet connection is back. Online services are being '
          'checked.',
      mode: mode,
    ),
    ConnectionMode.online => (
      title: 'Classroom computer reachable',
      body: 'Services that need the classroom computer can be used again.',
      mode: mode,
    ),
    ConnectionMode.limited => (
      title: 'Classroom computer unreachable',
      body:
          'The Internet works, but the AI Tutor and new lessons need the '
          'classroom computer. Your offline learning still works.',
      mode: mode,
    ),
    ConnectionMode.checking => null,
  };

  SnackBar _snackBar(({String title, String body, ConnectionMode mode}) m) =>
      SnackBar(
        key: const ValueKey('connectivity-announcement'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        backgroundColor: AppColors.charcoal,
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(m.mode.icon, color: AppColors.gold, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TrText(
                    m.title,
                    style: const TextStyle(
                      color: AppColors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  TrText(
                    m.body,
                    style: const TextStyle(color: AppColors.cream),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  @override
  void dispose() {
    _settleTimer?.cancel();
    widget.monitor.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
