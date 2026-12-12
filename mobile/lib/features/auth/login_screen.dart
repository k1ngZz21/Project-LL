import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../widgets/auth_motion.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/info_note.dart';
import '../../widgets/language_selector.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_brand_mark.dart';
import '../../widgets/learnlite_text_field.dart';
import 'auth_gateway.dart';
import 'registration_screen.dart';
import '../../core/localization/app_language.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    this.authGateway,
    this.onCreateAccount,
    this.initialErrorMessage,
    super.key,
  });

  final AuthGateway? authGateway;
  final VoidCallback? onCreateAccount;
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
      TextInput.finishAutofillContext();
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
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.zero,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _BrandHeader(),
                        Container(
                          decoration: const BoxDecoration(
                            color: AppColors.cream,
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(AppRadius.xl),
                            ),
                          ),
                          padding: const EdgeInsets.fromLTRB(
                            AppSpace.xl,
                            AppSpace.xl,
                            AppSpace.xl,
                            AppSpace.xxl,
                          ),
                          child: Form(
                            key: _formKey,
                            child: AutofillGroup(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  AuthReveal(
                                    index: 3,
                                    child: TrText(
                                      'Log in to your account',
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  AuthReveal(
                                    index: 4,
                                    child: TrText(
                                      'Use your email or username and your password.',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(color: AppColors.inkSoft),
                                    ),
                                  ),
                                  const SizedBox(height: AppSpace.xl),
                                  AuthReveal(
                                    index: 5,
                                    child: AuthFieldFocus(
                                      child: LearnLiteTextField(
                                        key: const ValueKey('login-username'),
                                        controller: _usernameController,
                                        label: 'Email or username',
                                        prefixIcon:
                                            Icons.person_outline_rounded,
                                        keyboardType:
                                            TextInputType.emailAddress,
                                        textCapitalization:
                                            TextCapitalization.none,
                                        textInputAction: TextInputAction.next,
                                        autocorrect: false,
                                        autofillHints: const [
                                          AutofillHints.email,
                                          AutofillHints.username,
                                        ],
                                        onChanged: (_) {
                                          if (_errorMessage != null) {
                                            setState(
                                              () => _errorMessage = null,
                                            );
                                          }
                                        },
                                        validator: _validateIdentifier,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: AppSpace.md),
                                  AuthReveal(
                                    index: 6,
                                    child: AuthFieldFocus(
                                      child: LearnLiteTextField(
                                        key: const ValueKey('login-password'),
                                        controller: _passwordController,
                                        label: 'Password',
                                        prefixIcon: Icons.lock_outline_rounded,
                                        obscureText: _obscurePassword,
                                        textInputAction: TextInputAction.done,
                                        autofillHints: const [
                                          AutofillHints.password,
                                        ],
                                        onFieldSubmitted: (_) {
                                          if (!_isSubmitting) _submit();
                                        },
                                        suffixIcon: IconButton(
                                          key: const ValueKey(
                                            'toggle-login-password-visibility',
                                          ),
                                          tooltip: context.tr(
                                            _obscurePassword
                                                ? 'Show password'
                                                : 'Hide password',
                                          ),
                                          onPressed: () => setState(
                                            () => _obscurePassword =
                                                !_obscurePassword,
                                          ),
                                          icon: PasswordVisibilityIcon(
                                            obscured: _obscurePassword,
                                          ),
                                        ),
                                        onChanged: (_) {
                                          if (_errorMessage != null) {
                                            setState(
                                              () => _errorMessage = null,
                                            );
                                          }
                                        },
                                        validator: (value) =>
                                            value == null || value.isEmpty
                                            ? context.tr('Enter your password.')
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
                                        child: const TrText('Forgot password?'),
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
                                  AuthReveal(
                                    index: 9,
                                    offset: 0,
                                    child: const Row(
                                      children: [
                                        Expanded(child: Divider()),
                                        Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          child: TrText(
                                            'or',
                                            style: TextStyle(
                                              color: AppColors.gray,
                                            ),
                                          ),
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
                                                    builder: (_) =>
                                                        RegistrationScreen(
                                                          authGateway: widget
                                                              .authGateway,
                                                        ),
                                                  ),
                                                ),
                                      variant: LearnLiteButtonVariant.outlined,
                                    ),
                                  ),
                                  const SizedBox(height: AppSpace.lg),
                                  AuthReveal(
                                    index: 11,
                                    offset: 0,
                                    child: const InfoNote(
                                      icon: Icons.offline_pin_outlined,
                                      message: 'Creating an account or logging in needs Internet. After you sign in, lessons work offline.',
                                    ),
                                  ),
                                  if (!_gateway.isConfigured) ...[
                                    const SizedBox(height: 8),
                                    const TrText(
                                      'Sign-in is not configured yet.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: AppColors.gray,
                                        fontSize: 12,
                                      ),
                                    ),
                                    if (_gateway.initializationError !=
                                        null) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        _gateway.initializationError!,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: AppColors.gray,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ],
                                ],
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

  Future<void> _showPasswordRecovery() {
    return showAuthDialog<void>(
      context: context,
      builder: (context) => _PasswordResetDialog(authGateway: _gateway),
    );
  }

  String? _validateIdentifier(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return context.tr('Enter your email or username.');
    if (text.contains('@')) {
      return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)
          ? null
          : context.tr('Enter a valid email address.');
    }
    return RegExp(r'^[A-Za-z0-9_]{3,30}$').hasMatch(text)
        ? null
        : context.tr('Usernames use 3–30 letters, numbers, or underscores.');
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
    title: const TrText('Reset your password'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TrText('Enter the email address linked to your account.'),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('password-reset-email'),
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(
            labelText: context.tr('Email'),
            hintText: 'name@example.com',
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
                      context.tr(_message!),
                      style: TextStyle(
                        color: _messageIsError
                            ? AppColors.danger
                            : AppColors.inkSoft,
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
        child: const TrText('Close'),
      ),
      FilledButton(
        onPressed: _isSending ? null : _sendResetEmail,
        child: _isSending
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const TrText('Send reset email'),
      ),
    ],
  );
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.darkBackground,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              AppSpace.xxl,
              AppSpace.xl,
              AppSpace.xl,
            ),
            child: Column(
              children: [
                const Align(
                  alignment: Alignment.centerRight,
                  child: _LanguageButton(),
                ),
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
                    style: Theme.of(context).textTheme.headlineLarge
                        ?.copyWith(color: AppColors.white),
                  ),
                ),
                const SizedBox(height: 6),
                AuthReveal(
                  index: 2,
                  offset: -6,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: TrText(
                      'Learn the Subanen language and culture, even without internet.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: AppColors.creamSecondary),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const DecorativeBorder(),
        ],
      ),
    );
  }
}

/// Shows the language this phone last used, and changes it before sign-in.
/// The choice becomes this device's default; after sign-in each account's
/// own language takes over.
class _LanguageButton extends StatelessWidget {
  const _LanguageButton();

  @override
  Widget build(BuildContext context) {
    final controller = LanguageScope.controllerOf(context);
    if (controller == null) return const SizedBox.shrink();
    final language = LanguageScope.of(context);
    return TextButton.icon(
      key: const ValueKey('login-language'),
      style: TextButton.styleFrom(
        foregroundColor: AppColors.gold,
        minimumSize: const Size(48, 48),
      ),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const TrText('App language'),
          content: SingleChildScrollView(
            child: LanguageSelector(
              value: language,
              compact: true,
              onChanged: (choice) {
                controller.setLanguage(choice);
                Navigator.of(dialogContext).pop();
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const TrText('Close'),
            ),
          ],
        ),
      ),
      icon: const Icon(Icons.translate_rounded, size: 20),
      label: Text(
        language.nativeName,
        semanticsLabel: '${context.tr('App language')}: ${language.nativeName}',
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
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                Icons.error_outline_rounded,
                size: 18,
                color: AppColors.danger,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                context.tr(message),
                style: const TextStyle(color: AppColors.danger),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
