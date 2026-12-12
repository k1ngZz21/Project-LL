import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/localization/app_language.dart';
import '../../core/privacy_policy.dart';

/// Opens the full Privacy Policy. Works before sign-in and offline: the
/// text is bundled with the app.
Future<void> openPrivacyPolicy(BuildContext context) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
    );

/// The complete LearnLite Privacy Policy ([privacyPolicySections]).
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const TrText('Privacy Policy')),
      body: SafeArea(
        child: ListView(
          key: const ValueKey('privacy-policy'),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (privacyPolicyIsDraft) ...[
                      Semantics(
                        container: true,
                        child: DecoratedBox(
                          key: const ValueKey('privacy-policy-draft'),
                          decoration: const BoxDecoration(
                            color: AppColors.goldSoft,
                            border: Border(
                              left: BorderSide(color: AppColors.gold, width: 4),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpace.md),
                            child: TrText(
                              privacyPolicyDraftNote,
                              style: text.bodyMedium?.copyWith(
                                color: AppColors.ink,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpace.xl),
                    ],
                    for (final (heading, body) in privacyPolicySections) ...[
                      Semantics(
                        header: true,
                        child: TrText(
                          heading,
                          style: text.titleMedium?.copyWith(
                            color: AppColors.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpace.xs + 2),
                      TrText(
                        body,
                        style: text.bodyMedium?.copyWith(
                          color: AppColors.inkSoft,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: AppSpace.xl),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Read the full Privacy Policy": for the notice gate and Settings.
class PrivacyPolicyLink extends StatelessWidget {
  const PrivacyPolicyLink({
    this.label = 'Read the full Privacy Policy',
    super.key,
  });

  final String label;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      key: const ValueKey('privacy-policy-link'),
      style: TextButton.styleFrom(
        foregroundColor: AppColors.primary,
        minimumSize: const Size(48, 48),
      ),
      onPressed: () => openPrivacyPolicy(context),
      icon: const Icon(Icons.description_outlined, size: 20),
      label: TrText(
        label,
        style: const TextStyle(
          decoration: TextDecoration.underline,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

/// The registration summary: four plain lines with icons, no cards.
class PrivacySummary extends StatelessWidget {
  const PrivacySummary({super.key});

  static IconData _icon(String key) => switch (key) {
    'lock' => Icons.lock_outline_rounded,
    'device' => Icons.cloud_sync_outlined,
    'shield' => Icons.shield_outlined,
    _ => Icons.manage_accounts_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      key: const ValueKey('registration-privacy-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: TrText(
            privacySummaryTitle,
            style: text.titleMedium?.copyWith(
              color: AppColors.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: AppSpace.xs),
        TrText(
          privacySummaryDescription,
          style: text.bodyMedium?.copyWith(
            color: AppColors.inkSoft,
            height: 1.4,
          ),
        ),
        const SizedBox(height: AppSpace.md),
        for (final (icon, title, body) in privacySummaryPoints)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.md),
            child: MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(_icon(icon), size: 22, color: AppColors.primary),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TrText(
                          title,
                          style: text.bodyMedium?.copyWith(
                            color: AppColors.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        TrText(
                          body,
                          style: text.bodySmall?.copyWith(
                            color: AppColors.inkSoft,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
