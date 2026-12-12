import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_colors.dart';
import '../../app/responsive_layout.dart';
import '../../core/learning_experience/experience_strings.dart';
import '../../core/learning_experience/learning_experience.dart';
import '../../core/privacy_notice.dart';
import '../privacy/privacy_policy_screen.dart';
import '../../widgets/auth_motion.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/language_selector.dart';
import '../../widgets/learnlite_brand_mark.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learning_experience_selector.dart';
import '../../widgets/learnlite_text_field.dart';
import '../../widgets/section_header.dart';
import 'auth_gateway.dart';
import '../../core/localization/app_language.dart';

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
  /// "I have read the Privacy Notice": an acknowledgment only, not consent
  /// to anything else.
  bool _privacyAcknowledged = false;

  /// Standard unless this phone is already showing Easy Mode. Never chosen
  /// from age or any other detail: only the learner picks it.
  LearningExperience _experience = LearningExperience.standard;

  /// The language this phone already shows (English for a new phone).
  /// Applied at once, so the rest of sign-up is read in it.
  AppLanguage _language = AppLanguage.english;
  bool _experienceInitialized = false;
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_experienceInitialized) return;
    _experienceInitialized = true;
    _experience =
        LearningExperienceScope.controllerOf(context)?.experience ??
        LearningExperience.standard;
    _language =
        LanguageScope.controllerOf(context)?.language ?? AppLanguage.english;
  }

  void _chooseLanguage(AppLanguage language) {
    setState(() {
      _language = language;
      _errorMessage = null;
    });
    LanguageScope.controllerOf(context)?.previewSignupChoice(language);
  }

  /// The choice applies at once, so the rest of sign-up already looks the
  /// way the learner asked for.
  void _chooseExperience(LearningExperience experience) {
    setState(() {
      _experience = experience;
      _errorMessage = null;
    });
    LearningExperienceScope.controllerOf(context)
        ?.previewSignupChoice(experience);
  }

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
            ? 'Username is available.'
            : 'That username is taken on this phone. Try another.';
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
    if (!_privacyAcknowledged) {
      setState(
        () => _errorMessage =
            'Confirm that you have read the Privacy Notice to continue.',
      );
      return;
    }

    _availabilityTimer?.cancel();
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    // Captured now: the screen is replaced as soon as the account signs in.
    final experience = LearningExperienceScope.controllerOf(context);
    final language = LanguageScope.controllerOf(context);
    const privacyNotice = PrivacyNoticeStore();
    var created = false;
    try {
      final username = _usernameController.text.trim();
      final available = await _gateway.isUsernameAvailable(username);
      if (!mounted) return;
      if (!available) {
        experience?.cancelSignup();
        language?.cancelSignup();
        privacyNotice.cancelSignup();
        setState(() {
          _usernameAvailable = false;
          _usernameMessage =
              'That username is taken on this phone. Try another.';
          _errorMessage = 'Choose a different username.';
        });
        return;
      }
      setState(() {
        _usernameAvailable = true;
        _usernameMessage = 'Username is available.';
      });
      // Tied to the sign-up email, so only the account created here can
      // receive these choices.
      final signupEmail = _emailController.text.trim();
      experience?.beginSignup(_experience, email: signupEmail);
      language?.beginSignup(_language, email: signupEmail);
      // The new account will not be asked to acknowledge the same notice
      // again after it signs in (see PrivacyNoticeGate).
      privacyNotice.beginSignup(signupEmail);
      await _gateway.register(
        fullName: _fullNameController.text.trim(),
        username: username,
        email: _emailController.text.trim(),
        password: _passwordController.text,
        // The learning preference is no longer asked; new accounts keep the
        // column's default, so existing data and backups are unchanged.
        learningPreference: 'both',
      );
      created = true;
      await experience?.finishSignup();
      await language?.finishSignup();
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (!created) {
        experience?.cancelSignup();
        language?.cancelSignup();
        privacyNotice.cancelSignup();
      }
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
            Flexible(child: Text('LearnLite', overflow: TextOverflow.ellipsis)),
          ],
        ),
        backgroundColor: AppColors.darkBackground,
        foregroundColor: AppColors.gold,
        titleTextStyle: Theme.of(context).textTheme.titleLarge
            ?.copyWith(color: AppColors.gold),
        leading: IconButton(
          tooltip: context.tr('Back to login'),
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
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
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
                            _easy
                                ? _strings.createAccountTitleEasy
                                : _strings.createAccountTitle,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                        const SizedBox(height: 6),
                        AuthReveal(
                          index: 1,
                          child: Text(
                            _easy
                                ? _strings.createAccountSubtitleEasy
                                : context.tr(
                                    'Set up your learner profile to get started.',
                                  ),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: AppColors.inkSoft),
                          ),
                        ),
                        const SizedBox(height: 24),
                        AuthReveal(
                          index: 2,
                          offset: 20,
                          child: LearnLiteCard(
                            child: Form(
                              key: _formKey,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (LanguageScope.controllerOf(context) !=
                                      null) ...[
                                    const SectionHeader(
                                      title: 'App language',
                                      subtitle:
                                          'Choose the language for buttons and '
                                          'messages. Lessons and Subanen words '
                                          'stay the same.',
                                    ),
                                    const SizedBox(height: 12),
                                    LanguageSelector(
                                      key: const ValueKey(
                                        'registration-language',
                                      ),
                                      value: _language,
                                      onChanged: _isSubmitting
                                          ? null
                                          : _chooseLanguage,
                                    ),
                                    const SizedBox(height: 22),
                                  ],
                                  SectionHeader(
                                    title: _strings.sectionTitle,
                                    subtitle: _strings.sectionDescription,
                                  ),
                                  const SizedBox(height: 12),
                                  LearningExperienceSelector(
                                    key: const ValueKey(
                                      'registration-learning-experience',
                                    ),
                                    value: _experience,
                                    onChanged: _isSubmitting
                                        ? null
                                        : _chooseExperience,
                                  ),
                                  const SizedBox(height: 22),
                                  AuthFieldFocus(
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
                                      textInputAction: TextInputAction.next,
                                      autofillHints: const [AutofillHints.name],
                                      validator: (value) =>
                                          value == null || value.trim().isEmpty
                                          ? context.tr('Enter your full name.')
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  AuthFieldFocus(
                                    child: LearnLiteTextField(
                                      key: const ValueKey('registration-email'),
                                      controller: _emailController,
                                      label: 'Email',
                                      hint: 'Enter your email address',
                                      prefixIcon: Icons.email_outlined,
                                      keyboardType: TextInputType.emailAddress,
                                      textInputAction: TextInputAction.next,
                                      autocorrect: false,
                                      autofillHints: const [
                                        AutofillHints.email,
                                      ],
                                      validator: _validateEmail,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  AuthFieldFocus(
                                    child: LearnLiteTextField(
                                      key: const ValueKey(
                                        'registration-username',
                                      ),
                                      controller: _usernameController,
                                      label: 'Username',
                                      hint: 'Choose a username',
                                      helperText: _usernameHelpText,
                                      prefixIcon: Icons.alternate_email,
                                      textInputAction: TextInputAction.next,
                                      autocorrect: false,
                                      autofillHints: const [
                                        AutofillHints.newUsername,
                                      ],
                                      maxLength: 30,
                                      // Spaces and symbols are refused as typed, so
                                      // the rule never has to be learned by error.
                                      inputFormatters: [
                                        FilteringTextInputFormatter.allow(
                                          RegExp(r'[A-Za-z0-9_]'),
                                        ),
                                      ],
                                      onChanged: _usernameChanged,
                                      validator: (value) {
                                        if (value == null ||
                                            value.trim().isEmpty) {
                                          return context.tr(
                                            'Choose a username.',
                                          );
                                        }
                                        if (!_validUsername(value.trim())) {
                                          return context.tr(
                                            'Use 3–30 letters, numbers, or underscores.',
                                          );
                                        }
                                        return null;
                                      },
                                      suffixIcon: _availabilityIcon,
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
                                              context.tr(_usernameMessage!),
                                              style: TextStyle(
                                                color:
                                                    _usernameAvailable == false
                                                    ? AppColors.danger
                                                    : _usernameAvailable == true
                                                    ? AppColors.success
                                                    : AppColors.gray,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                  ),
                                  const SizedBox(height: 14),
                                  AuthFieldFocus(
                                    child: LearnLiteTextField(
                                      key: const ValueKey(
                                        'registration-password',
                                      ),
                                      controller: _passwordController,
                                      label: 'Password',
                                      hint: 'Create a password',
                                      prefixIcon: Icons.lock_outline,
                                      obscureText: _obscurePassword,
                                      textInputAction: TextInputAction.next,
                                      autofillHints: const [
                                        AutofillHints.newPassword,
                                      ],
                                      suffixIcon: IconButton(
                                        key: const ValueKey(
                                          'toggle-registration-password-visibility',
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
                                      validator: _validatePassword,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  AuthFieldFocus(
                                    child: LearnLiteTextField(
                                      key: const ValueKey(
                                        'registration-confirm-password',
                                      ),
                                      controller: _confirmPasswordController,
                                      label: 'Confirm Password',
                                      hint: 'Re-enter your password',
                                      prefixIcon: Icons.lock_reset_outlined,
                                      obscureText: _obscureConfirmPassword,
                                      textInputAction: TextInputAction.done,
                                      suffixIcon: IconButton(
                                        key: const ValueKey(
                                          'toggle-confirm-password-visibility',
                                        ),
                                        tooltip: context.tr(
                                          _obscureConfirmPassword
                                              ? 'Show password'
                                              : 'Hide password',
                                        ),
                                        onPressed: () => setState(
                                          () => _obscureConfirmPassword =
                                              !_obscureConfirmPassword,
                                        ),
                                        icon: PasswordVisibilityIcon(
                                          obscured: _obscureConfirmPassword,
                                        ),
                                      ),
                                      validator: (value) {
                                        if (value == null || value.isEmpty) {
                                          return context.tr(
                                            'Confirm your password.',
                                          );
                                        }
                                        if (value != _passwordController.text) {
                                          return context.tr(
                                            'Passwords do not match.',
                                          );
                                        }
                                        return null;
                                      },
                                    ),
                                  ),
                                  ListenableBuilder(
                                    listenable: _passwords,
                                    builder: (context, _) => AuthMessageSlot(
                                      child: _passwordsMatch
                                          ? const _PasswordsMatchNote(
                                              key: ValueKey('passwords-match'),
                                            )
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(height: 22),
                                  const PrivacySummary(),
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: TextButton.icon(
                                      key: const ValueKey(
                                        'registration-read-privacy-policy',
                                      ),
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppColors.primary,
                                        minimumSize: const Size(48, 48),
                                      ),
                                      onPressed: () =>
                                          openPrivacyPolicy(context),
                                      icon: const Icon(
                                        Icons.description_outlined,
                                        size: 20,
                                      ),
                                      label: const TrText(
                                        'Read the Privacy Policy',
                                        style: TextStyle(
                                          decoration: TextDecoration.underline,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  // One control for screen readers: the
                                  // sentence is the checkbox's label, and
                                  // tapping it toggles the box.
                                  MergeSemantics(
                                    child: InkWell(
                                      key: const ValueKey(
                                        'registration-privacy-acknowledgment',
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: _isSubmitting
                                          ? null
                                          : () => setState(() {
                                              _privacyAcknowledged =
                                                  !_privacyAcknowledged;
                                              _errorMessage = null;
                                            }),
                                      child: Row(
                                        children: [
                                          Checkbox(
                                            value: _privacyAcknowledged,
                                            onChanged: _isSubmitting
                                                ? null
                                                : (value) => setState(() {
                                                    _privacyAcknowledged =
                                                        value ?? false;
                                                    _errorMessage = null;
                                                  }),
                                            activeColor: AppColors.primary,
                                          ),
                                          const Expanded(
                                            child: Padding(
                                              padding: EdgeInsets.symmetric(
                                                vertical: 12,
                                              ),
                                              child: TrText(
                                                'I acknowledge that I have read the LearnLite Privacy Notice.',
                                                style: TextStyle(fontSize: 13),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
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
                                                context.tr(_errorMessage!),
                                                style: const TextStyle(
                                                  color: AppColors.danger,
                                                ),
                                              ),
                                            ),
                                          ),
                                  ),
                                  const SizedBox(height: 12),
                                  LearnLiteButton(
                                    label: _easy
                                        ? _strings.createAccountButtonEasy
                                        : 'Create Account',
                                    icon: Icons.person_add_alt_1,
                                    isLoading: _isSubmitting,
                                    onPressed: _isSubmitting ? null : _submit,
                                  ),
                                  const SizedBox(height: 14),
                                  TextButton(
                                    onPressed: _isSubmitting
                                        ? null
                                        : _returnToLogin,
                                    child: const TrText(
                                      'Already have an account? Login',
                                    ),
                                  ),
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

  /// Display only: the confirm field's validator still decides on submit.
  bool get _passwordsMatch =>
      _confirmPasswordController.text.isNotEmpty &&
      _confirmPasswordController.text == _passwordController.text;

  ExperienceStrings get _strings => ExperienceStrings.of(context);

  /// Follows the app-wide experience (also changed by the cards above).
  bool get _easy => LearningExperienceScope.isEasy(context);

  String get _usernameHelpText {
    if (_checkingUsername) return 'Checking username…';
    return '3–30 letters, numbers, or underscores. You can log in with it '
        'on this phone, or with your email anywhere.';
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
      color: _usernameAvailable! ? AppColors.success : AppColors.danger,
    );
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return context.tr('Create a password.');
    if (value.length < 10 ||
        !RegExp(r'[a-z]').hasMatch(value) ||
        !RegExp(r'[A-Z]').hasMatch(value) ||
        !RegExp(r'\d').hasMatch(value)) {
      return context.tr(
        'Use 10+ characters with uppercase, lowercase, and a number.',
      );
    }
    return null;
  }

  String? _validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) {
      return context.tr('Enter your email address.');
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim())) {
      return context.tr('Enter a valid email address.');
    }
    return null;
  }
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
        // Flexible: a longer translation wraps instead of overflowing.
        Flexible(
          child: TrText(
            'Passwords match',
            style: TextStyle(color: AppColors.success, fontSize: 12),
          ),
        ),
      ],
    ),
  );
}
