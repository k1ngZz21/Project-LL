import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/localization/app_language.dart';
import '../../core/server_security_reports.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_text_field.dart';
import '../../widgets/section_header.dart';

/// Report a suspected security problem to the LearnLite administrators
/// (requirement 18). Works offline: the report is kept on the phone and
/// sent when the classroom server can be reached.
class SecurityReportScreen extends StatefulWidget {
  const SecurityReportScreen({
    required this.reports,
    required this.uid,
    super.key,
  });

  final ServerSecurityReports reports;
  final String uid;

  @override
  State<SecurityReportScreen> createState() => _SecurityReportScreenState();
}

class _SecurityReportScreenState extends State<SecurityReportScreen> {
  final _formKey = GlobalKey<FormState>();
  final _description = TextEditingController();
  String _category = securityReportCategories.first.$1;
  bool _sending = false;
  String? _result;
  late Future<_Status> _status = _load();

  Future<_Status> _load() async {
    // Anything queued earlier is sent first, so the list below is current.
    await widget.reports.flush(widget.uid);
    return _Status(
      pending: (await widget.reports.pending(widget.uid)).length,
      sent: await widget.reports.sent(),
    );
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _sending = true;
      _result = null;
    });
    final outcome = await widget.reports.submit(
      widget.uid,
      category: _category,
      description: _description.text,
    );
    if (!mounted) return;
    _description.clear();
    setState(() {
      _sending = false;
      _result = outcome == SecurityReportOutcome.sent
          ? 'Your report was sent to the LearnLite administrators.'
          : 'Your report is saved on this phone and will be sent when the '
                'classroom server can be reached.';
      _status = _load();
    });
  }

  static String _statusLabel(String status) => switch (status) {
    'open' => 'Received',
    'reviewing' => 'Being reviewed',
    _ => 'Closed',
  };

  static String _categoryLabel(String category) => securityReportCategories
      .firstWhere((c) => c.$1 == category, orElse: () => (category, category))
      .$2;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHeader(
                    title: 'Report a security problem',
                    subtitle:
                        'Tell the LearnLite administrators if something seems wrong. '
                        'Never write your password here.',
                  ),
                  const SizedBox(height: 16),
                  LearnLiteCard(
                    padding: const EdgeInsets.all(AppSpace.lg),
                    // List tiles paint on the nearest Material, not the card.
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TrText('What happened?', style: theme.titleSmall),
                          const SizedBox(height: 8),
                          RadioGroup<String>(
                            groupValue: _category,
                            onChanged: (v) =>
                                setState(() => _category = v ?? _category),
                            child: Column(
                              children: [
                                for (final (value, label)
                                    in securityReportCategories)
                                  RadioListTile<String>(
                                    key: ValueKey('report-category-$value'),
                                    value: value,
                                    contentPadding: EdgeInsets.zero,
                                    title: TrText(label),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          LearnLiteTextField(
                            key: const ValueKey('report-description'),
                            controller: _description,
                            label: context.tr('Describe what happened'),
                            hint: context.tr(
                              'When it happened and what you noticed.',
                            ),
                            maxLines: 5,
                            maxLength: securityReportMaxLength,
                            validator: (v) {
                              final text = (v ?? '').trim();
                              if (text.length < securityReportMinLength) {
                                return context.tr(
                                  'Write at least 10 characters.',
                                );
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          LearnLiteButton(
                            key: const ValueKey('report-send'),
                            label: context.tr('Send report'),
                            icon: Icons.send_rounded,
                            isLoading: _sending,
                            onPressed: _sending ? null : _send,
                          ),
                          if (_result != null) ...[
                            const SizedBox(height: 12),
                            TrText(
                              _result!,
                              key: const ValueKey('report-result'),
                              style: theme.bodyMedium?.copyWith(
                                color: AppColors.success,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TrText(
                    'If you think someone knows your password, change it now in '
                    'Settings > Change password, and tell your teacher.',
                    style: theme.bodySmall?.copyWith(color: AppColors.inkSoft),
                  ),
                  const SizedBox(height: 22),
                  const SectionHeader(title: 'Your reports'),
                  const SizedBox(height: 12),
                  FutureBuilder<_Status>(
                    future: _status,
                    builder: (context, snapshot) {
                      final status = snapshot.data;
                      if (status == null) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final sent = status.sent;
                      return LearnLiteCard(
                        padding: const EdgeInsets.all(AppSpace.lg),
                        child: Material(
                          type: MaterialType.transparency,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (status.pending > 0)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Text(
                                    '${status.pending} ${context.tr('waiting to be sent')}',
                                    style: theme.bodyMedium,
                                  ),
                                ),
                              if (sent == null)
                                TrText(
                                  'The classroom server could not be reached, so the '
                                  'status of earlier reports is not shown.',
                                  style: theme.bodyMedium?.copyWith(
                                    color: AppColors.inkSoft,
                                  ),
                                )
                              else if (sent.isEmpty && status.pending == 0)
                                TrText(
                                  'You have not sent any reports.',
                                  style: theme.bodyMedium?.copyWith(
                                    color: AppColors.inkSoft,
                                  ),
                                )
                              else
                                for (final r in sent)
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: TrText(_categoryLabel(r.category)),
                                    subtitle: Text(
                                      '${context.tr(_statusLabel(r.status))} · '
                                      '${r.createdAt.toLocal().toString().substring(0, 16)}',
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Status {
  const _Status({required this.pending, required this.sent});

  final int pending;
  final List<SentSecurityReport>? sent;
}
