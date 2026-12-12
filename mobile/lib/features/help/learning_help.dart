import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/learning_experience/experience_strings.dart';
import '../../core/learning_experience/learning_experience.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/section_header.dart';

/// Opens Help: short, optional how-tos for the main learning actions. It
/// never blocks anything; closing it returns the learner where they were.
Future<void> showLearningHelp(BuildContext context) {
  final strings = ExperienceStrings.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, controller) => ListView(
        key: const ValueKey('learning-help'),
        controller: controller,
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          0,
          AppSpace.lg,
          AppSpace.xl,
        ),
        children: [
          SectionHeader(title: strings.helpTitle, subtitle: strings.helpIntro),
          const SizedBox(height: AppSpace.md),
          for (final guide in strings.guides)
            ExpansionTile(
              key: ValueKey('help-${guide.id}'),
              tilePadding: EdgeInsets.zero,
              title: Text(
                guide.title,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              childrenPadding: const EdgeInsets.only(bottom: AppSpace.md),
              children: [
                for (var i = 0; i < guide.steps.length; i++)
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
                            child: Text(guide.steps[i]),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          const SizedBox(height: AppSpace.lg),
          Text(
            strings.helpChangeExperience,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: AppColors.inkSoft),
          ),
          const SizedBox(height: AppSpace.lg),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(strings.helpClose),
            ),
          ),
        ],
      ),
    ),
  );
}

/// One shortcut on the Easy Mode home screen.
class QuickAction {
  const QuickAction({
    required this.id,
    required this.icon,
    required this.label,
    required this.hint,
    required this.onTap,
  });

  final String id;
  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback onTap;
}

/// Easy Mode's start of Home: a one-time tip pointing at Help, then the
/// main learning areas as large labelled rows. Nothing is hidden: the same
/// places stay in the bottom bar.
class EasyHomeStart extends StatefulWidget {
  const EasyHomeStart({required this.actions, this.onOpenHelp, super.key});

  final List<QuickAction> actions;
  final VoidCallback? onOpenHelp;

  /// Closed for good per account once the learner presses "Got it".
  static const welcomeTipId = 'easy_home_welcome';

  @override
  State<EasyHomeStart> createState() => _EasyHomeStartState();
}

class _EasyHomeStartState extends State<EasyHomeStart> {
  bool _showTip = false;

  @override
  void initState() {
    super.initState();
    _loadTip();
  }

  Future<void> _loadTip() async {
    final controller = LearningExperienceScope.controllerOf(context);
    if (controller == null) return;
    final dismissed = await controller.isTipDismissed(
      EasyHomeStart.welcomeTipId,
    );
    if (mounted && !dismissed) setState(() => _showTip = true);
  }

  void _dismissTip() {
    setState(() => _showTip = false);
    LearningExperienceScope.controllerOf(
      context,
    )?.dismissTip(EasyHomeStart.welcomeTipId);
  }

  @override
  Widget build(BuildContext context) {
    final strings = ExperienceStrings.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_showTip) ...[
          LearnLiteCard(
            key: const ValueKey('easy-welcome-tip'),
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const IconBadge(
                      icon: Icons.help_outline_rounded,
                      tone: IconBadgeTone.gold,
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Text(
                        strings.welcomeTipTitle,
                        style: textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.sm),
                Text(strings.welcomeTipBody, style: textTheme.bodyMedium),
                const SizedBox(height: AppSpace.sm),
                Wrap(
                  spacing: AppSpace.sm,
                  children: [
                    if (widget.onOpenHelp != null)
                      TextButton(
                        onPressed: widget.onOpenHelp,
                        child: Text(strings.helpTitle),
                      ),
                    TextButton(
                      key: const ValueKey('easy-welcome-tip-dismiss'),
                      onPressed: _dismissTip,
                      child: Text(strings.welcomeTipDismiss),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.xl),
        ],
        SectionHeader(title: strings.quickActionsTitle),
        const SizedBox(height: AppSpace.md),
        LearnLiteCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
          child: Column(
            children: [
              for (var i = 0; i < widget.actions.length; i++) ...[
                if (i > 0) const Divider(indent: 76),
                _QuickActionRow(action: widget.actions[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _QuickActionRow extends StatelessWidget {
  const _QuickActionRow({required this.action});

  final QuickAction action;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: '${action.label}. ${action.hint}',
      excludeSemantics: true,
      onTap: action.onTap,
      child: InkWell(
        key: ValueKey('quick-action-${action.id}'),
        onTap: action.onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.lg,
              vertical: AppSpace.md,
            ),
            child: Row(
              children: [
                IconBadge(icon: action.icon, size: 48),
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(action.label, style: textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        action.hint,
                        style: textTheme.bodyMedium?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: AppColors.gray),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
