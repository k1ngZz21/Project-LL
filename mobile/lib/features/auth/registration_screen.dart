import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/responsive_layout.dart';
import '../../widgets/auth_motion.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/glass_edge_frame.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_brand_mark.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_text_field.dart';
import '../../widgets/section_header.dart';
import 'auth_gateway.dart';

enum LearningPreference { language, culture, both }

class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({this.authGateway, this.onLogin, super.key});

  final AuthGateway? authGateway;
  final VoidCallback? onLogin;

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _fullNameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  Timer? _availabilityTimer;
  // Both is the sensible default; the learner can still choose one focus.
  LearningPreference? _preference = LearningPreference.both;
  bool _termsAccepted = false;
  bool _isSubmitting = false;
  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _checkingUsername = false;
  bool? _usernameAvailable;
  String? _usernameMessage;
  String? _errorMessage;

  AuthGateway get _gateway =>
      widget.authGateway ?? const UnavailableAuthGateway();

  /// Rebuilds only the "Passwords match" note while either password changes.
  late final Listenable _passwords = Listenable.merge([
    _passwordController,
    _confirmPasswordController,
  ]);

  @override
  void dispose() {
    _availabilityTimer?.cancel();
    _fullNameController.dispose();
    _usernameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _usernameChanged(String value) {
    _availabilityTimer?.cancel();
    setState(() {
      _checkingUsername = false;
      _usernameAvailable = null;
      _usernameMessage = null;
      _errorMessage = null;
    });
    final username = value.trim();
    if (!_validUsername(username)) return;
    _availabilityTimer = Timer(
      const Duration(milliseconds: 450),
      () => _checkUsername(username),
    );
  }

  bool _validUsername(String value) =>
      RegExp(r'^[A-Za-z0-9_]{3,30}$').hasMatch(value);

  Future<void> _checkUsername(String username) async {
    if (!mounted || username != _usernameController.text.trim()) return;
    setState(() {
      _checkingUsername = true;
      _usernameMessage = null;
    });
    try {
      final available = await _gateway.isUsernameAvailable(username);
      if (!mounted || username != _usernameController.text.trim()) return;
      setState(() {
        _usernameAvailable = available;
        _usernameMessage = available
            ? 'Username is available on this device.'
            : 'That username is already used on this device.';
      });
    } on AuthFailure catch (error) {
      if (!mounted || username != _usernameController.text.trim()) return;
      setState(() {
        _usernameAvailable = null;
        _usernameMessage = error.message;
      });
    } finally {
      if (mounted && username == _usernameController.text.trim()) {
        setState(() => _checkingUsername = false);
      }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_preference == null) {
      setState(() => _errorMessage = 'Choose a learning preference.');
      return;
    }
    if (!_termsAccepted) {
      setState(
        () => _errorMessage = 'Accept the Terms and Conditions to continue.',
      );
      return;
    }

    _availabilityTimer?.cancel();
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      final username = _usernameController.text.trim();
      final available = await _gateway.isUsernameAvailable(username);
      if (!mounted) return;
      if (!available) {
        setState(() {
          _usernameAvailable = false;
          _usernameMessage = 'That username is already used on this device.';
          _errorMessage = 'Choose a different username.';
        });
        return;
      }
      setState(() {
        _usernameAvailable = true;
        _usernameMessage = 'Username is available on this device.';
      });
      await _gateway.register(
        fullName: _fullNameController.text.trim(),
        username: username,
        email: _emailController.text.trim(),
        password: _passwordController.text,
        learningPreference: _preference!.name,
      );
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Shown in place of the login screen (not pushed as a route), so system
    // Back would otherwise close the app instead of returning to login.
    return PopScope(
      canPop: widget.onLogin == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isSubmitting) _returnToLogin();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            LearnLiteBrandMark(size: 30),
            SizedBox(width: 8),
            Text('LearnLite'),
          ],
        ),
        backgroundColor: AppColors.darkBackground,
        foregroundColor: AppColors.gold,
        titleTextStyle: const TextStyle(
          color: AppColors.gold,
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ),
        leading: IconButton(
          tooltip: 'Back to login',
          onPressed: _isSubmitting ? null : _returnToLogin,
          icon: const Icon(Icons.arrow_back),
        ),
        bottom: weaveAppBarBottom,
      ),
      body: SafeArea(
        child: AuthEntrance(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final padding = ResponsiveLayout.horizontalPadding(
                constraints.maxWidth,
              );
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(padding, 22, padding, 28),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AuthReveal(
                          index: 0,
                          child: Text(
                            'Create Account',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                        const SizedBox(height: 6),
                        AuthReveal(
                          index: 1,
                          child: Text(
                            'Set up your learner profile to get started.',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: AppColors.gray),
                          ),
                        ),
                        const SizedBox(height: 20),
                        AuthReveal(
                          index: 2,
                          offset: 20,
                          child: GlassEdgeFrame(
                            child: LearnLiteCard(
                              child: GlassEdgeContent(
                                child: Form(
                                  key: _formKey,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      AuthReveal(
                                        index: 3,
                                        child: AuthFieldFocus(
                                          child: LearnLiteTextField(
                                            key: const ValueKey(
                                              'registration-full-name',
                                            ),
                                            controller: _fullNameController,
                                            label: 'Full Name',
                                            hint: 'Enter your full name',
                                            prefixIcon: Icons.person_outline,
                                            textCapitalization:
                                                TextCapitalization.words,
                                            validator: (value) =>
                                                value == null ||
                                                    value.trim().isEmpty
                                                ? 'Enter your full name.'
                                                : null,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      AuthReveal(
                                        index: 4,
                                        child: AuthFieldFocus(
                                          child: LearnLiteTextField(
                                            key: const ValueKey(
                                              'registration-email',
                                            ),
                                            controller: _emailController,
                                            label: 'Email',
                                            hint: 'Enter your email address',
                                            prefixIcon: Icons.email_outlined,
                                            keyboardType:
                                                TextInputType.emailAddress,
                                            validator: _validateEmail,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      AuthReveal(
                                        index: 5,
                                        child: AuthFieldFocus(
                                          child: LearnLiteTextField(
                                            key: const ValueKey(
                                              'registration-username',
                                            ),
                                            controller: _usernameController,
                                            label: 'Username',
                                            hint: 'Choose a username',
                                            helperText: _usernameHelpText,
                                            prefixIcon: Icons.alternate_email,
                                            onChanged: _usernameChanged,
                                            validator: (value) {
                                              if (value == null ||
                                                  value.trim().isEmpty) {
                                                return 'Choose a username.';
                                              }
                                              if (!_validUsername(
                                                value.trim(),
                                              )) {
                                                return 'Use 3–30 letters, numbers, or underscores.';
                                              }
                                              return null;
                                            },
                                            suffixIcon: _availabilityIcon,
                                          ),
                                        ),
                                      ),
                                      AuthMessageSlot(
                                        child: _usernameMessage == null
                                            ? null
                                            : Padding(
                                                key: ValueKey(_usernameMessage),
                                                padding: const EdgeInsets.only(
                                                  top: 5,
                                                ),
                                                child: Text(
                                                  _usernameMessage!,
                                                  style: TextStyle(
                                                    color:
                                                        _usernameAvailable ==
                                                            false
                                                        ? AppColors.primary
                                                        : _usernameAvailable ==
                                                              true
                                                        ? const Color(
                                                            0xFF3B7A57,
                                                          )
                                                        : AppColors.gray,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                      ),
                                      const SizedBox(height: 14),
                                      AuthReveal(
                                        index: 6,
                                        child: AuthFieldFocus(
                                          child: LearnLiteTextField(
                                            key: const ValueKey(
                                              'registration-password',
                                            ),
                                            controller: _passwordController,
                                            label: 'Password',
                                            hint: 'Create a password',
                                            prefixIcon: Icons.lock_outline,
                                            obscureText: _obscurePassword,
                                            suffixIcon: IconButton(
                                              key: const ValueKey(
                                                'toggle-registration-password-visibility',
                                              ),
                                              tooltip: _obscurePassword
                                                  ? 'Show password'
                                                  : 'Hide password',
                                              onPressed: () => setState(
                                                () => _obscurePassword =
                                                    !_obscurePassword,
                                              ),
                                              icon: PasswordVisibilityIcon(
                                                obscured: _obscurePassword,
                                              ),
                                            ),
                                            validator: _validatePassword,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      AuthReveal(
                                        index: 7,
                                        child: AuthFieldFocus(
                                          child: LearnLiteTextField(
                                            key: const ValueKey(
                                              'registration-confirm-password',
                                            ),
                                            controller:
                                                _confirmPasswordController,
                                            label: 'Confirm Password',
                                            hint: 'Re-enter your password',
                                            prefixIcon:
                                                Icons.lock_reset_outlined,
                                            obscureText:
                                                _obscureConfirmPassword,
                                            suffixIcon: IconButton(
                                              key: const ValueKey(
                                                'toggle-confirm-password-visibility',
                                              ),
                                              tooltip: _obscureConfirmPassword
                                                  ? 'Show password'
                                                  : 'Hide password',
                                              onPressed: () => setState(
                                                () => _obscureConfirmPassword =
                                                    !_obscureConfirmPassword,
                                              ),
                                              icon: PasswordVisibilityIcon(
                                                obscured:
                                                    _obscureConfirmPassword,
                                              ),
                                            ),
                                            validator: (value) {
                                              if (value == null ||
                                                  value.isEmpty) {
                                                return 'Confirm your password.';
                                              }
                                              if (value !=
                                                  _passwordController.text) {
                                                return 'Passwords do not match.';
                                              }
                                              return null;
                                            },
                                          ),
                                        ),
                                      ),
                                      ListenableBuilder(
                                        listenable: _passwords,
                                        builder: (context, _) =>
                                            AuthMessageSlot(
                                              child: _passwordsMatch
                                                  ? const _PasswordsMatchNote(
                                                      key: ValueKey(
                                                        'passwords-match',
                                                      ),
                                                    )
                                                  : null,
                                            ),
                                      ),
                                      const SizedBox(height: 22),
                                      const AuthReveal(
                                        index: 8,
                                        child: SectionHeader(
                                          title: 'Learning preference',
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      AuthReveal(
                                        index: 8,
                                        child: Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            for (final preference
                                                in LearningPreference.values)
                                              ChoiceChip(
                                                label: Text(
                                                  _preferenceLabel(preference),
                                                ),
                                                selected:
                                                    _preference == preference,
                                                onSelected: _isSubmitting
                                                    ? null
                                                    : (_) => setState(() {
                                                        _preference =
                                                            preference;
                                                        _errorMessage = null;
                                                      }),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      AuthReveal(
                                        index: 9,
                                        child: Row(
                                          children: [
                                            Checkbox(
                                              value: _termsAccepted,
                                              onChanged: _isSubmitting
                                                  ? null
                                                  : (value) => setState(() {
                                                      _termsAccepted =
                                                          value ?? false;
                                                      _errorMessage = null;
                                                    }),
                                              activeColor: AppColors.primary,
                                            ),
                                            const Expanded(
                                              child: Text(
                                                'I agree to the Terms and Conditions',
                                                style: TextStyle(fontSize: 13),
                                              ),
                                            ),
                                            TextButton(
                                              key: const ValueKey(
                                                'registration-read-terms',
                                              ),
                                              onPressed: () =>
                                                  showTermsDialog(context),
                                              child: const Text('Read'),
                                            ),
                                          ],
                                        ),
                                      ),
                                      AuthMessageSlot(
                                        child: _errorMessage == null
                                            ? null
                                            : Padding(
                                                key: ValueKey(_errorMessage),
                                                padding: const EdgeInsets.only(
                                                  top: 8,
                                                ),
                                                child: Semantics(
                                                  liveRegion: true,
                                                  child: Text(
                                                    _errorMessage!,
                                                    style: const TextStyle(
                                                      color: AppColors.primary,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                      ),
                                      const SizedBox(height: 12),
                                      AuthReveal(
                                        index: 10,
                                        scaleFrom: 0.96,
                                        child: LearnLiteButton(
                                          label: 'Create Account',
                                          icon: Icons.person_add_alt_1,
                                          isLoading: _isSubmitting,
                                          onPressed: _isSubmitting
                                              ? null
                                              : _submit,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      AuthReveal(
                                        index: 11,
                                        offset: 0,
                                        child: TextButton(
                                          onPressed: _isSubmitting
                                              ? null
                                              : _returnToLogin,
                                          child: const Text(
                                            'Already have an account? Login',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        const DecorativeBorder(),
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

  /// Display only: the confirm field's validator still decides on submit.
  bool get _passwordsMatch =>
      _confirmPasswordController.text.isNotEmpty &&
      _confirmPasswordController.text == _passwordController.text;

  String get _usernameHelpText {
    if (_checkingUsername) return 'Checking on-device username availability…';
    return '3–30 letters, numbers, or underscores. Shown on your profile; '
        'you log in with your email.';
  }

  void _returnToLogin() {
    final onLogin = widget.onLogin;
    if (onLogin != null) {
      onLogin();
    } else {
      Navigator.of(context).pop();
    }
  }

  Widget? get _availabilityIcon {
    if (_checkingUsername) {
      return const Padding(
        padding: EdgeInsets.all(14),
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_usernameAvailable == null) return null;
    return Icon(
      _usernameAvailable! ? Icons.check_circle_outline : Icons.error_outline,
      color: _usernameAvailable! ? const Color(0xFF3B7A57) : AppColors.primary,
    );
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return 'Create a password.';
    if (value.length < 10 ||
        !RegExp(r'[a-z]').hasMatch(value) ||
        !RegExp(r'[A-Z]').hasMatch(value) ||
        !RegExp(r'\d').hasMatch(value)) {
      return 'Use 10+ characters with uppercase, lowercase, and a number.';
    }
    return null;
  }

  String? _validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Enter your email address.';
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  String _preferenceLabel(LearningPreference preference) =>
      switch (preference) {
        LearningPreference.language => 'Language',
        LearningPreference.culture => 'Culture',
        LearningPreference.both => 'Both',
      };
}

/// Shows what LearnLite does with the learner's data, as implemented. It is
/// not legal text: the owner has not supplied approved Terms and Conditions
/// yet (OWNER_ACTIONS.md), and none are invented here.
Future<void> showTermsDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Terms and Conditions'),
    content: const SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The full Terms and Conditions have not been published yet. '
            'This is how LearnLite handles your information today:',
          ),
          SizedBox(height: 12),
          _TermsPoint(
            'Your name, email and password are managed by Firebase '
            'Authentication (Google) so you can log in.',
          ),
          _TermsPoint(
            'Your lessons, quiz results, XP, avatar and saved words are '
            'stored only on this device. Uninstalling the app removes them.',
          ),
          _TermsPoint(
            'AI Tutor questions are sent to the LearnLite classroom computer '
            'that runs the Tutor, not to an outside AI service.',
          ),
          _TermsPoint(
            'Subanen vocabulary comes from community workbooks and is marked '
            '"Pending review" until a fluent speaker verifies it.',
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
    ],
  ),
);

class _TermsPoint extends StatelessWidget {
  const _TermsPoint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 6, right: 8),
          child: Icon(Icons.circle, size: 6),
        ),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// A small green note under Confirm Password once both passwords match.
class _PasswordsMatchNote extends StatelessWidget {
  const _PasswordsMatchNote({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(top: 6, left: 4),
    child: Row(
      children: [
        Icon(Icons.check_circle_outline, size: 16, color: AppColors.success),
        SizedBox(width: 6),
        Text(
          'Passwords match',
          style: TextStyle(color: AppColors.success, fontSize: 12),
        ),
      ],
    ),
  );
}
