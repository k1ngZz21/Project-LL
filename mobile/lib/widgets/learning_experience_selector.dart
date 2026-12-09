import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import '../app/app_theme.dart';
import '../core/learning_experience/experience_strings.dart';
import '../core/learning_experience/learning_experience.dart';
import 'icon_badge.dart';

/// The two Learning Experience choices as large cards that behave as one
/// radio group: exactly one is selected, and choosing one clears the other.
///
/// Used on the sign-up screen and in Settings.
class LearningExperienceSelector extends StatelessWidget {
  const LearningExperienceSelector({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final LearningExperience value;

  /// Null disables both cards (for example while an account is created).
  final ValueChanged<LearningExperience>? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = ExperienceStrings.of(context);
    return Semantics(
      container: true,
      label: strings.sectionTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ExperienceCard(
            key: const ValueKey('experience-standard'),
            experience: LearningExperience.standard,
            icon: Icons.smartphone_rounded,
            name: strings.standardName,
            title: strings.standardTitle,
            description: strings.standardDescription,
            selected: value == LearningExperience.standard,
            onSelected: onChanged,
          ),
          const SizedBox(height: AppSpace.md),
          _ExperienceCard(
            key: const ValueKey('experience-easy'),
            experience: LearningExperience.easy,
            icon: Icons.back_hand_outlined,
            name: strings.easyName,
            title: strings.easyTitle,
            description: strings.easyDescription,
            selected: value == LearningExperience.easy,
            onSelected: onChanged,
          ),
        ],
      ),
    );
  }
}

class _ExperienceCard extends StatelessWidget {
  const _ExperienceCard({
    required this.experience,
    required this.icon,
    required this.name,
    required this.title,
    required this.description,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final LearningExperience experience;
  final IconData icon;
  final String name;
  final String title;
  final String description;
  final bool selected;
  final ValueChanged<LearningExperience>? onSelected;

  @override
  Widget build(BuildContext context) {
    final strings = ExperienceStrings.of(context);
    final textTheme = Theme.of(context).textTheme;
    final enabled = onSelected != null;
    final borderColor = selected ? AppColors.primary : AppColors.border;
    final radius = BorderRadius.circular(AppRadius.lg);

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      enabled: enabled,
      button: true,
      label: '$name. $title. $description',
      value: selected ? strings.selectedLabel : strings.notSelectedLabel,
      onTap: enabled ? () => onSelected!(experience) : null,
      excludeSemantics: true,
      child: Material(
        color: selected ? AppColors.lightPink : AppColors.white,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: borderColor, width: selected ? 2 : 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? () => onSelected!(experience) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 96),
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconBadge(
                    icon: icon,
                    tone: selected ? IconBadgeTone.dark : IconBadgeTone.cream,
                    size: 48,
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.toUpperCase(),
                          style: textTheme.labelMedium?.copyWith(
                            color: selected
                                ? AppColors.redDark
                                : AppColors.inkSoft,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(title, style: textTheme.titleMedium),
                        const SizedBox(height: AppSpace.xs),
                        Text(
                          description,
                          style: textTheme.bodyMedium?.copyWith(
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: selected ? AppColors.primary : AppColors.gray,
                    size: 26,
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
