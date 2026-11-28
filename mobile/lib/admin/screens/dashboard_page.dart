import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'admin_shell.dart' show AdminPage;

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.store, required this.onNavigate});

  final AdminStore store;
  final ValueChanged<AdminPage> onNavigate;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  @override
  void initState() {
    super.initState();
    final s = widget.store;
    if (s.summary.data == null && !s.summary.loading) {
      // After this frame: loading notifies listeners, which must not happen during build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) s.loadDashboard();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final state = widget.store.summary;
        final data = state.data;
        if (data == null) {
          if (state.error != null) {
            return GlassPanel(
              child: GlassMessage(
                icon: Icons.cloud_off_rounded,
                color: GlassTokens.danger,
                title: 'Could not load the dashboard',
                message: state.error,
                action: GlassButton(
                  label: 'Try again',
                  icon: Icons.refresh_rounded,
                  onPressed: widget.store.loadDashboard,
                ),
              ),
            );
          }
          return const Center(child: CircularProgressIndicator());
        }
        return _DashboardBody(data: data, store: widget.store, onNavigate: widget.onNavigate);
      },
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.data, required this.store, required this.onNavigate});

  final AdminSummary data;
  final AdminStore store;
  final ValueChanged<AdminPage> onNavigate;

  /// Shortcuts for what this administrator's role allows, most relevant first.
  List<Widget> _quickActions() {
    final s = store;
    final actions = <(String, IconData, AdminPage)>[
      if (s.can('modules.edit'))
        ('Manage modules', Icons.menu_book_rounded, AdminPage.modules)
      else if (s.can('modules.publish'))
        ('Publish modules', Icons.public_rounded, AdminPage.modules)
      else if (s.can('modules.view'))
        ('View modules', Icons.menu_book_rounded, AdminPage.modules),
      if (s.can('dictionary.verify'))
        ('Review dictionary', Icons.translate_rounded, AdminPage.dictionary)
      else if (s.can('dictionary.edit'))
        ('Edit dictionary', Icons.translate_rounded, AdminPage.dictionary)
      else if (s.can('dictionary.view'))
        ('View dictionary', Icons.translate_rounded, AdminPage.dictionary),
      if (s.canAny(['security.view', 'admins.view', 'audit.view']))
        ('Security', Icons.shield_outlined, AdminPage.security),
    ];
    return [
      for (var i = 0; i < actions.length; i++)
        GlassButton(
          label: actions[i].$1,
          icon: actions[i].$2,
          variant: i == 0 ? GlassButtonVariant.primary : GlassButtonVariant.ghost,
          onPressed: () => onNavigate(actions[i].$3),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final stats = [
      _Stat('Modules', data.totalModules, Icons.menu_book_rounded, GlassTokens.accent),
      _Stat('Published', data.publishedModules, Icons.public_rounded, GlassTokens.success),
      _Stat('Lessons', data.totalLessons, Icons.school_rounded, const Color(0xFFE07A1F)),
      _Stat('Verified words', data.verifiedEntries, Icons.verified_rounded, GlassTokens.success),
      _Stat('Resources', data.uploadedResources, Icons.perm_media_rounded, GlassTokens.accent),
      _Stat('Quiz attempts', data.quizAttempts, Icons.quiz_rounded, GlassTokens.danger),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth >= 1100 ? 6 : c.maxWidth >= 700 ? 3 : 2;
        final compact = c.maxWidth < 560;
        final wide = c.maxWidth >= 900;
        final gap = compact ? 12.0 : 18.0;
        final cardW = (c.maxWidth - gap * (cols - 1)) / cols;
        final publishing = _PublishingCard(
          data: data,
          onOpen: store.can('modules.view') ? () => onNavigate(AdminPage.modules) : null,
        );
        final activity = _ActivityCard(data: data);
        final identity = store.identity;
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (identity != null) ...[
                _AccessCard(identity: identity, actions: _quickActions()),
                SizedBox(height: gap),
              ],
              if (store.can('security.view')) ...[
                _SecurityCard(store: store, onOpen: () => onNavigate(AdminPage.security)),
                SizedBox(height: gap),
              ],
              if (store.summary.error != null) ...[
                _InlineError(message: store.summary.error!),
                SizedBox(height: gap),
              ],
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (var i = 0; i < stats.length; i++)
                    SizedBox(
                      width: cardW,
                      child: _StatCard(stat: stats[i], delay: i, compact: compact),
                    ),
                ],
              ),
              SizedBox(height: gap),
              if (wide)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: publishing),
                      SizedBox(width: gap),
                      Expanded(child: activity),
                    ],
                  ),
                )
              else ...[
                publishing,
                SizedBox(height: gap),
                activity,
              ],
              SizedBox(height: gap),
              _UploadsCard(items: data.recentUploads),
            ],
          ),
        );
      },
    );
  }
}

