import 'dart:async';

import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../learnlite/learnlite_api.dart' show plainErrorText;
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'media_field.dart';
import 'quick_actions.dart';
import 'review_queue.dart';

enum _Filter { all, verified, pending, hidden }

enum _Sort { newest, subanen, english }

class DictionaryPage extends StatefulWidget {
  const DictionaryPage({super.key, required this.store, this.quickActions});

  final AdminStore store;

  /// Shortcuts from the shell's floating button.
  final QuickActionRequests? quickActions;

  @override
  State<DictionaryPage> createState() => _DictionaryPageState();
}

class _DictionaryPageState extends State<DictionaryPage> {
  late final _search = TextEditingController(text: widget.store.dictionaryQuery);
  Timer? _debounce;
  _Filter _filter = _Filter.all;
  _Sort _sort = _Sort.newest;
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    final s = widget.store;
    if (s.dictionary.data == null && !s.dictionary.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) s.loadDictionary();
      });
    }
    widget.quickActions?.addListener(_onQuickAction);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onQuickAction());
  }

  /// "Add dictionary entry" from the floating button.
  void _onQuickAction() {
    if (!mounted || !(widget.quickActions?.take(QuickAction.newDictionaryEntry) ?? false)) return;
    if (widget.store.can('dictionary.edit')) _openEditor();
  }

  @override
  void dispose() {
    widget.quickActions?.removeListener(_onQuickAction);
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => widget.store.loadDictionary(v.trim()));
  }

  static bool _inFilter(DictionaryEntry e, _Filter f) => switch (f) {
        _Filter.all => e.isActive,
        _Filter.verified => e.isActive && e.isVerified,
        _Filter.pending => e.isActive && !e.isVerified,
        _Filter.hidden => !e.isActive,
      };

  List<DictionaryEntry> _visible(List<DictionaryEntry> all) {
    final list = all.where((e) => _inFilter(e, _filter)).toList();
    int cmp(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    switch (_sort) {
      case _Sort.newest:
        break; // The server returns newest first.
      case _Sort.subanen:
        list.sort((a, b) => cmp(a.subanenWord, b.subanenWord));
      case _Sort.english:
        list.sort((a, b) => cmp(a.englishTranslation, b.englishTranslation));
    }
    return list;
  }

  Future<void> _run(DictionaryEntry e, Future<void> Function() action, String done) async {
    setState(() => _busy.add(e.id));
    try {
      await action();
      if (mounted) showGlassToast(context, done);
    } catch (err) {
      if (mounted) showGlassError(context, err);
    } finally {
      if (mounted) setState(() => _busy.remove(e.id));
    }
  }

  Future<void> _verify(DictionaryEntry e) async {
    if (e.source == null) {
      showGlassToast(
        context,
        'Add a source (who confirmed the word) before verifying.',
        color: GlassTokens.warning,
      );
      return _openEditor(e);
    }
    await _run(
      e,
      () => widget.store.updateEntry(e, {'is_verified': true}),
      '"${e.subanenWord}" marked verified',
    );
  }

  Future<void> _unverify(DictionaryEntry e) => _run(
        e,
        () => widget.store.updateEntry(e, {'is_verified': false}),
        '"${e.subanenWord}" set back to pending review',
      );

  Future<void> _hide(DictionaryEntry e) async {
    final ok = await confirmGlass(
      context,
      title: 'Hide entry',
      message: 'Hide "${e.subanenWord}" from learners? The entry stays on the server '
          'and can be restored from the Hidden filter.',
      confirmLabel: 'Hide',
      icon: Icons.visibility_off_outlined,
    );
    if (ok) await _run(e, () => widget.store.deactivateEntry(e), '"${e.subanenWord}" hidden');
  }

  Future<void> _restore(DictionaryEntry e) => _run(
        e,
        () => widget.store.updateEntry(e, {'is_active': true}),
        '"${e.subanenWord}" restored',
      );

  /// Active entries still waiting for a fluent speaker, oldest first.
  List<DictionaryEntry> get _pending => [
        for (final e in (widget.store.dictionary.data ?? const <DictionaryEntry>[]).reversed)
          if (e.isActive && !e.isVerified) e,
      ];

  Future<void> _openReview() async {
    DictionaryEntry? toEdit;
    await showGlassDialog<void>(
      context: context,
      title: 'Review pending words',
      maxWidth: 560,
      dismissible: false,
      content: Builder(
        builder: (dialogContext) => ReviewQueue(
          store: widget.store,
          entries: _pending,
          onEdit: (e) {
            toEdit = e;
            Navigator.of(dialogContext).pop();
          },
        ),
      ),
    );
    final entry = toEdit;
    if (entry != null && mounted) await _openEditor(entry);
  }

  Future<void> _openEditor([DictionaryEntry? entry]) async {
    final saved = await showGlassDialog<bool>(
      context: context,
      title: entry == null ? 'New dictionary entry' : 'Edit "${entry.subanenWord}"',
      maxWidth: 620,
      dismissible: false,
      content: _EntryEditor(store: widget.store, entry: entry),
    );
    if (saved == true && mounted) {
      showGlassToast(context, entry == null ? 'Entry added' : 'Entry saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final state = widget.store.dictionary;
        final narrow = MediaQuery.sizeOf(context).width < 700;
        return GlassPanel(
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
                      controller: _search,
                      hint: 'Search Subanen or English',
                      icon: Icons.search_rounded,
                      clearable: true,
                      onChanged: _onSearch,
                      onSubmitted: (v) {
                        _debounce?.cancel();
                        widget.store.loadDictionary(v.trim());
                      },
                    ),
                  ),
                  for (final f in _Filter.values)
                    GlassChip(
                      label: switch (f) {
                            _Filter.all => 'All',
                            _Filter.verified => 'Verified',
                            _Filter.pending => 'Pending review',
                            _Filter.hidden => 'Hidden',
                          } +
                          (state.data == null
                              ? ''
                              : ' ${state.data!.where((e) => _inFilter(e, f)).length}'),
                      selected: _filter == f,
                      onTap: () => setState(() => _filter = f),
                    ),
                  GlassSelectMenu<_Sort>(
                    value: _sort,
                    tooltip: 'Sort entries',
                    options: const [
                      (_Sort.newest, 'Newest first'),
                      (_Sort.subanen, 'Subanen A–Z'),
                      (_Sort.english, 'English A–Z'),
                    ],
                    onChanged: (v) => setState(() => _sort = v),
                  ),
                  if (widget.store.can('dictionary.verify') && _pending.isNotEmpty)
                    GlassButton(
                      label: 'Review ${_pending.length} pending',
                      icon: Icons.fact_check_outlined,
                      variant: GlassButtonVariant.ghost,
                      onPressed: _openReview,
                    ),
                  if (widget.store.can('dictionary.edit'))
                    GlassButton(
                      label: 'Add entry',
                      icon: Icons.add_rounded,
                      onPressed: () => _openEditor(),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (state.loading && state.data != null) const LinearProgressIndicator(minHeight: 2),
              Divider(color: GlassTokens.overlay.withValues(alpha: 0.12), height: 1),
              Expanded(child: _body(state)),
            ],
          ),
        );
      },
    );
  }

  Widget _body(Loadable<List<DictionaryEntry>> state) {
    final all = state.data;
    if (all == null) {
      if (state.error != null) {
        return GlassMessage(
          icon: Icons.cloud_off_rounded,
          color: GlassTokens.danger,
          title: 'Could not load the dictionary',
          message: state.error,
          action: GlassButton(
            label: 'Try again',
            icon: Icons.refresh_rounded,
            onPressed: () => widget.store.loadDictionary(),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final items = _visible(all);
    if (items.isEmpty) {
      return GlassMessage(
        icon: Icons.translate_rounded,
        title: all.isEmpty ? 'No entries found' : 'Nothing in this filter',
        message: all.isEmpty && widget.store.dictionaryQuery.isEmpty
            ? 'The server dictionary is empty. Add the first entry.'
            : 'Try another search or filter.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(top: 8),
      itemCount: items.length + 1,
      separatorBuilder: (_, _) => Divider(color: GlassTokens.overlay.withValues(alpha: 0.06), height: 1),
      itemBuilder: (_, i) {
        if (i == items.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              'Showing ${items.length} of ${all.length} loaded'
              '${all.length >= 500 ? ' (server limit 500 — search to narrow down)' : ''}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12),
            ),
          );
        }
        final e = items[i];
        final s = widget.store;
        final verify = s.can('dictionary.verify');
        final hide = s.can('dictionary.hide');
        return _EntryRow(
          entry: e,
          busy: _busy.contains(e.id),
          // Verifying needs a source; without edit rights the editor cannot add one.
          onVerify: verify && (e.source != null || s.can('dictionary.edit')) ? () => _verify(e) : null,
          onUnverify: verify ? () => _unverify(e) : null,
          onEdit: s.can('dictionary.edit') ? () => _openEditor(e) : null,
          onHide: hide ? () => _hide(e) : null,
          onRestore: hide ? () => _restore(e) : null,
        );
      },
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.busy,
    required this.onVerify,
    required this.onUnverify,
    required this.onEdit,
    required this.onHide,
    required this.onRestore,
  });

  final DictionaryEntry entry;
  final bool busy;

  /// Null when the role does not allow the action.
  final VoidCallback? onVerify;
  final VoidCallback? onUnverify;
  final VoidCallback? onEdit;
  final VoidCallback? onHide;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final tags = [?e.module, ?e.topic];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Row(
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
                      e.subanenWord,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: GlassTokens.accent),
                    ),
                    if (e.pronunciation != null)
                      Text('/${e.pronunciation}/', style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12)),
                    if (!e.isActive)
                      const GlassBadge(label: 'Hidden', color: GlassTokens.textMuted)
                    else
                      GlassBadge(
                        label: e.isVerified ? 'Verified' : 'Pending review',
                        color: e.isVerified ? GlassTokens.success : GlassTokens.warning,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  [e.englishTranslation, ?e.bisayaTranslation].join('  ·  '),
                  overflow: TextOverflow.ellipsis,
                ),
                if (tags.isNotEmpty || e.source != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    [...tags, if (e.source != null) 'Source: ${e.source}'].join('  ·  '),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 18),
              child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (!e.isActive) ...[
            if (onRestore != null)
              GlassButton(
                label: 'Restore',
                icon: Icons.restore_rounded,
                variant: GlassButtonVariant.ghost,
                onPressed: onRestore,
              ),
          ] else ...[
            if (e.isVerified && onUnverify != null)
              GlassIconButton(
                icon: Icons.remove_done_rounded,
                tooltip: 'Set back to pending review',
                onPressed: onUnverify,
              ),
            if (!e.isVerified && onVerify != null)
              GlassIconButton(
                icon: Icons.verified_outlined,
                tooltip: 'Mark verified',
                color: GlassTokens.success,
                onPressed: onVerify,
              ),
            if (onEdit != null) ...[
              const SizedBox(width: 8),
              GlassIconButton(icon: Icons.edit_outlined, tooltip: 'Edit', onPressed: onEdit),
            ],
            if (onHide != null) ...[
              const SizedBox(width: 8),
              GlassIconButton(
                icon: Icons.visibility_off_outlined,
                tooltip: 'Hide',
                color: GlassTokens.danger,
                onPressed: onHide,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _EntryEditor extends StatefulWidget {
  const _EntryEditor({required this.store, this.entry});

  final AdminStore store;
  final DictionaryEntry? entry;

  @override
  State<_EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<_EntryEditor> {
  static const _fields = [
    ('subanen_word', 'Subanen word *', 1),
    ('english_translation', 'English translation *', 1),
    ('bisaya_translation', 'Bisaya translation', 1),
    ('pronunciation', 'Pronunciation', 1),
    ('definition', 'Definition', 3),
    ('example_sentence', 'Example sentence', 2),
    ('module', 'Module', 1),
    ('topic', 'Topic', 1),
    ('source', 'Source (speaker or document that confirms it)', 1),
  ];

  final _formKey = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _c = {
    for (final (key, _, _) in _fields)
      key: TextEditingController(text: widget.entry?.textFields[key] ?? ''),
  };
  bool _verified = false;
  bool _saving = false;
  String? _error;
  late String? _audioUrl = widget.entry?.audioUrl;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _value(String key) {
    final v = _c[key]!.text.trim();
    return v.isEmpty ? null : v;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final entry = widget.entry;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (entry == null) {
        await widget.store.createEntry({
          for (final (key, _, _) in _fields) key: _value(key),
          'audio_url': _audioUrl,
          'is_verified': _verified,
          'is_active': true,
        });
      } else {
        final changes = <String, Object?>{
          for (final (key, _, _) in _fields)
            if (_value(key) != entry.textFields[key]) key: _value(key),
          if (_audioUrl != entry.audioUrl) 'audio_url': _audioUrl,
        };
        if (changes.isNotEmpty) await widget.store.updateEntry(entry, changes);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = plainErrorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.entry != null;
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (key, label, lines) in _fields) ...[
            GlassTextField(
              controller: _c[key],
              label: label,
              maxLines: lines,
              validator: label.endsWith('*')
                  ? (v) => (v == null || v.trim().isEmpty) ? 'Required' : null
                  : null,
            ),
            const SizedBox(height: 10),
          ],
          MediaField(
            store: widget.store,
            kind: MediaKind.audio,
            url: _audioUrl,
            vocabularyId: widget.entry?.id,
            onChanged: (url) => setState(() => _audioUrl = url),
          ),
          const SizedBox(height: 10),
          if (editing && widget.entry!.isVerified)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                'Changing any text sets this entry back to "Pending review" until it is verified again.',
                style: TextStyle(color: GlassTokens.warning, fontSize: 13),
              ),
            ),
          if (!editing && widget.store.can('dictionary.verify'))
            Row(
              children: [
                GlassSwitch(value: _verified, onChanged: (v) => setState(() => _verified = v)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Mark as verified by a fluent speaker (needs a source)',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          if (!editing && _verified && _value('source') == null)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Without a source the server saves the entry as "Pending review".',
                style: TextStyle(color: GlassTokens.warning, fontSize: 12),
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: GlassTokens.danger)),
          ],
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 10,
            children: [
              GlassButton(
                label: 'Cancel',
                variant: GlassButtonVariant.ghost,
                onPressed: _saving ? null : () => Navigator.of(context).pop(false),
              ),
              GlassButton(
                label: _saving ? 'Saving…' : 'Save entry',
                icon: Icons.check_rounded,
                onPressed: _saving ? null : _save,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
