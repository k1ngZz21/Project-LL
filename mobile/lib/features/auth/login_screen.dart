import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../widgets/auth_motion.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/glass_edge_frame.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_brand_mark.dart';
import '../../widgets/learnlite_text_field.dart';
import 'auth_gateway.dart';
import 'registration_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    this.authGateway,
    this.onCreateAccount,
    this.onContinueOffline,
    this.initialErrorMessage,
    super.key,
  });

  final AuthGateway? authGateway;
  final VoidCallback? onCreateAccount;
  final VoidCallback? onContinueOffline;
  final String? initialErrorMessage;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isSubmitting = false;
  bool _obscurePassword = true;
  String? _errorMessage;
  AuthGateway get _gateway =>
      widget.authGateway ?? const UnavailableAuthGateway();

  @override
  void initState() {
    super.initState();
    _errorMessage = widget.initialErrorMessage;
  }

  @override
  void didUpdateWidget(covariant LoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialErrorMessage != oldWidget.initialErrorMessage) {
      _errorMessage = widget.initialErrorMessage;
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      await _gateway.signIn(
        username: _usernameController.text,
        password: _passwordController.text,
      );
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.darkBackground,
      body: SafeArea(
        // One entrance run per visit: the header settles, then the form
        // items rise in one after another (see auth_motion.dart).
        child: AuthEntrance(
          child: LayoutBuilder(
            builder: (context, _) {
              return SingleChildScrollView(
                padding: EdgeInsets.zero,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _BrandHeader(),
                        GlassEdgeFrame(
                          // The sheet runs edge to edge on phones: start the
                          // corners further in so they open within the screen.
                          inset: 18,
                          child: CurvedSheet(
                            padding: const EdgeInsets.fromLTRB(24, 10, 24, 28),
                            child: GlassEdgeContent(
                              child: Form(
                                key: _formKey,
                                child: _buildForm(context),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _clearError(String _) {
    if (_errorMessage != null) setState(() => _errorMessage = null);
  }

  Widget _buildForm(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthReveal(
          index: 3,
          child: Text(
            'Log in to your account',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontSize: 24),
          ),
        ),
        const SizedBox(height: 4),
        AuthReveal(
          index: 4,
          child: Text(
            'Use the email and password of your LearnLite account.',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppColors.gray),
          ),
        ),
        const SizedBox(height: 20),
        AuthReveal(
          index: 5,
          child: AuthFieldFocus(
            child: LearnLiteTextField(
              key: const ValueKey('login-username'),
              controller: _usernameController,
              label: 'Email',
              hint: 'Enter your email address',
              prefixIcon: Icons.mail_outline_rounded,
              keyboardType: TextInputType.emailAddress,
              textCapitalization: TextCapitalization.none,
              onChanged: _clearError,
              validator: _validateIdentifier,
            ),
          ),
        ),
        const SizedBox(height: 14),
        AuthReveal(
          index: 6,
          child: AuthFieldFocus(
            child: LearnLiteTextField(
              key: const ValueKey('login-password'),
              controller: _passwordController,
              label: 'Password',
              hint: '••••••••',
              prefixIcon: Icons.lock_outline_rounded,
              obscureText: _obscurePassword,
              suffixIcon: IconButton(
                key: const ValueKey('toggle-login-password-visibility'),
                tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                icon: PasswordVisibilityIcon(obscured: _obscurePassword),
              ),
              onChanged: _clearError,
              validator: (value) => value == null || value.isEmpty
                  ? 'Enter your password.'
                  : null,
            ),
          ),
        ),
        AuthReveal(
          index: 7,
          offset: 0,
          child: Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _showPasswordRecovery,
              child: const Text('Forgot password?'),
            ),
          ),
        ),
        AuthMessageSlot(
          child: _errorMessage == null
              ? null
              : _ErrorMessage(
                  key: ValueKey(_errorMessage),
                  message: _errorMessage!,
                ),
        ),
        const SizedBox(height: 4),
        AuthReveal(
          index: 8,
          scaleFrom: 0.96,
          child: LearnLiteButton(
            label: 'Log in',
            isLoading: _isSubmitting,
            onPressed: _isSubmitting ? null : _submit,
          ),
        ),
        const SizedBox(height: 12),
        const AuthReveal(
          index: 9,
          offset: 0,
          child: Row(
            children: [
              Expanded(child: Divider()),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text('or', style: TextStyle(color: AppColors.gray)),
              ),
              Expanded(child: Divider()),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AuthReveal(
          index: 10,
          child: LearnLiteButton(
            label: 'Create an account',
            onPressed: _isSubmitting
                ? null
                : widget.onCreateAccount ??
                      () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => RegistrationScreen(
                            authGateway: widget.authGateway,
                          ),
                        ),
                      ),
            variant: LearnLiteButtonVariant.outlined,
          ),
        ),
        if (widget.onContinueOffline != null) ...[
          const SizedBox(height: 8),
          AuthReveal(
            index: 11,
            child: TextButton.icon(
              key: const ValueKey('continue-offline'),
              onPressed: widget.onContinueOffline,
              icon: const Icon(Icons.school_outlined),
              label: const Text('Try the lessons without an account'),
            ),
          ),
        ],
        const SizedBox(height: 16),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.offline_pin_outlined, size: 17, color: AppColors.gray),
            SizedBox(width: 7),
            Flexible(
              child: Text(
                'Lessons work offline. Creating an account or logging in needs Internet.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.gray, fontSize: 12),
              ),
            ),
          ],
        ),
        if (!_gateway.isConfigured) ...[
          const SizedBox(height: 8),
          const Text(
            'Sign-in is not configured yet.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.gray, fontSize: 12),
          ),
          if (_gateway.initializationError != null) ...[
            const SizedBox(height: 4),
            Text(
              _gateway.initializationError!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.gray, fontSize: 12),
            ),
          ],
        ],
      ],
    );
  }

  Future<void> _showPasswordRecovery() {
    return showAuthDialog<void>(
      context: context,
      builder: (context) => _PasswordResetDialog(authGateway: _gateway),
    );
  }

  String? _validateIdentifier(String? value) {
    if (value == null || value.trim().isEmpty) return 'Enter your email.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())) {
      return 'Enter a valid email address.';
    }
    return null;
  }
}

