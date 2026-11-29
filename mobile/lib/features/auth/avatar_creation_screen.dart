import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/responsive_layout.dart';
import '../../core/avatar_design.dart';
import '../../core/progress_backup_sync.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_text_field.dart';
import '../../widgets/learner_avatar.dart';
import '../profile/avatar_builder.dart';
import 'auth_gateway.dart';

/// Profile setup and editing.
///
/// Two states: a **preview** of the saved character with the name fields,
/// and an **editor** where the character stays pinned at the top and updates
/// with every change while the controls scroll underneath. Editor changes are
/// a draft: Cancel (or system Back) restores the saved look, Save Character
/// stores it.
class AvatarCreationScreen extends StatefulWidget {
  const AvatarCreationScreen({
    required this.profile,
    required this.authGateway,
    required this.onSaved,
    this.onCharacterSaved,
    this.onSignOut,
    this.startEditing = false,
    this.onRetryRestore,
    super.key,
  });

  final LearnerProfile profile;
  final AuthGateway authGateway;

  /// Called by the main button (Start Learning / Save Changes).
  final ValueChanged<LearnerProfile> onSaved;

  /// Called after Save Character in the editor; the screen stays open.
  final ValueChanged<LearnerProfile>? onCharacterSaved;
  final Future<void> Function()? onSignOut;

  /// Opens straight into the editor (from the profile's Edit Character).
  final bool startEditing;

  /// Tries again to load a returning learner's backup from the classroom
  /// server. Offered only while the backup could not be reached.
  final VoidCallback? onRetryRestore;

  @override
  State<AvatarCreationScreen> createState() => _AvatarCreationScreenState();
}

class _AvatarCreationScreenState extends State<AvatarCreationScreen> {
  late final TextEditingController _fullNameController;
  late final TextEditingController _nicknameController;

  /// The character as last saved (or as loaded).
  late AvatarDesign _savedDesign;

