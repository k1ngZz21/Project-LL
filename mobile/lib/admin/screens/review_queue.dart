import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../learnlite/learnlite_api.dart' show plainErrorText;
import '../glassy/glassy.dart';
import '../learnlite/models.dart';

/// Step through pending dictionary entries one at a time: a fluent speaker
/// (or whoever records their confirmation) enters the source once and
/// verifies, skips or opens each word for editing. Nothing is verified
/// without a source; the server enforces the same rule.
class ReviewQueue extends StatefulWidget {
  const ReviewQueue({super.key, required this.store, required this.entries, required this.onEdit});

  final AdminStore store;

  /// The pending entries, in the order they are reviewed.
  final List<DictionaryEntry> entries;

  /// Opens the full editor for an entry (closes the queue first).
  final ValueChanged<DictionaryEntry> onEdit;

  @override
  State<ReviewQueue> createState() => _ReviewQueueState();
}

class _ReviewQueueState extends State<ReviewQueue> {
  var _index = 0;
  var _verified = 0;
  var _skipped = 0;
  bool _busy = false;
  String? _error;
  late final _source = TextEditingController(text: _current?.source ?? '');
  final _sourceFocus = FocusNode();

  DictionaryEntry? get _current => _index < widget.entries.length ? widget.entries[_index] : null;

  bool get _canEditSource => widget.store.can('dictionary.edit');

  @override
  void dispose() {
    _source.dispose();
    _sourceFocus.dispose();
    super.dispose();
  }

  void _next() {
    setState(() {
      _index++;
      _error = null;
      // Keep the source typed for the batch; an entry's own source wins.
      final own = _current?.source;
      if (own != null) _source.text = own;
    });
  }

  void _skip() {
    _skipped++;
    _next();
  }

  Future<void> _verify() async {
    final entry = _current;
    if (entry == null || _busy) return;
    final source = _source.text.trim();
    if (source.isEmpty) {
      setState(() => _error = 'Enter who or what confirms this word before verifying.');
      _sourceFocus.requestFocus();
      return;
    }
    if (source != (entry.source ?? '') && !_canEditSource) {
      setState(() => _error = 'Your role cannot change the source. Skip this word or ask an editor.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.store.verifyWithSource(entry, source);
      _verified++;
      _next();
    } catch (e) {
      if (mounted) setState(() => _error = plainErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = _current;
    final total = widget.entries.length;
    if (entry == null) return _summary(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('Word ${_index + 1} of $total',
                style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13)),
            const Spacer(),
            GlassBadge(label: '$_verified verified', color: GlassTokens.success),
            const SizedBox(width: 6),
            GlassBadge(label: '$_skipped skipped', color: GlassTokens.textMuted),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: total == 0 ? 1 : _index / total,
            minHeight: 4,
            backgroundColor: GlassTokens.overlay.withValues(alpha: 0.08),
            color: GlassTokens.accent,
          ),
        ),
        const SizedBox(height: 16),
        AnimatedSwitcher(
          duration: GlassMotion.of(context, 220),
          child: _WordCard(key: ValueKey(entry.id), entry: entry),
        ),
        const SizedBox(height: 14),
        GlassTextField(
          controller: _source,
          focusNode: _sourceFocus,
          label: 'Source (speaker or document that confirms it)',
          icon: Icons.verified_user_outlined,
          enabled: !_busy,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _verify(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: GlassTokens.danger, fontSize: 13)),
        ],
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 10,
          children: [
            GlassButton(
              label: 'Stop',
              variant: GlassButtonVariant.ghost,
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
            ),
            if (widget.store.can('dictionary.edit'))
              GlassButton(
                label: 'Edit',
                icon: Icons.edit_outlined,
                variant: GlassButtonVariant.ghost,
                onPressed: _busy ? null : () => widget.onEdit(entry),
              ),
            GlassButton(
              label: 'Skip',
              icon: Icons.skip_next_rounded,
              variant: GlassButtonVariant.ghost,
              onPressed: _busy ? null : _skip,
            ),
            GlassButton(
              label: _busy ? 'Saving…' : 'Verify',
              icon: Icons.verified_rounded,
              onPressed: _busy ? null : _verify,
            ),
          ],
        ),
      ],
    );
  }

  Widget _summary(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.task_alt_rounded, size: 48, color: GlassTokens.success),
        const SizedBox(height: 12),
        const Text('Review finished', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(
          '$_verified verified · $_skipped skipped. Phones get the changes at their next sync.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: GlassTokens.textMuted),
        ),
        const SizedBox(height: 18),
        GlassButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}

class _WordCard extends StatelessWidget {
  const _WordCard({super.key, required this.entry});

  final DictionaryEntry entry;

  @override
  Widget build(BuildContext context) {
    Widget line(String label, String? value) => value == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '$label  ', style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13)),
              TextSpan(text: value),
            ])),
          );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        gradient: LinearGradient(
          colors: [
            GlassTokens.accent2.withValues(alpha: 0.18),
            GlassTokens.overlay.withValues(alpha: 0.03),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: GlassTokens.accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(entry.subanenWord,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: GlassTokens.accent)),
          if (entry.pronunciation != null)
            Text('/${entry.pronunciation}/', style: const TextStyle(color: GlassTokens.textMuted)),
          const SizedBox(height: 6),
          Text(entry.englishTranslation, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          line('Bisaya', entry.bisayaTranslation),
          line('Meaning', entry.definition),
          line('Example', entry.exampleSentence),
          line('Module', [entry.module, entry.topic].whereType<String>().join(' · ').ifEmptyNull),
          if (entry.audioUrl != null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Row(children: [
                Icon(Icons.graphic_eq_rounded, size: 16, color: GlassTokens.accent),
                SizedBox(width: 6),
                Text('Has a recording', style: TextStyle(fontSize: 13)),
              ]),
            ),
        ],
      ),
    );
  }
}

extension on String {
  String? get ifEmptyNull => isEmpty ? null : this;
}
