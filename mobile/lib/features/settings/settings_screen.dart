import 'package:flutter/material.dart';

import '../../core/auth/account_role.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/learning_experience/experience_strings.dart';
import '../../core/learning_experience/learning_experience.dart';
import '../../core/privacy_notice.dart';
import '../../core/server_security_reports.dart';
import '../../core/user_message.dart';
import '../../widgets/decorative_border.dart';
import '../privacy/privacy_notice_screen.dart';
import 'security_report_screen.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/language_selector.dart';
import '../../widgets/learning_experience_selector.dart';
import '../../widgets/section_header.dart';
import '../auth/auth_gateway.dart';
import '../content/content_gateway.dart';
import '../../core/localization/app_language.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    required this.gateway,
    required this.profile,
    this.accountEmail,
    this.onSignOut,
    this.onManageDownloads,
    super.key,
  });

  final AuthGateway gateway;
  final LearnerProfile profile;
  final String? accountEmail;
  final Future<void> Function()? onSignOut;
  final VoidCallback? onManageDownloads;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late Future<_StorageSummary?> _storageFuture;
  bool _isSendingReset = false;
  bool _isSigningOut = false;

  /// Switches Standard / Easy Mode for this account. Only the interface
  /// changes: account, learner ID and every learning record stay as they
  /// are, and the learner stays signed in.
  Future<void> _changeExperience(LearningExperience experience) async {
    final controller = LearningExperienceScope.controllerOf(context);
    if (controller == null || controller.experience == experience) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final message = ExperienceStrings.of(context).updatedConfirmation;
    await controller.setExperience(experience);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Switches the interface language for this account. Applied at once
  /// everywhere; the learner stays signed in, and the Learning Experience,
  /// progress and every learning record stay as they are.
  Future<void> _changeLanguage(AppLanguage language) async {
    final controller = LanguageScope.controllerOf(context);
    if (controller == null || controller.language == language) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // Confirmed in the language just chosen.
    final message = AppTranslator(language)('Your language has been updated.');
    await controller.setLanguage(language);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void initState() {
    super.initState();
    _storageFuture = _loadStorage();
  }

  Future<_StorageSummary?> _loadStorage() async {
    final gateway = widget.gateway;
    if (gateway is! DictionaryGateway) return null;
    final dictionaryGateway = gateway as DictionaryGateway;
    final packs = await dictionaryGateway.downloadedContentPacks();
    final bytes = await dictionaryGateway.offlineStorageBytes();
    return _StorageSummary(downloadedPacks: packs.length, bytes: bytes);
  }

  Future<void> _sendPasswordReset() async {
    final email = widget.accountEmail?.trim();
    if (email == null || email.isEmpty || _isSendingReset) return;
    setState(() => _isSendingReset = true);
    try {
      await widget.gateway.sendPasswordResetEmail(email);
      if (mounted) {
        _showMessage(
          context.tr(
            'If an account matches that email, a password reset link is on its way.',
          ),
        );
      }
    } on AuthFailure catch (error) {
      if (mounted) _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _isSendingReset = false);
    }
  }

  Future<void> _changePassword() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _ChangePasswordDialog(gateway: widget.gateway),
    );
    if (changed == true && mounted) {
      _showMessage(context.tr('Your password has been updated.'));
    }
  }

  Future<void> _deleteAccount() async {
    final deleted = await showDialog<bool>(
      context: context,
      builder: (_) => _DeleteAccountDialog(gateway: widget.gateway),
    );
    if (deleted != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final signOut = widget.onSignOut;
    // The account is gone; leave Settings for the login screen.
    if (signOut != null) {
      try {
        await signOut();
      } on AuthFailure catch (_) {}
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: TrText('Your account has been deleted.')),
      );
  }

  Future<void> _signOut() async {
    final signOut = widget.onSignOut;
    if (signOut == null || _isSigningOut) return;
    // Logging back in needs Internet, so a stray tap offline would lock the
    // learner out of lessons they already have.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const TrText('Sign out?'),
        content: const TrText(
          'Your progress stays saved. You will need Internet to log in again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const TrText('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('settings-sign-out-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const TrText('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _isSigningOut = true);
    try {
      await signOut();
    } on AuthFailure catch (error) {
      if (mounted) _showMessage(error.message);
    } finally {
      if (mounted) setState(() => _isSigningOut = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: TrText(message)));
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String? get _reportsUid => switch (widget.gateway) {
    final SecurityReportsProvider provider => provider.securityReportsUid,
    _ => null,
  };

  Future<void> _openSecurityReport() async {
    final gateway = widget.gateway;
    final uid = _reportsUid;
    if (gateway is! SecurityReportsProvider || uid == null) return;
    final reports = (gateway as SecurityReportsProvider).securityReports;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: const TrText('Report a security problem'),
            bottom: weaveAppBarBottom,
          ),
          body: SafeArea(
            child: SecurityReportScreen(reports: reports, uid: uid),
          ),
        ),
      ),
    );
  }

  Future<void> _openPrivacyNotice() async {
    final gateway = widget.gateway;
    final store = gateway is PrivacyNoticeProvider
        ? (gateway as PrivacyNoticeProvider).privacyNotice
        : const PrivacyNoticeStore();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: const TrText('Privacy and security'),
            bottom: weaveAppBarBottom,
          ),
          body: SafeArea(
            child: PrivacyNoticeScreen(uid: _reportsUid, store: store),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
    children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeader(title: 'Settings & account'),
              const SizedBox(height: 16),
              LearnLiteCard(
                padding: const EdgeInsets.all(AppSpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _AccountDetail(
                          label: 'Name',
                          value: widget.profile.fullName,
                        ),
                        _AccountDetail(
                          label: 'Username',
                          value: widget.profile.username,
                        ),
                        _AccountDetail(
                          label: 'Email',
                          value:
                              widget.accountEmail ??
                              context.tr('Not available'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              if (LanguageScope.controllerOf(context) != null) ...[
                const SectionHeader(
                  title: 'App language',
                  subtitle:
                      'Choose the language for buttons and messages. Lessons '
                      'and Subanen words stay the same.',
                ),
                const SizedBox(height: 12),
                LanguageSelector(
                  key: const ValueKey('settings-language'),
                  value: LanguageScope.of(context),
                  onChanged: _changeLanguage,
                ),
                const SizedBox(height: 22),
              ],
              if (LearningExperienceScope.controllerOf(context) != null) ...[
                SectionHeader(
                  title: ExperienceStrings.of(context).settingsTitle,
                  subtitle: ExperienceStrings.of(context).settingsDescription,
                ),
                const SizedBox(height: 12),
                LearningExperienceSelector(
                  key: const ValueKey('settings-learning-experience'),
                  value: LearningExperienceScope.of(context),
                  onChanged: _changeExperience,
                ),
                const SizedBox(height: 22),
              ],
              const SectionHeader(title: 'Security'),
              const SizedBox(height: 12),
              LearnLiteCard(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    _SettingsRow(
                      key: const ValueKey('settings-change-password'),
                      icon: Icons.lock_outline_rounded,
                      label: 'Change password',
                      onTap: _changePassword,
                    ),
                    const Divider(indent: 70),
                    _SettingsRow(
                      key: const ValueKey('settings-password-reset'),
                      icon: Icons.lock_reset_rounded,
                      tone: IconBadgeTone.gold,
                      label: 'Send password reset email',
                      busy: _isSendingReset,
                      onTap: widget.accountEmail == null || _isSendingReset
                          ? null
                          : _sendPasswordReset,
                    ),
                    if (_reportsUid != null) ...[
                      const Divider(indent: 70),
                      _SettingsRow(
                        key: const ValueKey('settings-security-report'),
                        icon: Icons.report_gmailerrorred_rounded,
                        tone: IconBadgeTone.gold,
                        label: 'Report a security problem',
                        onTap: _openSecurityReport,
                      ),
                    ],
                    const Divider(indent: 70),
                    _SettingsRow(
                      key: const ValueKey('settings-privacy-notice'),
                      icon: Icons.privacy_tip_outlined,
                      label: 'Privacy and security notice',
                      onTap: _openPrivacyNotice,
                    ),
                    if (widget.accountEmail != null) ...[
                      const Divider(indent: 70),
                      _SettingsRow(
                        key: const ValueKey('settings-delete-account'),
                        icon: Icons.person_remove_outlined,
                        destructive: true,
                        label: 'Delete account',
                        onTap: _deleteAccount,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const SectionHeader(title: 'Offline learning'),
              const SizedBox(height: 12),
              LearnLiteCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TrText(
                      'Lessons, vocabulary, and learning progress are kept on '
                      'this device. Signing out does not erase saved learning '
                      'records.',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 14),
                    FutureBuilder<_StorageSummary?>(
                      future: _storageFuture,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          // A quick local read: a text-sized skeleton that
                          // stays invisible unless the read is slow.
                          return const Skeleton(
                            label: 'Loading storage',
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SkeletonLine(fraction: 0.6),
                                SizedBox(height: 8),
                                SkeletonLine(fraction: 0.4),
                              ],
                            ),
                          );
                        }
                        if (snapshot.hasError) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TrText(
                                userMessage(
                                  snapshot.error,
                                  fallback: 'Downloaded storage could not be loaded right now.',
                                ),
                                style: const TextStyle(color: AppColors.danger),
                              ),
                              TextButton(
                                onPressed: () => setState(() {
                                  _storageFuture = _loadStorage();
                                }),
                                child: const TrText('Try again'),
                              ),
                            ],
                          );
                        }
                        final storage = snapshot.data;
                        if (storage == null) {
                          return const EmptyState(
                            icon: Icons.storage_outlined,
                            title: 'Storage information unavailable',
                            message:
                                'Local content services are not configured.',
                          );
                        }
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.creamSecondary.withValues(
                              alpha: 0.6,
                            ),
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.storage_rounded,
                                size: 18,
                                color: AppColors.inkSoft,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${context.tr('{count} downloaded packs', {'count': storage.downloadedPacks})} · '
                                  '${_formatSize(storage.bytes)}',
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    if (widget.onManageDownloads != null) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: widget.onManageDownloads,
                          icon: const Icon(Icons.download_for_offline_outlined),
                          label: const TrText('Manage offline content'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              ValueListenableBuilder<String?>(
                valueListenable: AdminAccess.roleCheckUnavailable,
                builder: (context, reason, _) {
                  if (reason == null) return const SizedBox.shrink();
                  return Container(
                    key: const ValueKey('settings-role-check-unavailable'),
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 24),
                    padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
                    decoration: BoxDecoration(
                      color: AppColors.creamSecondary.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: AppColors.inkSoft,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.tr(
                              'Account role not checked: {reason} Lessons '
                              'still work offline.',
                              {'reason': context.tr(reason)},
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        IconButton(
                          tooltip: context.tr('Dismiss'),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () =>
                              AdminAccess.roleCheckUnavailable.value = null,
                        ),
                      ],
                    ),
                  );
                },
              ),
              ValueListenableBuilder<AdminAccessProblem?>(
                valueListenable: AdminAccess.adminAccessProblem,
                builder: (context, problem, _) {
                  if (problem == null) return const SizedBox.shrink();
                  final retry = AdminAccess.retryAdminAccess;
                  final text = problem.openingDashboard
                      ? context.tr(
                          'The admin dashboard could not be opened: {reason}',
                          {'reason': context.tr(problem.message)},
                        )
                      : context.tr(
                          'Account role not checked: {reason} Lessons '
                          'still work offline.',
                          {'reason': context.tr(problem.message)},
                        );
                  return Container(
                    key: const ValueKey('settings-admin-access-problem'),
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 24),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.creamSecondary.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.info_outline_rounded,
                              size: 18,
                              color: AppColors.inkSoft,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                text,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                        if (retry != null)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              key: const ValueKey(
                                'settings-admin-access-retry',
                              ),
                              onPressed: () {
                                Navigator.of(context)
                                    .popUntil((route) => route.isFirst);
                                retry();
                              },
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const TrText('Check again'),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              ValueListenableBuilder<AccountRole?>(
                valueListenable: AdminAccess.role,
                builder: (context, role, _) {
                  final open = AdminAccess.openDashboard;
                  if (role == null || !role.isAdmin || open == null) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('settings-open-admin'),
                      onPressed: () {
                        Navigator.of(context)
                            .popUntil((route) => route.isFirst);
                        open();
                      },
                      icon: const Icon(Icons.admin_panel_settings_outlined),
                      label: Text(
                        context.tr('Open admin dashboard ({role})', {
                          'role': role.label,
                        }),
                      ),
                    ),
                  );
                },
              ),
              if (widget.onSignOut != null) ...[
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  key: const ValueKey('settings-sign-out'),
                  onPressed: _isSigningOut ? null : _signOut,
                  icon: _isSigningOut
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.logout_rounded),
                  label: const TrText('Sign out'),
                ),
              ],
            ],
          ),
        ),
      ),
    ],
  );
}

