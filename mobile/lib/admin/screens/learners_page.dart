import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'security_page.dart' show formatWhen;

enum _Sort { recent, name, progress, quiz }

/// Learners and the class report, from the progress summaries phones send
/// when they sync with the classroom server (decision D8). Only signed-in
/// learners appear; guests never report.
class LearnersPage extends StatefulWidget {
  const LearnersPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<LearnersPage> createState() => _LearnersPageState();
}

class _LearnersPageState extends State<LearnersPage> {
  String _query = '';
  _Sort _sort = _Sort.recent;

  @override
  void initState() {
    super.initState();
    final s = widget.store;
    if (s.learners.data == null && !s.learners.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) s.loadLearners();
      });
    }
  }

  List<LearnerSummary> _visible(List<LearnerSummary> all) {
    final q = _query.trim().toLowerCase();
    final list = [
      for (final l in all)
        if (q.isEmpty ||
            l.name.toLowerCase().contains(q) ||
            l.username.toLowerCase().contains(q) ||
            (l.email ?? '').toLowerCase().contains(q))
          l,
    ];
    switch (_sort) {
      case _Sort.recent:
        break; // newest report first, from the server
      case _Sort.name:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case _Sort.progress:
        list.sort((a, b) => b.lessonsCompleted.compareTo(a.lessonsCompleted));
      case _Sort.quiz:
        list.sort((a, b) => (b.quizAveragePercent ?? -1).compareTo(a.quizAveragePercent ?? -1));
    }
    return list;
  }

  Future<void> _openLearner(LearnerSummary learner) => showGlassDialog<void>(
        context: context,
        title: learner.name,
        maxWidth: 600,
        content: _LearnerDetailView(store: widget.store, learner: learner),
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final state = widget.store.learners;
        final report = widget.store.classReport.data;
        final all = state.data;
        final narrow = MediaQuery.sizeOf(context).width < 700;
        if (all == null) {
          return GlassPanel(
            child: state.error != null
                ? GlassMessage(
                    icon: Icons.cloud_off_rounded,
                    color: GlassTokens.danger,
                    title: 'Could not load learners',
                    message: state.error,
                    action: GlassButton(
                      label: 'Try again',
                      icon: Icons.refresh_rounded,
                      onPressed: widget.store.loadLearners,
                    ),
                  )
                : const Center(child: CircularProgressIndicator()),
          );
        }
        if (all.isEmpty) {
          return const GlassPanel(
            child: GlassMessage(
              icon: Icons.groups_outlined,
              title: 'No learners have reported yet',
              message: 'A learner appears here after signing in on a phone and syncing with this '
                  'classroom server (Downloads > Sync now, or automatically when the app opens). '
                  'Guests never report.',
            ),
          );
        }
        final items = _visible(all);
        return ListView(
          padding: EdgeInsets.zero,
          children: [
            if (report != null) ...[
              _ClassSummary(report: report),
              const SizedBox(height: 14),
              Flex(
                direction: narrow ? Axis.vertical : Axis.horizontal,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(flex: narrow ? 0 : 3, fit: FlexFit.loose, child: _ModuleCompletion(report: report)),
                  SizedBox(width: narrow ? 0 : 14, height: narrow ? 14 : 0),
                  Flexible(flex: narrow ? 0 : 2, fit: FlexFit.loose, child: _MissedWords(words: report.missedWords)),
                ],
              ),
              const SizedBox(height: 14),
            ],
            GlassPanel(
              padding: EdgeInsets.all(narrow ? 12 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: narrow ? double.infinity : 280,
                        child: GlassTextField(
                          hint: 'Search learners',
                          icon: Icons.search_rounded,
                          clearable: true,
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ),
                      GlassSelectMenu<_Sort>(
                        value: _sort,
                        tooltip: 'Sort learners',
                        options: const [
                          (_Sort.recent, 'Recently synced'),
                          (_Sort.name, 'Name A–Z'),
                          (_Sort.progress, 'Most lessons'),
                          (_Sort.quiz, 'Best quiz average'),
                        ],
                        onChanged: (v) => setState(() => _sort = v),
                      ),
                      Text('${items.length} of ${all.length}',
                          style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No learners match.', textAlign: TextAlign.center),
                    ),
                  for (final l in items) ...[
                    _LearnerRow(learner: l, onOpen: () => _openLearner(l)),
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
}

class _ClassSummary extends StatelessWidget {
  const _ClassSummary({required this.report});

  final ClassReport report;

  @override
  Widget build(BuildContext context) {
    final cards = [
      ('Learners', '${report.learners}', Icons.groups_rounded),
      ('Active this week', '${report.activeLast7Days}', Icons.bolt_rounded),
      ('Lessons completed', '${report.lessonsCompleted}', Icons.task_alt_rounded),
      ('Quiz average', report.quizAveragePercent == null ? '—' : '${report.quizAveragePercent}%',
          Icons.emoji_events_outlined),
    ];
    return LayoutBuilder(
      builder: (context, c) {
        final perRow = c.maxWidth >= 900 ? 4 : 2;
        final width = (c.maxWidth - 12 * (perRow - 1)) / perRow;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final (label, value, icon) in cards)
              SizedBox(
                width: width,
                child: GlassPanel(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(icon, color: GlassTokens.accent),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                            Text(label, style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12)),
                          ],
                        ),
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

/// A labelled bar for a 0–100 value.
class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.percent, required this.trailing});

  final String label;
  final int percent;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$label: $trailing',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text(trailing, style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12)),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: percent.clamp(0, 100) / 100,
                minHeight: 6,
                backgroundColor: GlassTokens.overlay.withValues(alpha: 0.08),
                color: percent >= 100 ? GlassTokens.success : GlassTokens.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModuleCompletion extends StatelessWidget {
  const _ModuleCompletion({required this.report});

  final ClassReport report;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GlassSectionTitle('Module completion', subtitle: 'Average share of lessons finished'),
          const SizedBox(height: 10),
          if (report.modules.isEmpty) const Text('No module progress yet.'),
          for (final m in report.modules)
            _Bar(
              label: m.title,
              percent: m.averageCompletionPercent,
              trailing: '${m.averageCompletionPercent}% · ${m.finished}/${m.learners} finished',
            ),
        ],
      ),
    );
  }
}

