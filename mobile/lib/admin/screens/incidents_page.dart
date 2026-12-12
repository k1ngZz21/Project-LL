import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'security_page.dart' show formatWhen;

/// Security reports sent by learners, and (with `security.view`) learner
/// sign-ins, refused requests and suspicious-activity flags. Reports need
/// `incidents.view` to read and `incidents.manage` to change; the server
/// checks both. Reports are closed, never deleted.
class IncidentsPage extends StatefulWidget {
  const IncidentsPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<IncidentsPage> createState() => _IncidentsPageState();
}

class _IncidentsPageState extends State<IncidentsPage> {
  String _filter = 'active';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = widget.store;
      if (s.securityReports.data == null && s.learnerActivity.data == null) {
        s.loadIncidents();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final pad = EdgeInsets.all(narrow ? 12 : 16);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final s = widget.store;
        return ListView(
          padding: EdgeInsets.zero,
          children: [
            if (s.can('security.view')) ...[
              GlassPanel(
                padding: pad,
                child: _Activity(store: s),
              ),
              const SizedBox(height: 14),
            ],
            if (s.can('incidents.view'))
              GlassPanel(
                padding: pad,
                child: _Reports(
                  store: s,
                  filter: _filter,
                  onFilter: (f) => setState(() => _filter = f),
                ),
              ),
          ],
        );
      },
    );
  }
}

const _muted = TextStyle(color: GlassTokens.textMuted, fontSize: 12);

Widget _loading(String? error, bool empty, String emptyText) {
  if (error != null) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(error, style: const TextStyle(color: GlassTokens.danger)),
    );
  }
  if (empty) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Text(emptyText, textAlign: TextAlign.center, style: _muted),
    );
  }
  return const SizedBox.shrink();
}

class _Activity extends StatelessWidget {
  const _Activity({required this.store});

  final AdminStore store;

  @override
  Widget build(BuildContext context) {
    final state = store.learnerActivity;
    final a = state.data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSectionTitle(
          'Learner activity',
          subtitle:
              'Last 24 hours. A flag is a prompt to look, not proof: a shared classroom '
              'computer or weak Wi-Fi can cause some of them.',
          trailing: GlassIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Reload learner activity',
            onPressed: store.loadIncidents,
          ),
        ),
        const SizedBox(height: 12),
        if (a == null && state.error == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        _loading(state.error, false, ''),
        if (a != null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GlassBadge(
                label: '${a.signIns24h} sign-ins',
                color: GlassTokens.success,
              ),
              GlassBadge(
                label: '${a.refused24h} refused requests',
                color: a.refused24h > 0
                    ? GlassTokens.warning
                    : GlassTokens.textMuted,
              ),
              GlassBadge(
                label: '${a.openReports} reports not closed',
                color: a.openReports > 0
                    ? GlassTokens.warning
                    : GlassTokens.textMuted,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Flags', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          if (a.flags.isEmpty) const Text('Nothing unusual.', style: _muted),
          for (final f in a.flags)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    f.high ? Icons.gpp_maybe_rounded : Icons.flag_outlined,
                    size: 18,
                    color: f.high ? GlassTokens.danger : GlassTokens.warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: f.message),
                          TextSpan(
                            text: '  ${_who(f.subject)} · ${f.count}',
                            style: _muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          _EventList(
            title: 'Recent sign-ins and sign-outs',
            events: a.signIns,
            who: _who,
            store: store,
          ),
          const SizedBox(height: 12),
          _EventList(
            title: 'Recent refused requests',
            events: a.refused,
            who: _who,
            store: store,
          ),
        ],
      ],
    );
  }

  String _who(String subject) =>
      store.learnerAccounts[subject]?.email ?? subject;
}

class _EventList extends StatelessWidget {
  const _EventList({
    required this.title,
    required this.events,
    required this.who,
    required this.store,
  });

  final String title;
  final List<LearnerActivityEvent> events;
  final String Function(String) who;
  final AdminStore store;

  static const _labels = {
    'sign_in': 'Signed in',
    'sign_out': 'Signed out',
    'deactivated_account': 'Deactivated account refused',
    'rate_limited': 'Too many requests',
    'forbidden': 'Not allowed for this account',
  };

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(
        '$title (${events.length})',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      children: [
        if (events.isEmpty)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('None.', style: _muted),
          ),
        for (final e in events.take(50))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${_labels[e.kind] ?? e.kind} · '
              '${e.email ?? (e.uid.isEmpty ? 'no account' : who(e.uid))}',
            ),
            subtitle: Text(
              [
                formatWhen(e.at),
                if (e.ip.isNotEmpty) e.ip,
                if (e.detail.isNotEmpty) e.detail,
              ].join(' · '),
              style: _muted,
            ),
          ),
      ],
    );
  }
}