class _AccountDetail extends StatelessWidget {
  const _AccountDetail({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpace.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TrText(
          label,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: AppColors.inkSoft),
        ),
        const SizedBox(height: 2),
        SelectableText(value, style: Theme.of(context).textTheme.bodyLarge),
      ],
    ),
  );
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.tone = IconBadgeTone.red,
    this.busy = false,
    this.destructive = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final IconBadgeTone tone;
  final bool busy;
  final bool destructive;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.lg,
        vertical: AppSpace.md + 2,
      ),
      child: Row(
        children: [
          Icon(
            icon,
            color: destructive
                ? AppColors.danger
                : tone == IconBadgeTone.gold
                ? AppColors.goldDeep
                : AppColors.primary,
          ),
          const SizedBox(width: AppSpace.lg),
          Expanded(
            child: TrText(
              label,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: onTap == null && !busy
                    ? AppColors.gray
                    : destructive
                    ? AppColors.danger
                    : null,
              ),
            ),
          ),
          if (busy)
            const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            const Icon(Icons.chevron_right_rounded, color: AppColors.gray),
        ],
      ),
    ),
  );
}

class _StorageSummary {
  const _StorageSummary({required this.downloadedPacks, required this.bytes});

  final int downloadedPacks;
  final int bytes;
}