class _PasswordResetDialog extends StatefulWidget {
  const _PasswordResetDialog({required this.authGateway});

  final AuthGateway authGateway;

  @override
  State<_PasswordResetDialog> createState() => _PasswordResetDialogState();
}

class _PasswordResetDialogState extends State<_PasswordResetDialog> {
  final _emailController = TextEditingController();
  bool _isSending = false;
  bool _messageIsError = false;
  String? _message;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _sendResetEmail() async {
    final email = _emailController.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() {
        _message = 'Enter a valid email address.';
        _messageIsError = true;
      });
      return;
    }

    setState(() {
      _isSending = true;
      _message = null;
      _messageIsError = false;
    });
    try {
      await widget.authGateway.sendPasswordResetEmail(email);
      if (mounted) {
        setState(() {
          _message = 'If an account matches that email, a password reset link is on its way.';
        });
      }
    } on AuthFailure catch (error) {
      if (mounted) {
        setState(() {
          _message = error.message;
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reset your password'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Enter the email address linked to your account.'),
        const SizedBox(height: 12),
        AuthFieldFocus(
          child: TextField(
            key: const ValueKey('password-reset-email'),
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email',
              hintText: 'name@example.com',
            ),
          ),
        ),
        AuthMessageSlot(
          child: _message == null
              ? null
              : Padding(
                  key: ValueKey(_message),
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _message!,
                      style: TextStyle(
                        color: _messageIsError
                            ? AppColors.primary
                            : AppColors.gray,
                      ),
                    ),
                  ),
                ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _isSending ? null : () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
      FilledButton(
        onPressed: _isSending ? null : _sendResetEmail,
        child: _isSending
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Send reset email'),
      ),
    ],
  );
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    // The bottom edge is the dark area showing through the curved top of
    // the cream sheet below (CurvedSheet), so the header reads as one large
    // curved shape. The logo settles from slightly above as it fades in.
    return Container(
      color: AppColors.darkBackground,
      child: Column(
        children: [
          const DecorativeBorder(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
            child: Column(
              children: [
                const AuthReveal(
                  index: 0,
                  offset: -10,
                  child: LearnLiteBrandMark(size: 68),
                ),
                const SizedBox(height: 12),
                AuthReveal(
                  index: 1,
                  offset: -8,
                  child: Text(
                    'LearnLite',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: AppColors.white,
                      fontSize: 27,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                AuthReveal(
                  index: 2,
                  offset: -6,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text(
                      'Learn the Subanen language and culture, even without internet.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: const Color(0xFFD8D0C4),
                        fontSize: 12.5,
                      ),
                    ),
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

class _ErrorMessage extends StatelessWidget {
  const _ErrorMessage({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        liveRegion: true,
        child: Text(message, style: const TextStyle(color: AppColors.primary)),
      ),
    );
  }
}
