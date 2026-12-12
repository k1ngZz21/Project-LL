import 'dart:math';

import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/learnlite_api.dart' show ApiException;
import '../learnlite/models.dart';
import 'security_page.dart' show formatWhen;

/// In-app announcements for learners (no push messages). Learners see them
/// on Home the next time their app reaches this server. Needs
/// `notifications.send`; writing to one learner also needs `learners.view`
/// (the server checks both).
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  @override
  void initState() {
    super.initState();
    final s = widget.store;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (s.notifications.data == null && !s.notifications.loading) s.loadNotifications();
      if (s.can('learners.view') && s.learnerAccounts.isEmpty) s.loadLearnerAccounts();
    });
  }

  Future<void> _withdraw(AdminNotification n) async {
    final ok = await confirmGlass(
      context,
      title: 'Withdraw announcement',
      message: 'Learners stop seeing “${n.title}” the next time their app reaches this server. '
          'Phones that are offline keep it until then. The withdrawal is kept in the audit log.',
      confirmLabel: 'Withdraw',
      icon: Icons.undo_rounded,
    );
    if (!ok || !mounted) return;
    try {
      await widget.store.withdrawNotification(n);
      if (mounted) showGlassToast(context, 'Announcement withdrawn');
    } catch (e) {
      if (mounted) showGlassError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final state = widget.store.notifications;
        final list = state.data;
        return ListView(
          padding: EdgeInsets.zero,
          children: [
            GlassPanel(
              padding: EdgeInsets.all(narrow ? 12 : 16),
              child: _ComposeForm(store: widget.store),
            ),
            const SizedBox(height: 14),
            GlassPanel(
              padding: EdgeInsets.all(narrow ? 12 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GlassSectionTitle(
                    'Sent announcements',
                    subtitle: 'Delivered: the learner’s app fetched it. Read: the learner opened it.',
                    trailing: GlassIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: 'Reload announcements',
                      onPressed: widget.store.loadNotifications,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (state.error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(state.error!, style: const TextStyle(color: GlassTokens.danger)),
                    ),
                  if (list == null && state.error == null)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (list != null && list.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No announcements sent yet.', textAlign: TextAlign.center),
                    ),
                  for (final n in list ?? const <AdminNotification>[]) ...[
                    _NotificationRow(
                      notification: n,
                      audience: _audience(n),
                      onWithdraw: n.isWithdrawn || n.isExpired ? null : () => _withdraw(n),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  String _audience(AdminNotification n) {
    final uid = n.targetUid;
    if (uid == null) return 'All learners';
    return widget.store.learnerAccounts[uid]?.email ?? 'One learner ($uid)';
  }
}

class _ComposeForm extends StatefulWidget {
  const _ComposeForm({required this.store});

  final AdminStore store;

  @override
  State<_ComposeForm> createState() => _ComposeFormState();
}

class _ComposeFormState extends State<_ComposeForm> {
  static const _titleMax = 80;
  static const _bodyMax = 500;
  static final _random = Random.secure();

  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _body = TextEditingController();

  /// One ID per announcement: a retry after a lost answer reuses it, so the
  /// server stores the announcement once. A new one is made after a send.
  String _requestId = _newRequestId();
  String? _target;
  int _days = 14;
  bool _sending = false;
  String? _error;

  static String _newRequestId() =>
      List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _changed() {
    // Different text is a different announcement.
    _requestId = _newRequestId();
    if (_error != null) setState(() => _error = null);
  }

  Future<void> _send() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.store.sendNotification(
        requestId: _requestId,
        title: _title.text,
        body: _body.text,
        targetUid: _target,
        expiresInDays: _days,
      );
      if (!mounted) return;
      _title.clear();
      _body.clear();
      // The fields check themselves as they change, so clearing them would
      // show "Write a title." at once; reset forgets the earlier typing.
      _formKey.currentState!.reset();
      _requestId = _newRequestId();
      setState(() => _target = null);
      showGlassToast(context, 'Announcement sent');
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException ? e.message : 'The announcement could not be sent. Try again.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final canTarget = store.can('learners.view');
    final active = [
      for (final a in store.learnerAccounts.values)
        if (!a.isDeactivated) a,
    ]..sort((a, b) => (a.email ?? a.uid).compareTo(b.email ?? b.uid));
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GlassSectionTitle(
            'New announcement',
            subtitle: 'Shown on Home in the learner app the next time it reaches this server. No push messages.',
          ),
          const SizedBox(height: 12),
          GlassTextField(
            controller: _title,
            label: 'Title',
            onChanged: (_) => _changed(),
            validator: (v) {
              final text = (v ?? '').trim();
              if (text.isEmpty) return 'Write a title.';
              if (text.length > _titleMax) return 'Use at most $_titleMax characters.';
              return null;
            },
          ),
          const SizedBox(height: 10),
          GlassTextField(
            controller: _body,
            label: 'Message',
            maxLines: 4,
            onChanged: (_) => _changed(),
            validator: (v) {
              final text = (v ?? '').trim();
              if (text.isEmpty) return 'Write the message.';
              if (text.length > _bodyMax) return 'Use at most $_bodyMax characters.';
              return null;
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GlassSelectMenu<String?>(
                value: _target,
                icon: Icons.people_outline_rounded,
                tooltip: 'Who sees it',
                options: [
                  (null, 'All learners'),
                  if (canTarget)
                    for (final a in active) (a.uid, a.email ?? a.uid),
                ],
                onChanged: (v) => setState(() {
                  _target = v;
                  _changed();
                }),
              ),
              GlassSelectMenu<int>(
                value: _days,
                icon: Icons.schedule_rounded,
                tooltip: 'How long it is shown',
                options: const [
                  (1, 'Shown for 1 day'),
                  (7, 'Shown for 7 days'),
                  (14, 'Shown for 14 days'),
                  (30, 'Shown for 30 days'),
                  (90, 'Shown for 90 days'),
                ],
                onChanged: (v) => setState(() => _days = v),
              ),
              if (!canTarget)
                const Text(
                  'Your role sends to all learners only.',
                  style: TextStyle(color: GlassTokens.textMuted, fontSize: 13),
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: GlassTokens.danger)),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: GlassButton(
              label: _sending ? 'Sending…' : 'Send announcement',
              icon: Icons.send_rounded,
              onPressed: _sending ? null : _send,
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({required this.notification, required this.audience, this.onWithdraw});

  final AdminNotification notification;
  final String audience;
  final VoidCallback? onWithdraw;

  @override
  Widget build(BuildContext context) {
    final n = notification;
    final (label, color) = n.isWithdrawn
        ? ('Withdrawn', GlassTokens.textMuted)
        : n.isExpired
            ? ('Expired', GlassTokens.textMuted)
            : ('Shown', GlassTokens.success);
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
                    Text(n.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    GlassBadge(label: label, color: color),
                  ],
                ),
                const SizedBox(height: 4),
                Text(n.body, style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 4),
                Text(
                  [
                    audience,
                    'sent ${formatWhen(n.createdAt)}',
                    if (n.isWithdrawn) 'withdrawn ${formatWhen(n.withdrawnAt)}',
                    'delivered to ${n.delivered}',
                    'read by ${n.read}',
                  ].join(' · '),
                  style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          if (onWithdraw != null)
            GlassIconButton(
              icon: Icons.undo_rounded,
              tooltip: 'Withdraw “${n.title}”',
              color: GlassTokens.danger,
              onPressed: onWithdraw,
            ),
        ],
      ),
    );
  }
}
