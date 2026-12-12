import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../learnlite/learnlite_api.dart' show plainErrorText;
import '../glassy/glassy.dart';

final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.store});

  final AdminStore store;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _loading = false;
  bool _sending = false;
  String? _error;
  String? _info;
  EmailNotVerifiedException? _unverified;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading || !_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
      _info = null;
      _unverified = null;
    });
    try {
      await widget.store.signIn(_email.text, _password.text);
    } on EmailNotVerifiedException catch (e) {
      if (mounted) {
        setState(() {
          _unverified = e;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = plainErrorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (!_emailPattern.hasMatch(email)) {
      setState(() {
        _info = null;
        _error = 'Enter your account email above, then choose "Forgot password?" again.';
      });
      return;
    }
    await _send(
      () => widget.store.sendPasswordReset(email),
      'If $email has a LearnLite account, Firebase has sent it a password reset link.',
    );
  }

  Future<void> _resendVerification() async {
    final pending = _unverified;
    if (pending == null) return;
    await _send(
      () => widget.store.resendVerification(),
      'Verification email sent to ${_email.text.trim()}. Open the link, then sign in.',
    );
  }

  Future<void> _send(Future<void> Function() action, String done) async {
    setState(() {
      _sending = true;
      _error = null;
      _info = null;
    });
    try {
      await action();
      if (mounted) setState(() => _info = done);
    } catch (e) {
      if (mounted) setState(() => _error = plainErrorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// What the sign-in is doing right now, from the store's state.
  String get _phase => switch (widget.store.authState) {
        AdminAuthState.verifyingAccess => 'Checking your email…',
        AdminAuthState.establishingSession => 'Checking administrator access…',
        _ => 'Signing in…',
      };

  @override
  Widget build(BuildContext context) {
    final setupProblem = widget.store.configurationError;
    final busy = _loading || _sending;
    // Read here, not in initState: the screen can keep its state across a
    // quick shell -> login switch. An attempt's own message takes priority.
    final error = _error ?? (_info == null ? widget.store.signOutReason : null);
    final narrow = MediaQuery.sizeOf(context).width < 480;
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final card = ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: GlassPanel(
                opacity: 0.12,
                padding: EdgeInsets.fromLTRB(
                  narrow ? 20 : 36,
                  28,
                  narrow ? 20 : 36,
                  narrow ? 24 : 32,
                ),
                child: AutofillGroup(
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 8),
                        const Center(child: BrandMark(size: 64)),
                        const SizedBox(height: 18),
                        Semantics(
                          header: true,
                          child: Text(
                            'LearnLite Admin',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Sign in with your LearnLite administrator account',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: GlassTokens.textMuted),
                        ),
                        const SizedBox(height: 28),
                        if (setupProblem != null) ...[
                          _Notice(
                            icon: Icons.settings_suggest_rounded,
                            color: GlassTokens.warning,
                            text: setupProblem,
                          ),
                          const SizedBox(height: 16),
                        ],
                        GlassTextField(
                          controller: _email,
                          label: 'Email',
                          icon: Icons.alternate_email,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.email, AutofillHints.username],
                          onSubmitted: (_) => _passwordFocus.requestFocus(),
                          validator: (v) =>
                              _emailPattern.hasMatch(v?.trim() ?? '') ? null : 'Enter a valid email',
                        ),
                        const SizedBox(height: 14),
                        GlassTextField(
                          controller: _password,
                          focusNode: _passwordFocus,
                          label: 'Password',
                          icon: Icons.lock_outline,
                          obscure: true,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          onSubmitted: (_) => _submit(),
                          validator: (v) => (v == null || v.isEmpty) ? 'Enter your password' : null,
                        ),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Checkbox(
                                  value: widget.store.rememberDevice,
                                  onChanged: busy
                                      ? null
                                      : (v) => setState(() => widget.store.rememberDevice = v ?? true),
                                  activeColor: GlassTokens.accent,
                                  checkColor: GlassTokens.surface,
                                ),
                                const Flexible(
                                  child: Text('Keep me signed in on this device', style: TextStyle(fontSize: 13)),
                                ),
                              ],
                            ),
                            TextButton(
                              onPressed: busy || setupProblem != null ? null : _forgotPassword,
                              style: TextButton.styleFrom(foregroundColor: GlassTokens.accent),
                              child: const Text('Forgot password?'),
                            ),
                          ],
                        ),
                        if (error != null) ...[
                          const SizedBox(height: 4),
                          _Notice(
                            icon: Icons.error_outline_rounded,
                            color: GlassTokens.danger,
                            text: error,
                            action: _unverified != null
                                ? TextButton(
                                    onPressed: busy ? null : _resendVerification,
                                    style: TextButton.styleFrom(
                                      foregroundColor: GlassTokens.accent,
                                      padding: EdgeInsets.zero,
                                      minimumSize: const Size(0, 32),
                                    ),
                                    child: const Text('Resend verification email'),
                                  )
                                : _error == null && widget.store.canRetryRestore
                                    ? TextButton(
                                        onPressed: busy ? null : widget.store.restore,
                                        style: TextButton.styleFrom(
                                          foregroundColor: GlassTokens.accent,
                                          padding: EdgeInsets.zero,
                                          minimumSize: const Size(0, 32),
                                        ),
                                        child: const Text('Try to resume the saved session'),
                                      )
                                    : null,
                          ),
                        ],
                        if (_info != null) ...[
                          const SizedBox(height: 4),
                          _Notice(
                            icon: Icons.mark_email_read_outlined,
                            color: GlassTokens.success,
                            text: _info!,
                          ),
                        ],
                        const SizedBox(height: 20),
                        GlassButton(
                          label: _loading ? _phase : 'Sign in',
                          icon: _loading ? null : Icons.login_rounded,
                          expand: true,
                          onPressed: busy || setupProblem != null ? null : _submit,
                        ),
                        if (_loading) ...[
                          const SizedBox(height: 12),
                          const LinearProgressIndicator(minHeight: 2),
                        ],
                        const SizedBox(height: 18),
                        Text(
                          'Firebase project ${widget.store.config.firebaseProjectId}\n'
                          'Server ${widget.store.config.normalizedBaseUrl}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: GlassTokens.textMuted,
                            fontSize: 12,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
    final form = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(GlassTokens.space4),
        child: card,
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: wide
            ? Row(
                children: [
                  const Expanded(flex: 5, child: _BrandPanel()),
                  Expanded(flex: 4, child: form),
                ],
              )
            : form,
      ),
    );
  }
}

/// Left half of the wide sign-in screen: the LearnLite story in the woven
/// red, gold and black of Subanen textiles.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(GlassTokens.radius + 4),
        color: GlassTokens.sidebar,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(GlassTokens.radius + 4),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(48, 44, 48, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      BrandMark(size: 42),
                      SizedBox(width: 14),
                      Text(
                        'LearnLite',
                        style: TextStyle(
                          color: GlassTokens.onDark,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  const GlassOverline('Administration', color: GlassTokens.goldOnDark),
                  const SizedBox(height: 16),
                  const Text(
                    'Keep the Subanen\nlanguage alive.',
                    style: TextStyle(
                      color: GlassTokens.onDark,
                      fontSize: 36,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                      letterSpacing: -0.6,
                    ),
                  ),
                  const SizedBox(height: 18),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: const Text(
                      'Publish lessons, review dictionary words with fluent speakers, '
                      'and follow how learners progress, from one place.',
                      style: TextStyle(fontSize: 15, height: 1.55, color: GlassTokens.onDarkMuted),
                    ),
                  ),
                  const SizedBox(height: 32),
                  const SizedBox(width: 220, child: WovenBand(height: 4)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.color, required this.text, this.action});

  final IconData icon;
  final Color color;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: const TextStyle(fontSize: 13, height: 1.4)),
                  ?action,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