/// Asks twice before deleting: a checkbox that the learner understands it
/// cannot be undone, then the current password.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog({required this.gateway});

  final AuthGateway gateway;

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  bool _understood = false;
  bool _isDeleting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (!_understood || !_formKey.currentState!.validate()) return;
    setState(() {
      _isDeleting = true;
      _errorMessage = null;
    });
    try {
      await widget.gateway.deleteAccount(currentPassword: _password.text);
      if (mounted) Navigator.of(context).pop(true);
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const TrText('Delete account?'),
    content: SingleChildScrollView(
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TrText(
              'This permanently deletes your LearnLite account and removes '
              'its progress, quiz results, avatar and history from this phone. '
              'It cannot be undone. Lessons and the dictionary stay. '
              'You need internet for this.',
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('delete-account-understood'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _understood,
              onChanged: _isDeleting
                  ? null
                  : (value) => setState(() => _understood = value ?? false),
              title: const TrText('I understand this cannot be undone.'),
            ),
            const SizedBox(height: 4),
            TextFormField(
              key: const ValueKey('delete-account-password'),
              controller: _password,
              obscureText: true,
              enabled: !_isDeleting,
              decoration: InputDecoration(
                labelText: context.tr('Current password'),
                prefixIcon: const Icon(Icons.lock_outline_rounded),
              ),
              validator: (value) => value == null || value.isEmpty
                  ? context.tr('Enter your current password.')
                  : null,
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              TrText(
                _errorMessage!,
                key: const ValueKey('delete-account-error'),
                style: const TextStyle(color: AppColors.primary),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _isDeleting ? null : () => Navigator.of(context).pop(false),
        child: const TrText('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('delete-account-confirm'),
        style: FilledButton.styleFrom(backgroundColor: AppColors.redDark),
        onPressed: _isDeleting || !_understood ? null : _delete,
        child: _isDeleting
            ? SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: context.tr('Deleting account'),
                ),
              )
            : const TrText('Delete account'),
      ),
    ],
  );
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({required this.gateway});

  final AuthGateway gateway;

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _currentPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void dispose() {
    _currentPassword.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  String? _validateNewPassword(String? value) {
    if (value == null || value.isEmpty) {
      return context.tr('Enter a new password.');
    }
    if (value.length < 10 ||
        !RegExp(r'[a-z]').hasMatch(value) ||
        !RegExp(r'[A-Z]').hasMatch(value) ||
        !RegExp(r'\d').hasMatch(value)) {
      return context.tr(
        'Use 10+ characters with uppercase, lowercase, and a number.',
      );
    }
    if (value == _currentPassword.text) {
      return context.tr('Choose a password different from your current one.');
    }
    return null;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await widget.gateway.changePassword(
        currentPassword: _currentPassword.text,
        newPassword: _newPassword.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const TrText('Change password'),
    content: SingleChildScrollView(
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('current-password'),
              controller: _currentPassword,
              obscureText: true,
              decoration: InputDecoration(
                labelText: context.tr('Current password'),
                prefixIcon: const Icon(Icons.lock_outline_rounded),
              ),
              validator: (value) => value == null || value.isEmpty
                  ? context.tr('Enter your current password.')
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('new-password'),
              controller: _newPassword,
              obscureText: true,
              decoration: InputDecoration(
                labelText: context.tr('New password'),
                prefixIcon: const Icon(Icons.password_rounded),
              ),
              validator: _validateNewPassword,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('confirm-new-password'),
              controller: _confirmPassword,
              obscureText: true,
              decoration: InputDecoration(
                labelText: context.tr('Confirm new password'),
                prefixIcon: const Icon(Icons.lock_reset_rounded),
              ),
              validator: (value) => value != _newPassword.text
                  ? context.tr('Passwords do not match.')
                  : null,
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              TrText(
                _errorMessage!,
                style: const TextStyle(color: AppColors.primary),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
        child: const TrText('Cancel'),
      ),
      FilledButton(
        onPressed: _isSaving ? null : _save,
        child: _isSaving
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const TrText('Update password'),
      ),
    ],
  );
}