/// Greets the administrator by role and offers the actions it allows.
class _AccessCard extends StatelessWidget {
  const _AccessCard({required this.identity, required this.actions});

  final AdminIdentity identity;
  final List<Widget> actions;

  static String _greeting() {
    final h = DateTime.now().hour;
    return h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final role = identity.roles.isEmpty ? null : identity.roles.first;
    final readOnly = !identity.canAny([
      'modules.edit', 'modules.publish', 'modules.delete', 'dictionary.edit',
      'dictionary.verify', 'dictionary.hide', 'admins.manage',
    ]);
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const GlassOverline('Welcome back'),
        const SizedBox(height: 10),
        Text(
          _greeting(),
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5, height: 1.1),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Icon(Icons.admin_panel_settings_rounded, color: GlassTokens.accent, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'You are signed in as ${identity.rolesLabel}',
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          [
            if (role != null && roleInfo[role] != null) roleInfo[role]!.$2,
            if (readOnly) 'Your access is read-only.',
          ].join('. '),
          style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13),
        ),
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(GlassTokens.radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(GlassTokens.radius),
          border: Border.all(color: GlassTokens.hairline),
          gradient: LinearGradient(
            colors: [
              GlassTokens.accent2.withValues(alpha: 0.22),
              GlassTokens.panel.withValues(alpha: 0.94),
              GlassTokens.panel.withValues(alpha: 0.94),
            ],
            stops: const [0, 0.55, 1],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Stack(
          children: [
            // Woven diamond accent in the corner.
            const Positioned(
              right: -30,
              top: -30,
              child: IgnorePointer(
                child: SizedBox(width: 200, height: 200, child: CustomPaint(painter: _DiamondPainter())),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
              child: wide && actions.isNotEmpty
                  ? Row(
                      children: [
                        Expanded(child: text),
                        const SizedBox(width: 24),
                        Wrap(spacing: 10, runSpacing: 10, children: actions),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        text,
                        if (actions.isNotEmpty) ...[
                          const SizedBox(height: 18),
                          Wrap(spacing: 10, runSpacing: 10, children: actions),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Nested gold diamonds, the Subanen woven motif, drawn faintly.
class _DiamondPainter extends CustomPainter {
  const _DiamondPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (var i = 0; i < 4; i++) {
      final r = size.width / 2 - i * 22;
      paint.color = (i.isEven ? GlassTokens.accent : GlassTokens.accent2).withValues(alpha: 0.16 - i * 0.025);
      final path = Path()
        ..moveTo(c.dx, c.dy - r)
        ..lineTo(c.dx + r, c.dy)
        ..lineTo(c.dx, c.dy + r)
        ..lineTo(c.dx - r, c.dy)
        ..close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_DiamondPainter oldDelegate) => false;
}

/// Security notifications on the dashboard, for roles that may see them.
class _SecurityCard extends StatelessWidget {
  const _SecurityCard({required this.store, required this.onOpen});

  final AdminStore store;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final o = store.security.data;
    final alerts = o?.alerts ?? const <String>[];
    final ok = o != null && alerts.isEmpty;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(20, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GlassSectionTitle(
            'Security',
            subtitle: o == null
                ? (store.security.error ?? 'Checking…')
                : '${o.activeSessions} active session${o.activeSessions == 1 ? '' : 's'} · '
                    '${o.signIns24h} sign-in${o.signIns24h == 1 ? '' : 's'} in the last 24 hours',
            trailing: GlassIconButton(
              icon: Icons.arrow_forward_rounded,
              tooltip: 'Open security',
              onPressed: onOpen,
            ),
          ),
          if (o != null) ...[
            const SizedBox(height: 12),
            if (ok)
              const Row(
                children: [
                  Icon(Icons.verified_user_outlined, size: 18, color: GlassTokens.success),
                  SizedBox(width: 8),
                  Expanded(child: Text('No security alerts.')),
                ],
              ),
            for (final a in alerts)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, size: 18, color: GlassTokens.warning),
                    const SizedBox(width: 8),
                    Expanded(child: Text(a)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: GlassTokens.danger, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text('Showing the last loaded numbers. $message')),
        ],
      ),
    );
  }
}

class _Stat {
  const _Stat(this.label, this.value, this.icon, this.color);
  final String label;
  final int value;
  final IconData icon;
  final Color color;
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.stat, required this.delay, this.compact = false});

  final _Stat stat;
  final int delay;

  /// Phone layout: smaller padding and number.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: EdgeInsets.fromLTRB(compact ? 14 : 18, compact ? 14 : 16, compact ? 12 : 14, compact ? 14 : 18),
      child: Semantics(
        label: '${stat.label}: ${stat.value}',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    stat.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: GlassTokens.textMuted,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                Icon(stat.icon, color: stat.color.withValues(alpha: 0.85), size: 17),
              ],
            ),
            SizedBox(height: compact ? 8 : 12),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: stat.value.toDouble()),
              duration: GlassMotion.of(context, 600 + delay * 60),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => Text(
                v.round().toString(),
                style: TextStyle(
                  fontSize: compact ? 26 : 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  height: 1,
                ),
              ),
            ),
            SizedBox(height: compact ? 10 : 14),
            // Thin colour rule: ties each figure to its meaning.
            Container(
              height: 2,
              width: 28,
              decoration: BoxDecoration(color: stat.color, borderRadius: BorderRadius.circular(2)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.fraction, this.color, this.height = 8});

  final double fraction;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: Container(
        height: height,
        color: Colors.white.withValues(alpha: 0.06),
        alignment: Alignment.centerLeft,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: fraction.clamp(0, 1).toDouble()),
          duration: GlassMotion.of(context, 700),
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => FractionallySizedBox(
            widthFactor: v,
            child: Container(
              decoration: BoxDecoration(
                color: color,
                gradient: color == null ? GlassTokens.warmGradient : null,
                borderRadius: BorderRadius.circular(height),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PublishingCard extends StatelessWidget {
  const _PublishingCard({required this.data, required this.onOpen});

  final AdminSummary data;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final total = data.totalModules;
    final published = data.publishedModules;
    final pct = total == 0 ? 0.0 : published / total;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GlassSectionTitle(
            'Publishing',
            subtitle: 'Modules visible to learners',
            trailing: onOpen == null
                ? null
                : GlassIconButton(
                    icon: Icons.arrow_forward_rounded,
                    tooltip: 'Open modules',
                    onPressed: onOpen,
                  ),
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${(pct * 100).round()}%',
                style: const TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.w800,
                  color: GlassTokens.accent,
                  letterSpacing: -1,
                  height: 1,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '$published of $total published',
                    style: const TextStyle(color: GlassTokens.textMuted),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _Bar(fraction: pct),
          const SizedBox(height: 14),
          Text(
            total == 0
                ? 'No modules on the server yet. Create one on the Modules page.'
                : total - published == 0
                    ? 'Every module is published.'
                    : '${total - published} draft module${total - published == 1 ? '' : 's'} waiting to be published.',
            style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.data});

  final AdminSummary data;

  @override
  Widget build(BuildContext context) {
    final rows = [
      ('Lessons completed', data.lessonsCompleted, GlassTokens.accent),
      ('Quizzes submitted', data.quizAttempts, GlassTokens.accent2),
    ];
    final maxV = rows.fold<int>(1, (m, r) => r.$2 > m ? r.$2 : m);
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const GlassSectionTitle('Learner activity', subtitle: 'All time, recorded on the server'),
          const SizedBox(height: 20),
          for (final (label, value, color) in rows) ...[
            Row(
              children: [
                Expanded(child: Text(label)),
                Text('$value', style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 8),
            _Bar(fraction: value / maxV, color: color, height: 6),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}

class _UploadsCard extends StatelessWidget {
  const _UploadsCard({required this.items});

  final List<ResourceItem> items;

  IconData _icon(String type) {
    if (type.startsWith('audio/')) return Icons.audiotrack_rounded;
    if (type.startsWith('image/')) return Icons.image_rounded;
    if (type == 'application/pdf') return Icons.picture_as_pdf_rounded;
    return Icons.insert_drive_file_rounded;
  }

  String _size(int b) {
    if (b >= 1 << 20) return '${(b / (1 << 20)).toStringAsFixed(1)} MB';
    if (b >= 1 << 10) return '${(b / (1 << 10)).toStringAsFixed(0)} KB';
    return '$b B';
  }

  String _ago(DateTime? t) {
    if (t == null) return '';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const GlassSectionTitle('Recent uploads', subtitle: 'Audio, images and PDFs on the server'),
          const SizedBox(height: 12),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('No resources uploaded yet.', style: TextStyle(color: GlassTokens.textMuted)),
            ),
          for (final r in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(_icon(r.mediaType), size: 16, color: GlassTokens.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(r.name, overflow: TextOverflow.ellipsis)),
                  Text(
                    '${_size(r.sizeBytes)} · ${_ago(r.createdAt)}',
                    style: const TextStyle(fontSize: 12, color: GlassTokens.textMuted),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