  /// The character being edited; equals [_savedDesign] outside the editor.
  late AvatarDesign _draft;
  late bool _editing;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _savedDesign =
        AvatarDesign.tryParse(widget.profile.avatarId) ?? const AvatarDesign();
    _draft = _savedDesign;
    _editing = widget.startEditing;
    _fullNameController = TextEditingController(text: widget.profile.fullName);
    _nicknameController = TextEditingController(
      text: widget.profile.nickname ?? '',
    );
  }

  @override
  void dispose() {
    _fullNameController.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  String get _displayName {
    final nickname = _nicknameController.text.trim();
    return nickname.isEmpty ? _fullNameController.text.trim() : nickname;
  }

  void _startEditing() => setState(() {
    _draft = _savedDesign;
    _editing = true;
    _errorMessage = null;
  });

  void _cancelEditing() => setState(() {
    _draft = _savedDesign;
    _editing = false;
    _errorMessage = null;
  });

  /// Saves the names and [_draft]. [finishSetup] marks the profile complete
  /// and hands it to [AvatarCreationScreen.onSaved]; otherwise the editor
  /// closes and the screen stays.
  Future<void> _save({required bool finishSetup}) async {
    final fullName = _fullNameController.text.trim();
    if (fullName.isEmpty || fullName.length > 80) {
      setState(() {
        _errorMessage = 'Name must be between 1 and 80 characters.';
      });
      return;
    }
    if (_nicknameController.text.trim().length > 40) {
      setState(() {
        _errorMessage = 'Nickname must be 40 characters or fewer.';
      });
      return;
    }
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final design = _draft;
      final updated = LearnerProfile(
        username: widget.profile.username,
        fullName: fullName,
        nickname: _nicknameController.text.trim().isEmpty
            ? null
            : _nicknameController.text.trim(),
        avatarId: design.encode(),
        outfitColor: design.outfitHex,
        avatarCompleted: finishSetup || widget.profile.avatarCompleted,
        userLevel: widget.profile.userLevel,
        xp: widget.profile.xp,
        streak: widget.profile.streak,
        completedLessons: widget.profile.completedLessons,
      );
      final saved = await widget.authGateway.updateAvatarProfile(updated);
      if (finishSetup) {
        widget.onSaved(saved);
        return;
      }
      if (!mounted) return;
      setState(() {
        _savedDesign = design;
        _draft = design;
        _editing = false;
      });
      widget.onCharacterSaved?.call(saved);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Character saved.')));
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.onSignOut?.call();
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    }
  }

  /// Shown when a saved backup may exist but the classroom server could not
  /// be reached: a returning learner on a fresh install should not set up
  /// a new avatar without knowing their old one may still load.
  Widget? _restoreNotice() {
    final retry = widget.onRetryRestore;
    final gateway = widget.authGateway;
    if (retry == null || gateway is! ProgressBackupProvider) return null;
    return ValueListenableBuilder<BackupSyncStatus>(
      valueListenable: (gateway as ProgressBackupProvider).backupSync.status,
      builder: (context, status, _) {
        final syncing = status.state == BackupSyncState.syncing;
        if (status.state != BackupSyncState.notSynced && !syncing) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 14),
          child: LearnLiteCard(
            key: const ValueKey('backup-restore-notice'),
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.cloud_off_outlined, color: AppColors.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Used LearnLite before?',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Your saved avatar and progress have not loaded yet '
                        'because the classroom server could not be reached. '
                        'Join the school network and tap Try again. '
                        'If you continue now, nothing is lost: your progress '
                        'is combined when it syncs.',
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: syncing ? null : retry,
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(syncing ? 'Trying…' : 'Try again'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back inside the editor discards the draft instead of leaving.
      canPop: !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _editing) _cancelEditing();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_editing ? 'Edit Character' : 'Personalize your profile'),
          bottom: weaveAppBarBottom,
          actions: [
            if (widget.onSignOut != null && !_editing)
              IconButton(
                tooltip: 'Sign out',
                onPressed: _signOut,
                icon: const Icon(Icons.logout),
              ),
          ],
        ),
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: MediaQuery.maybeDisableAnimationsOf(context) ?? false
                ? Duration.zero
                : const Duration(milliseconds: 200),
            child: _editing ? _buildEditor(context) : _buildPreview(context),
          ),
        ),
      ),
    );
  }

  Widget _errorText() => Semantics(
    liveRegion: true,
    child: Text(
      _errorMessage!,
      style: const TextStyle(color: AppColors.primary),
    ),
  );

  Widget _buildPreview(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(
      key: const ValueKey('avatar-preview-mode'),
      builder: (context, constraints) {
        final padding = ResponsiveLayout.horizontalPadding(
          constraints.maxWidth,
        );
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(padding, 16, padding, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Create Your Avatar', style: textTheme.headlineMedium),
                  const SizedBox(height: 6),
                  Text(
                    'Make your learning space your own.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: AppColors.gray,
                    ),
                  ),
                  ?_restoreNotice(),
                  const SizedBox(height: 18),
                  LearnLiteCard(
                    backgroundColor: AppColors.charcoal,
                    padding: EdgeInsets.zero,
                    elevated: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const DecorativeBorder(height: 8),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                          child: Column(
                            children: [
                              LearnerAvatar(
                                key: const ValueKey('avatar-preview'),
                                design: _draft,
                                size: 156,
                                borderColor: AppColors.gold,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                key: const ValueKey('profile-preview-name'),
                                _displayName,
                                textAlign: TextAlign.center,
                                style: textTheme.titleLarge?.copyWith(
                                  color: AppColors.white,
                                ),
                              ),
                              const SizedBox(height: 16),
                              SizedBox(
                                width: 220,
                                child: FilledButton.icon(
                                  key: const ValueKey('edit-character'),
                                  onPressed: _isSaving ? null : _startEditing,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.gold,
                                    foregroundColor: AppColors.ink,
                                    minimumSize: const Size.fromHeight(48),
                                  ),
                                  icon: const Icon(Icons.brush_rounded),
                                  label: const Text('Edit Character'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  LearnLiteCard(
                    child: Column(
                      children: [
                        LearnLiteTextField(
                          key: const ValueKey('profile-full-name'),
                          controller: _fullNameController,
                          label: 'Full name',
                          hint: 'Enter your name',
                          prefixIcon: Icons.person_outline,
                          textCapitalization: TextCapitalization.words,
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 14),
                        LearnLiteTextField(
                          key: const ValueKey('profile-nickname'),
                          controller: _nicknameController,
                          label: 'Nickname (optional)',
                          hint: 'Choose a nickname',
                          prefixIcon: Icons.badge_outlined,
                          textCapitalization: TextCapitalization.words,
                          onChanged: (_) => setState(() {}),
                          validator: (value) =>
                              value != null && value.trim().length > 40
                              ? 'Nickname must be 40 characters or fewer.'
                              : null,
                        ),
                      ],
                    ),
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 14),
                    _errorText(),
                  ],
                  const SizedBox(height: 20),
                  LearnLiteButton(
                    label: widget.profile.avatarCompleted
                        ? 'Save Changes'
                        : 'Start Learning',
                    icon: widget.profile.avatarCompleted
                        ? Icons.save_outlined
                        : Icons.arrow_forward,
                    isLoading: _isSaving,
                    onPressed: _isSaving
                        ? null
                        : () => _save(finishSetup: true),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEditor(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final hasChanges = _draft != _savedDesign;
    return LayoutBuilder(
      key: const ValueKey('avatar-edit-mode'),
      builder: (context, constraints) {
        final padding = ResponsiveLayout.horizontalPadding(
          constraints.maxWidth,
        );
        // Shorter phones get a smaller preview so the controls keep room.
        final previewSize = constraints.maxHeight < 640 ? 96.0 : 124.0;
        return Column(
          children: [
            // Pinned live preview: it never scrolls away while editing.
            Material(
              color: AppColors.charcoal,
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(padding, 14, padding, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        LearnerAvatar(
                          key: const ValueKey('avatar-preview'),
                          design: _draft,
                          size: previewSize,
                          borderColor: AppColors.gold,
                        ),
                        const SizedBox(width: 18),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'LIVE PREVIEW',
                                style: textTheme.labelSmall?.copyWith(
                                  color: AppColors.gold,
                                  letterSpacing: 1.4,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _displayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleMedium?.copyWith(
                                  color: AppColors.white,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                hasChanges ? 'Unsaved changes' : 'Saved look',
                                key: const ValueKey('avatar-change-state'),
                                style: textTheme.bodySmall?.copyWith(
                                  color: AppColors.white.withValues(
                                    alpha: 0.65,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const DecorativeBorder(height: 8),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(padding, 16, padding, 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Design your avatar',
                          style: textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Every change shows in the preview above.',
                          style: textTheme.bodySmall?.copyWith(
                            color: AppColors.gray,
                          ),
                        ),
                        const SizedBox(height: 10),
                        AvatarBuilder(
                          design: _draft,
                          onChanged: (design) =>
                              setState(() => _draft = design),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            DecoratedBox(
              decoration: const BoxDecoration(
                color: AppColors.white,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x145A3A1A),
                    blurRadius: 16,
                    offset: Offset(0, -4),
                  ),
                ],
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(padding, 12, padding, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_errorMessage != null) ...[
                      _errorText(),
                      const SizedBox(height: 10),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: LearnLiteButton(
                            key: const ValueKey('cancel-character'),
                            label: 'Cancel',
                            variant: LearnLiteButtonVariant.outlined,
                            onPressed: _isSaving ? null : _cancelEditing,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: LearnLiteButton(
                            key: const ValueKey('save-character'),
                            label: 'Save Character',
                            icon: Icons.check_rounded,
                            isLoading: _isSaving,
                            onPressed: _isSaving
                                ? null
                                : () => _save(finishSetup: false),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
