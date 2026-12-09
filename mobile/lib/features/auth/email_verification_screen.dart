import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/learning_experience/experience_strings.dart';
import '../../core/learning_experience/learning_experience.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_brand_mark.dart';
import '../../widgets/learnlite_button.dart';
import 'auth_gateway.dart';
import '../../core/localization/app_language.dart';

/// Shown while a new account's email is not verified. The app stays closed
/// until Firebase reports the address verified ([AuthGateway.
/// refreshEmailVerification]); this screen never marks it verified itself.
class EmailVerificationScreen extends StatefulWidget {
  const EmailVerificationScreen({
    required this.email,
    required this.authGateway,
    required this.onSignOut,
    required this.onVerified,
    this.onChangeEmail,
    this.resendCooldown = const Duration(seconds: 60),
    super.key,
  });

  final String email;
  final AuthGateway authGateway;
  final Future<void> Function() onSignOut;
  final VoidCallback onVerified;

  /// "Wrong email? Start again": signs out and opens Sign Up. Hidden when
  /// null.
  final Future<void> Function()? onChangeEmail;

  /// How long "Send the email again" waits after a successful send, so the
  /// learner cannot flood their inbox (Firebase also limits it).
  final Duration resendCooldown;

  @override
  State<EmailVerificationScreen> createState() =>
      _EmailVerificationScreenState();
}

class _EmailVerificationScreenState extends State<EmailVerificationScreen> {
  bool _isSending = false;
  bool _isChecking = false;
  bool _isLeaving = false;
  String? _message;
  bool _messageIsError = false;
  int _cooldownLeft = 0;
  Timer? _cooldownTimer;

  ExperienceStrings get _strings => ExperienceStrings.of(context);
  bool get _easy => LearningExperienceScope.isEasy(context);

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  bool get _busy => _isSending || _isChecking || _isLeaving;

