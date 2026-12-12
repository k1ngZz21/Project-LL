import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import '../app/app_theme.dart';
import '../core/localization/app_language.dart';

/// English, Cebuano and Filipino as one radio group, each shown by its own
/// name so a learner can find their language before reading anything else.
///
/// Used on the sign-up screen, the login screen and in Settings. Separate
/// from the Learning Experience choice: either can change without the other.
class LanguageSelector extends StatelessWidget {
  const LanguageSelector({
    required this.value,
    required this.onChanged,
    this.compact = false,
    super.key,
  });

  final AppLanguage value;

  /// Null disables the choices (for example while an account is created).
  final ValueChanged<AppLanguage>? onChanged;

  /// Smaller rows, for the login screen.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: context.tr('App language'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final language in AppLanguage.values) ...[
            if (language != AppLanguage.values.first)
              SizedBox(height: compact ? AppSpace.xs : AppSpace.sm),
            _LanguageOption(
              key: ValueKey('language-${language.code}'),
              language: language,
              selected: value == language,
              compact: compact,
              onSelected: onChanged,
            ),
          ],
        ],
      ),
    );
  }
}

class _LanguageOption extends StatelessWidget {
  const _LanguageOption({
    required this.language,
    required this.selected,
    required this.compact,
    required this.onSelected,
    super.key,
  });

  final AppLanguage language;
  final bool selected;
  final bool compact;
  final ValueChanged<AppLanguage>? onSelected;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final enabled = onSelected != null;
    final radius = BorderRadius.circular(AppRadius.md);
    // "Binisaya" alone may be unfamiliar to a teacher helping a learner, so
    // the English name follows whenever it differs.
    final secondary = language.englishName == language.nativeName
        ? null
        : language.englishName;

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      enabled: enabled,
      button: true,
      label: secondary == null
          ? language.nativeName
          : '${language.nativeName}, $secondary',
      value: selected ? context.tr('Selected') : context.tr('Not selected'),
      onTap: enabled ? () => onSelected!(language) : null,
      excludeSemantics: true,
      child: Material(
        color: selected ? AppColors.lightPink : AppColors.white,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 2 : 1.2,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? () => onSelected!(language) : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: compact ? 48 : 56),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppSpace.lg,
                vertical: compact ? AppSpace.xs : AppSpace.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: AppSpace.sm,
                      children: [
                        Text(language.nativeName, style: textTheme.titleMedium),
                        if (secondary != null)
                          Text(
                            secondary,
                            style: textTheme.bodySmall?.copyWith(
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
                    size: 24,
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