class _Reports extends StatelessWidget {
  const _Reports({
    required this.store,
    required this.filter,
    required this.onFilter,
  });

  final AdminStore store;
  final String filter;
  final ValueChanged<String> onFilter;

  @override
  Widget build(BuildContext context) {
    final state = store.securityReports;
    final all = state.data;
    final shown = [
      for (final r in all ?? const <SecurityReport>[])
        if (filter == 'all' ||
            (filter == 'active' ? r.status != 'closed' : r.status == filter))
          r,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSectionTitle(
          'Security reports from learners',
          subtitle:
              'Sent from Settings in the learner app. Move a report to Reviewing while you '
              'look into it, and close it with a note of what was done.',
          trailing: GlassIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Reload security reports',
            onPressed: store.loadIncidents,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (value, label) in const [
              ('active', 'Not closed'),
              ('open', 'Open'),
              ('reviewing', 'Reviewing'),
              ('closed', 'Closed'),
              ('all', 'All'),
            ])
              GlassChip(
                label: label,
                selected: filter == value,
                onTap: () => onFilter(value),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (all == null && state.error == null)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        _loading(state.error, all != null && shown.isEmpty, 'No reports here.'),
        for (final r in shown) ...[
          _ReportRow(report: r, store: store),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _ReportRow extends StatelessWidget {
  const _ReportRow({required this.report, required this.store});

  final SecurityReport report;
  final AdminStore store;

  static (String, Color) status(String s) => switch (s) {
    'open' => ('Open', GlassTokens.warning),
    'reviewing' => ('Reviewing', GlassTokens.accent2),
    _ => ('Closed', GlassTokens.textMuted),
  };

  Future<void> _review(BuildContext context) async {
    final result = await showGlassDialog<(String, String?)>(
      context: context,
      title: 'Review report',
      content: _ReviewForm(report: report),
    );
    if (result == null || !context.mounted) return;
    try {
      await store.reviewSecurityReport(
        report,
        status: result.$1,
        note: result.$2,
      );
      if (context.mounted) showGlassToast(context, 'Report updated');
    } catch (e) {
      if (context.mounted) showGlassError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    final (label, color) = status(r.status);
    final reporter = r.reporterEmail ?? r.reporterUid;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GlassTokens.overlay.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        border: Border.all(color: GlassTokens.overlay.withValues(alpha: 0.08)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      r.categoryLabel,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    GlassBadge(label: label, color: color),
                  ],
                ),
                const SizedBox(height: 4),
                Text(r.description, style: const TextStyle(fontSize: 13)),
                if (r.resolutionNote != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Note: ${r.resolutionNote}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  [
                    if (reporter != null) 'from $reporter',
                    'sent ${formatWhen(r.createdAt)}',
                    if (r.status != 'open')
                      'updated ${formatWhen(r.updatedAt)}',
                  ].join(' · '),
                  style: _muted,
                ),
              ],
            ),
          ),
          if (store.can('incidents.manage'))
            GlassIconButton(
              icon: Icons.rate_review_outlined,
              tooltip: 'Review this report',
              onPressed: () => _review(context),
            ),
        ],
      ),
    );
  }
}

class _ReviewForm extends StatefulWidget {
  const _ReviewForm({required this.report});

  final SecurityReport report;

  @override
  State<_ReviewForm> createState() => _ReviewFormState();
}

class _ReviewFormState extends State<_ReviewForm> {
  late String _status = widget.report.status == 'open'
      ? 'reviewing'
      : widget.report.status;
  late final _note = TextEditingController(
    text: widget.report.resolutionNote ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final note = _note.text.trim();
    if (_status == 'closed' && note.isEmpty) {
      setState(() => _error = 'Write what was done before closing the report.');
      return;
    }
    if (note.length > 2000) {
      setState(() => _error = 'Use at most 2000 characters.');
      return;
    }
    Navigator.of(context).pop((_status, note.isEmpty ? null : note));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.report.description,
          style: const TextStyle(color: GlassTokens.textMuted),
        ),
        const SizedBox(height: 12),
        GlassSelectMenu<String>(
          value: _status,
          icon: Icons.flag_outlined,
          tooltip: 'Status',
          options: const [
            ('open', 'Open'),
            ('reviewing', 'Reviewing'),
            ('closed', 'Closed'),
          ],
          onChanged: (v) => setState(() {
            _status = v;
            _error = null;
          }),
        ),
        const SizedBox(height: 10),
        GlassTextField(
          controller: _note,
          label: 'Note (what was checked or done)',
          maxLines: 4,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: GlassTokens.danger)),
        ],
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            GlassButton(
              label: 'Cancel',
              variant: GlassButtonVariant.ghost,
              onPressed: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 8),
            GlassButton(
              label: 'Save',
              icon: Icons.check_rounded,
              onPressed: _save,
            ),
          ],
        ),
      ],
    );
  }
}