  void _startCooldown() {
    _cooldownTimer?.cancel();
    final seconds = widget.resendCooldown.inSeconds;
    if (seconds <= 0) return;
    setState(() => _cooldownLeft = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _cooldownLeft--);
      if (_cooldownLeft <= 0) timer.cancel();
    });
  }

  /// A failure in words a learner can act on. In Easy Mode no connection
  /// gets the plain "Check your connection" message; otherwise LearnLite's
  /// own (already plain) message is shown as before.
  String _failureText(AuthFailure error) =>
      _easy && error.isOffline ? _strings.offlineMessage : error.message;

  Future<void> _resend() async {
    if (_busy || _cooldownLeft > 0) return;
    setState(() {
      _isSending = true;
      _message = null;
      _messageIsError = false;
    });
    try {
      await widget.authGateway.resendVerificationEmail();
      if (!mounted) return;
      setState(() {
        _message = _easy ? _strings.resendSentEasy : _strings.resendSent;
        _messageIsError = false;
      });
      _startCooldown();
    } on AuthFailure catch (error) {
      if (mounted) {
        setState(() {
          _message = _failureText(error);
          _messageIsError = true;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _message = _strings.tryAgainMessage;
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _checkVerification() async {
    if (_busy) return;
    setState(() {
      _isChecking = true;
      _message = null;
    });
    try {
      final verified = await widget.authGateway.refreshEmailVerification();
      if (!mounted) return;
      setState(() {
        _message = verified
            ? _strings.verifiedSuccess
            : _easy
            ? _strings.notVerifiedYetEasy
            : _strings.notVerifiedYet;
        _messageIsError = !verified;
      });
      if (verified) widget.onVerified();
    } on AuthFailure catch (error) {
      if (mounted) {
        setState(() {
          _message = _failureText(error);
          _messageIsError = true;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _message = _strings.tryAgainMessage;
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _isChecking = false);
    }
  }

  Future<void> _leave(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _isLeaving = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _isLeaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = _strings;
    final easy = LearningExperienceScope.isEasy(context);
    final textTheme = Theme.of(context).textTheme;
    final intro = (easy ? strings.verifyIntroEasy : strings.verifyIntro)
        .replaceAll('{email}', widget.email);

    return Scaffold(
      backgroundColor: AppColors.darkBackground,
      appBar: AppBar(
        backgroundColor: AppColors.darkBackground,
        foregroundColor: AppColors.gold,
        leading: IconButton(
          key: const ValueKey('verification-back'),
          tooltip: strings.backToSignIn,
          onPressed: _busy ? null : () => _leave(widget.onSignOut),
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const LearnLiteBrandMark(size: 56),
                  const SizedBox(height: 20),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    child: ColoredBox(
                      color: AppColors.cream,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const DecorativeBorder(height: 10),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 26, 22, 18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Center(
                                  child: IconBadge(
                                    icon: Icons.mark_email_unread_rounded,
                                    size: 64,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Semantics(
                                  header: true,
                                  child: Text(
                                    easy
                                        ? strings.verifyTitleEasy
                                        : strings.verifyTitle,
                                    textAlign: TextAlign.center,
                                    style: textTheme.headlineSmall,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  intro,
                                  textAlign: TextAlign.center,
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: AppColors.inkSoft,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                _VerificationSteps(
                                  title: strings.verifyStepsTitle,
                                  steps: strings.verifySteps,
                                  initiallyExpanded: easy,
                                ),
                                if (_message != null) ...[
                                  const SizedBox(height: 16),
                                  _StatusMessage(
                                    message: _message!,
                                    isError: _messageIsError,
                                  ),
                                ],
                                const SizedBox(height: 22),
                                LearnLiteButton(
                                  key: const ValueKey('verification-check'),
                                  onPressed: _busy ? null : _checkVerification,
                                  isLoading: _isChecking,
                                  icon: Icons.verified_rounded,
                                  label: strings.verifiedButton,
                                ),
                                const SizedBox(height: 10),
                                LearnLiteButton(
                                  key: const ValueKey('verification-resend'),
                                  variant: LearnLiteButtonVariant.outlined,
                                  // The countdown may wrap rather than lose
                                  // its seconds behind "…".
                                  maxLines: 2,
                                  onPressed: _busy || _cooldownLeft > 0
                                      ? null
                                      : _resend,
                                  icon: Icons.forward_to_inbox_rounded,
                                  label: _isSending
                                      ? strings.resendSending
                                      : _cooldownLeft > 0
                                      ? (easy
                                                ? strings.resendWaitEasy
                                                : strings.resendWait)
                                            .replaceAll(
                                          '{seconds}',
                                          '$_cooldownLeft',
                                        )
                                      : easy
                                      ? strings.resendButtonEasy
                                      : strings.resendButton,
                                ),
                                const SizedBox(height: 6),
                                if (widget.onChangeEmail != null)
                                  TextButton(
                                    key: const ValueKey(
                                      'verification-change-email',
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : () => _leave(widget.onChangeEmail!),
                                    child: Text(
                                      strings.wrongEmailButton,
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _leave(widget.onSignOut),
                                  child: Text(strings.signOut),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The numbered "how to check your email" steps. Open from the start in
/// Easy Mode, folded (one tap away) in Standard Mode.
class _VerificationSteps extends StatelessWidget {
  const _VerificationSteps({
    required this.title,
    required this.steps,
    required this.initiallyExpanded,
  });

  final String title;
  final List<String> steps;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: ExpansionTile(
        key: ValueKey('verification-steps-$initiallyExpanded'),
        initiallyExpanded: initiallyExpanded,
        tilePadding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppSpace.md,
          0,
          AppSpace.md,
          AppSpace.md,
        ),
        leading: const Icon(Icons.help_outline_rounded),
        title: Text(title, style: textTheme.titleSmall),
        children: [
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconBadge(
                    text: '${i + 1}',
                    tone: IconBadgeTone.gold,
                    size: 28,
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(steps[i], style: textTheme.bodyMedium),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusMessage extends StatelessWidget {
  const _StatusMessage({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError ? AppColors.lightPink : AppColors.successSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        context.tr(message),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          color: isError ? AppColors.redDark : AppColors.success,
        ),
      ),
    ),
  );
}