class _MissedWords extends StatelessWidget {
  const _MissedWords({required this.words});

  final List<MissedWord> words;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GlassSectionTitle('Most-missed words', subtitle: 'From vocabulary quizzes; worth reteaching'),
          const SizedBox(height: 10),
          if (words.isEmpty) const Text('No missed words reported.'),
          for (final w in words)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: w.word, style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (w.answer.isNotEmpty)
                        TextSpan(text: ':  ${w.answer}', style: const TextStyle(color: GlassTokens.accent)),
                    ])),
                  ),
                  GlassBadge(label: '${w.misses}×', color: GlassTokens.danger),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LearnerRow extends StatelessWidget {
  const _LearnerRow({required this.learner, required this.onOpen});

  final LearnerSummary learner;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l = learner;
    final initials = l.name.trim().isEmpty ? '?' : l.name.trim()[0].toUpperCase();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: GlassTokens.overlay.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
            border: Border.all(color: GlassTokens.overlay.withValues(alpha: 0.08)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: GlassTokens.accent2,
                foregroundColor: Colors.white,
                child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      [
                        '${l.lessonsCompleted} lesson${l.lessonsCompleted == 1 ? '' : 's'}',
                        if (l.quizAveragePercent != null) 'quiz ${l.quizAveragePercent}%',
                        if (l.streakDays > 0) '${l.streakDays}-day streak',
                        'synced ${formatWhen(l.reportedAt)}',
                      ].join(' · '),
                      style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              GlassBadge(label: '${l.xp} XP', color: GlassTokens.accent),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded, color: GlassTokens.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _LearnerDetailView extends StatelessWidget {
  const _LearnerDetailView({required this.store, required this.learner});

  final AdminStore store;
  final LearnerSummary learner;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LearnerDetail>(
      future: store.learnerDetail(learner.uid),
      builder: (context, snap) {
        if (snap.hasError) {
          return GlassMessage(icon: Icons.error_outline, color: GlassTokens.danger, title: 'Could not load', message: '${snap.error}');
        }
        final d = snap.data;
        if (d == null) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
        final s = d.summary;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              [if (s.email != null) s.email!, if (s.username.isNotEmpty) '@${s.username}'].join(' · '),
              style: const TextStyle(color: GlassTokens.textMuted),
            ),
            const SizedBox(height: 4),
            Text(
              'Last active ${formatWhen(s.lastActiveAt)} · last synced ${formatWhen(s.reportedAt)}',
              style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                GlassBadge(label: '${s.xp} XP', color: GlassTokens.accent),
                GlassBadge(label: '${s.streakDays}-day streak', color: GlassTokens.success),
                GlassBadge(label: '${s.lessonsCompleted} lessons', color: GlassTokens.text),
                GlassBadge(
                  label: s.quizAveragePercent == null ? 'No quizzes yet' : 'Quiz average ${s.quizAveragePercent}%',
                  color: GlassTokens.text,
                ),
                GlassBadge(label: '${d.vocabularyQuizzes} vocabulary quizzes', color: GlassTokens.text),
              ],
            ),
            const SizedBox(height: 16),
            const GlassSectionTitle('Modules'),
            const SizedBox(height: 8),
            for (final m in d.modules)
              _Bar(
                label: m.title,
                percent: (m.fraction * 100).round(),
                trailing: '${m.lessonsCompleted}/${m.lessonsTotal}'
                    '${m.bestQuizPercent == null ? '' : ' · best quiz ${m.bestQuizPercent}%'}',
              ),
            if (d.missedWords.isNotEmpty) ...[
              const SizedBox(height: 8),
              const GlassSectionTitle('Words to practise'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final w in d.missedWords)
                    GlassBadge(
                      label: '${w.word}${w.answer.isEmpty ? '' : ': ${w.answer}'} (${w.misses}×)',
                      color: GlassTokens.danger,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: GlassButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
            ),
          ],
        );
      },
    );
  }
}
