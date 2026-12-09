import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/responsive_layout.dart';
import '../../core/app_log.dart';
import '../../core/pdf_exporter.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_progress_indicator.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/section_header.dart';
import '../auth/auth_gateway.dart';
import '../../core/localization/app_language.dart';

/// The file name a certificate is saved and shared under. Only letters,
/// digits and dashes: the id contains the account uid, and some phones
/// refuse file names with other characters.
String certificateFilename(LearnerCertificate certificate) {
  final safeId = certificate.certificateId.replaceAll(
    RegExp(r'[^A-Za-z0-9-]'),
    '-',
  );
  return 'LearnLite-certificate-$safeId.pdf';
}

class RewardsScreen extends StatefulWidget {
  const RewardsScreen({
    required this.gateway,
    this.exporter = const PdfExporter(),
    super.key,
  });

  final AuthGateway gateway;
  final PdfExporter exporter;

  @override
  State<RewardsScreen> createState() => _RewardsScreenState();
}

class _RewardsScreenState extends State<RewardsScreen> {
  late Future<RewardsOverview> _rewardsFuture;
  String? _busyCertificateId;

  @override
  void initState() {
    super.initState();
    _rewardsFuture = widget.gateway.fetchRewards();
  }

  Future<void> _exportCertificate(
    LearnerCertificate certificate, {
    required bool share,
  }) async {
    if (_busyCertificateId != null) return;
    setState(() => _busyCertificateId = certificate.certificateId);
    try {
      final bytes = await widget.gateway.fetchCertificatePdf(
        certificate.certificateId,
      );
      final filename = certificateFilename(certificate);
      if (share) {
        await widget.exporter.share(bytes, filename);
        return;
      }
      final result = await widget.exporter.save(bytes, filename);
      if (!mounted) return;
      switch (result.outcome) {
        case PdfSaveOutcome.savedToDownloads:
          _showMessage(
            context.tr('Saved to Downloads as {name}.', {
              'name': result.savedName ?? filename,
            }),
          );
        case PdfSaveOutcome.openedPrintDialog:
        case PdfSaveOutcome.cancelled:
          break;
      }
    } on AuthFailure catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (error) {
      // Not only Exception: a platform Error used to escape here, so the
      // button did nothing at all (tester report).
      appLog('Certificate ${share ? 'share' : 'save'} failed: $error');
      if (mounted) {
        _showMessage(
          context.tr(
            share
                ? 'The certificate could not be shared. Try Download PDF instead.'
                : 'The certificate could not be saved. Check that your phone has free space, then try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyCertificateId = null);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: TrText(message)));
  }

  void _previewCertificate(LearnerCertificate certificate) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const TrText('Certificate preview'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.workspace_premium_outlined,
              size: 44,
              color: AppColors.primary,
            ),
            const SizedBox(height: 12),
            const TrText(
              'Certificate of Module Completion',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(certificate.learnerName, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(certificate.moduleTitle, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              context.tr('Issued {date}', {
                'date': _formatDate(certificate.issuedAt),
              }),
              style: const TextStyle(color: AppColors.gray),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const TrText('Close'),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime value) {
    final date = value.toLocal();
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  void _showBadgeDetails(RewardBadge badge) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: TrText(badge.title),
        content: Text(
          '${context.tr(badge.description)}\n\n'
          '${badge.earned ? context.tr('Earned') : context.tr('Progress: {done} of {total}', {'done': badge.progress, 'total': badge.target})}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const TrText('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = ResponsiveLayout.horizontalPadding(
          constraints.maxWidth,
        );
        return FutureBuilder<RewardsOverview>(
          future: _rewardsFuture,
          builder: (context, snapshot) {
            return ListView(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                24,
                horizontalPadding,
                32,
              ),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: ResponsiveLayout.contentMaxWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (snapshot.connectionState == ConnectionState.waiting)
                          const LoadingCard(height: 160)
                        else if (snapshot.hasError)
                          _RewardsLoadError(
                            onRetry: () => setState(() {
                              _rewardsFuture = widget.gateway.fetchRewards();
                            }),
                          )
                        else ...[
                          _buildBadgeCollection(snapshot.data!),
                          const SizedBox(height: 28),
                          _buildCertificates(snapshot.data!),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildBadgeCollection(RewardsOverview overview) {
    final earnedCount = overview.badges.where((badge) => badge.earned).length;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LearnLiteCard(
          backgroundColor: AppColors.charcoal,
          padding: EdgeInsets.zero,
          elevated: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    ScoreRing(
                      progress: overview.badges.isEmpty
                          ? 0
                          : earnedCount / overview.badges.length,
                      size: 84,
                      color: AppColors.gold,
                      trackColor: AppColors.white.withValues(alpha: 0.1),
                      center: const Icon(
                        Icons.workspace_premium_rounded,
                        color: AppColors.gold,
                        size: 34,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.tr('{done} of {total}', {
                              'done': earnedCount,
                              'total': overview.badges.length,
                            }),
                            style: textTheme.headlineSmall?.copyWith(
                              color: AppColors.white,
                            ),
                          ),
                          TrText(
                            'badges earned',
                            style: textTheme.bodyMedium?.copyWith(
                              color: AppColors.white.withValues(alpha: 0.7),
                            ),
                          ),
                          const SizedBox(height: 10),
                          StatusPill(
                            icon: Icons.verified_rounded,
                            label: context.tr(
                              overview.certificates.length == 1
                                  ? '{count} certificate'
                                  : '{count} certificates',
                              {'count': overview.certificates.length},
                            ),
                            tone: IconBadgeTone.dark,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        SectionHeader(
          title: 'Your badges',
          trailing: Text(
            context.tr('{done} of {total} earned', {
              'done': earnedCount,
              'total': overview.badges.length,
            }),
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: AppColors.inkSoft),
          ),
        ),
        const SizedBox(height: 14),
        if (overview.badges.isEmpty)
          const EmptyState(
            icon: Icons.workspace_premium_outlined,
            title: 'No badges available yet',
            message: 'Badges will appear here when they are available.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 620 ? 3 : 2;
              final spacing = 12.0;
              final width =
                  (constraints.maxWidth - spacing * (columns - 1)) / columns;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final badge in overview.badges)
                    SizedBox(
                      width: width,
                      child: _BadgeCard(
                        badge: badge,
                        onTap: () => _showBadgeDetails(badge),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _buildCertificates(RewardsOverview overview) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Certificates'),
        const SizedBox(height: 14),
        if (overview.certificates.isEmpty)
          const EmptyState(
            icon: Icons.workspace_premium_outlined,
            title: 'No certificates yet',
            message: 'Complete every lesson in a published module to earn a completion certificate.',
          )
        else
          for (final certificate in overview.certificates) ...[
            _CertificateCard(
              certificate: certificate,
              isBusy: _busyCertificateId == certificate.certificateId,
              onPreview: () => _previewCertificate(certificate),
              onDownload: () => _exportCertificate(certificate, share: false),
              onShare: () => _exportCertificate(certificate, share: true),
            ),
            const SizedBox(height: 12),
          ],
      ],
    );
  }
}

class _BadgeCard extends StatelessWidget {
  const _BadgeCard({required this.badge, required this.onTap});

  final RewardBadge badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LearnLiteCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      backgroundColor: AppColors.white,
      borderColor: badge.earned ? AppColors.gold.withValues(alpha: 0.55) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _BadgeMedal(earned: badge.earned),
          const SizedBox(height: 10),
          Text(
            context.tr(badge.title),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 5),
          Text(
            context.tr(badge.description),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: AppColors.gray),
          ),
          const SizedBox(height: 10),
          if (!badge.earned) ...[
            LearnLiteProgressIndicator(
              progress: badge.target == 0
                  ? 0
                  : (badge.progress / badge.target).clamp(0.0, 1.0),
              minHeight: 6,
            ),
            const SizedBox(height: 6),
            Text(
              context.tr('Locked · {done} of {total}', {
                'done': badge.progress,
                'total': badge.target,
              }),
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: AppColors.gray),
            ),
          ] else
            const StatusPill(
              label: 'Earned',
              icon: Icons.check_rounded,
              tone: IconBadgeTone.gold,
            ),
        ],
      ),
    );
  }
}

/// A diamond medal (the weave motif): gold when earned, muted with a
/// lock when not.
class _BadgeMedal extends StatelessWidget {
  const _BadgeMedal({required this.earned});

  final bool earned;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 58,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Transform.rotate(
          angle: 0.785398,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: earned ? AppColors.gold : AppColors.creamSecondary,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: earned ? AppColors.primary : AppColors.border,
                width: 2.5,
              ),
            ),
          ),
        ),
        Icon(
          earned ? Icons.star_rounded : Icons.lock_rounded,
          size: earned ? 24 : 18,
          color: earned ? AppColors.darkBackground : AppColors.gray,
        ),
      ],
    ),
  );
}

class _CertificateCard extends StatelessWidget {
  const _CertificateCard({
    required this.certificate,
    required this.isBusy,
    required this.onPreview,
    required this.onDownload,
    required this.onShare,
  });

  final LearnerCertificate certificate;
  final bool isBusy;
  final VoidCallback onPreview;
  final VoidCallback onDownload;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    return LearnLiteCard(
      borderColor: AppColors.gold.withValues(alpha: 0.55),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconBadge(
                icon: Icons.workspace_premium_rounded,
                tone: IconBadgeTone.dark,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      certificate.moduleTitle,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      context.tr('Issued {date}', {
                        'date': certificate.issuedAt
                            .toLocal()
                            .toString()
                            .split(' ')
                            .first,
                      }),
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: AppColors.gray),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              OutlinedButton(
                onPressed: isBusy ? null : onPreview,
                child: const TrText('Preview'),
              ),
              FilledButton(
                onPressed: isBusy ? null : onDownload,
                child: isBusy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const TrText('Download PDF'),
              ),
              OutlinedButton.icon(
                onPressed: isBusy ? null : onShare,
                icon: const Icon(Icons.share_outlined),
                label: const TrText('Share'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RewardsLoadError extends StatelessWidget {
  const _RewardsLoadError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Rewards could not be loaded',
          message: 'Check your connection and try again.',
        ),
        TextButton(onPressed: onRetry, child: const TrText('Try again')),
      ],
    );
  }
}
