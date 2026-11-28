import 'package:flutter/material.dart';

import '../core/app_log.dart';
import '../core/startup/startup_progress.dart';
import '../widgets/startup_screen.dart';

/// Shows the startup screen from the first frame while [initialize] runs the
/// app's real startup stages, then hands over to [builder]. A failed stage
/// stops with its reason and a "Try again" button; nothing waits forever on
/// the Internet, because every network step after this has its own timeout
/// and an offline fallback.
///
/// Used by both builds (see `entry/`), so startup logic is not duplicated.
class StartupApp<T> extends StatefulWidget {
  const StartupApp({
    required this.progress,
    required this.initialize,
    required this.builder,
    this.title = 'LearnLite',
    super.key,
  });

  final StartupProgress progress;
  final Future<T> Function(StartupProgress progress) initialize;
  final Widget Function(T value, StartupProgress progress) builder;
  final String title;

  @override
  State<StartupApp<T>> createState() => _StartupAppState<T>();
}

class _StartupAppState<T> extends State<StartupApp<T>> {
  T? _value;
  bool _ready = false;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (_running) return;
    _running = true;
    final progress = widget.progress..clearFailure();
    try {
      final value = await widget.initialize(progress);
      if (!mounted) return;
      setState(() {
        _value = value;
        _ready = true;
      });
    } catch (error) {
      appLog('LearnLite: startup failed (${error.runtimeType})');
      if (!progress.failed) {
        progress.fail(
          progress.active?.id ?? progress.stages.first.id,
          'LearnLite could not start. Try again.',
        );
      }
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.builder(_value as T, widget.progress);
    return MaterialApp(
      title: widget.title,
      debugShowCheckedModeBanner: false,
      home: StartupScreen(
        progress: widget.progress,
        title: widget.title,
        onRetry: _start,
      ),
    );
  }
}
