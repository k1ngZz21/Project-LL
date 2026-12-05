import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'lesson_preview.dart';
import 'media_field.dart';

enum _Filter { all, published, drafts }

enum _Sort { newest, title, lessons }

class ModulesPage extends StatefulWidget {
  const ModulesPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

class _ModulesPageState extends State<ModulesPage> {
  String _query = '';
  _Filter _filter = _Filter.all;
  _Sort _sort = _Sort.newest;
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    final s = widget.store;
    if (s.modules.data == null && !s.modules.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) s.loadModules();
      });
    }
  }

  bool _matchesQuery(LearnModule m) {
    final q = _query.trim().toLowerCase();
    return q.isEmpty || m.title.toLowerCase().contains(q) || m.description.toLowerCase().contains(q);
  }

  static bool _inFilter(LearnModule m, _Filter f) => switch (f) {
        _Filter.all => true,
        _Filter.published => m.isPublished,
        _Filter.drafts => !m.isPublished,
      };

  List<LearnModule> _visible(List<LearnModule> all) {
    final list = all.where((m) => _matchesQuery(m) && _inFilter(m, _filter)).toList();
    switch (_sort) {
      case _Sort.newest:
        break; // The server returns newest first.
      case _Sort.title:
        list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case _Sort.lessons:
        list.sort((a, b) => b.lessons.length.compareTo(a.lessons.length));
    }
    return list;
  }

  Future<void> _run(LearnModule m, Future<void> Function() action, String done) async {
    setState(() => _busy.add(m.id));
    try {
      await action();
      if (mounted) showGlassToast(context, done);
    } catch (e) {
      if (mounted) showGlassError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(m.id));
    }
  }

  Future<void> _togglePublished(LearnModule m, bool value) => _run(
        m,
        () => widget.store.setPublished(m, value),
        value ? '"${m.title}" is now published' : '"${m.title}" moved to drafts',
      );

  Future<void> _delete(LearnModule m) async {
    final ok = await confirmGlass(
      context,
      title: 'Delete module',
      message: 'Delete "${m.title}" and its ${m.lessons.length} lesson(s) from the server? '
          'This cannot be undone.',
      confirmLabel: 'Delete',
    );
    if (ok) await _run(m, () => widget.store.deleteModule(m), '"${m.title}" deleted');
  }

  Future<void> _openPreview(LearnModule module) => showGlassDialog<void>(
        context: context,
        title: module.title,
        maxWidth: 640,
        content: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: LessonPreview(store: widget.store, module: module),
        ),
      );

  Future<void> _openEditor([LearnModule? module]) async {
    final saved = await showGlassDialog<bool>(
      context: context,
      title: module == null ? 'New module' : 'Edit module',
      maxWidth: 680,
      dismissible: false,
      content: _ModuleEditor(store: widget.store, module: module),
    );
    if (saved == true && mounted) {
      showGlassToast(context, module == null ? 'Module created as a draft' : 'Module saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final state = widget.store.modules;
        final all = state.data;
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
                      hint: 'Search modules',
                      icon: Icons.search_rounded,
                      clearable: true,
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  for (final f in _Filter.values)
                    GlassChip(
                      label: switch (f) {
                            _Filter.all => 'All',
                            _Filter.published => 'Published',
                            _Filter.drafts => 'Drafts',
                          } +
                          (all == null
                              ? ''
                              : ' ${all.where((m) => _matchesQuery(m) && _inFilter(m, f)).length}'),
                      selected: _filter == f,
                      onTap: () => setState(() => _filter = f),
                    ),
                  GlassSelectMenu<_Sort>(
                    value: _sort,
                    tooltip: 'Sort modules',
                    options: const [
                      (_Sort.newest, 'Newest first'),
                      (_Sort.title, 'Title A–Z'),
                      (_Sort.lessons, 'Most lessons'),
                    ],
                    onChanged: (v) => setState(() => _sort = v),
                  ),
                  if (widget.store.can('modules.edit'))
                    GlassButton(
                      label: 'New module',
                      icon: Icons.add_rounded,
                      onPressed: () => _openEditor(),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(color: GlassTokens.overlay.withValues(alpha: 0.12), height: 1),
              Expanded(child: _body(state, all)),
            ],
          ),
        );
      },
    );
  }

  Widget _body(Loadable<List<LearnModule>> state, List<LearnModule>? all) {
    if (all == null) {
      if (state.error != null) {
        return GlassMessage(
          icon: Icons.cloud_off_rounded,
          color: GlassTokens.danger,
          title: 'Could not load modules',
          message: state.error,
          action: GlassButton(
            label: 'Try again',
            icon: Icons.refresh_rounded,
            onPressed: widget.store.loadModules,
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final items = _visible(all);
    if (items.isEmpty) {
      return GlassMessage(
        icon: Icons.menu_book_outlined,
        title: all.isEmpty ? 'No modules yet' : 'No modules match',
        message: all.isEmpty
            ? 'Create the first module. New modules start as drafts until you publish them.'
            : 'Try another search or filter.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(top: 12),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final m = items[i];
        final s = widget.store;
        return _ModuleRow(
          module: m,
          busy: _busy.contains(m.id),
          onPublish: s.can('modules.publish') ? (v) => _togglePublished(m, v) : null,
          onEdit: s.can('modules.edit') ? () => _openEditor(m) : null,
          onDelete: s.can('modules.delete') ? () => _delete(m) : null,
          onPreview: () => _openPreview(m),
        );
      },
    );
  }
}

class _ModuleRow extends StatelessWidget {
  const _ModuleRow({
    required this.module,
    required this.busy,
    required this.onPublish,
    required this.onEdit,
    required this.onDelete,
    required this.onPreview,
  });

  final LearnModule module;
  final bool busy;

  /// Null when the role does not allow the action.
  final ValueChanged<bool>? onPublish;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 720;
    final m = module;
    final meta = '${m.lessons.length} lesson${m.lessons.length == 1 ? '' : 's'}'
        '${m.quizCount > 0 ? ' · ${m.quizCount} quiz question${m.quizCount == 1 ? '' : 's'}' : ''}';
    final actions = busy
        ? const Padding(
            padding: EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: onPublish == null
                    ? 'Your role cannot publish modules'
                    : m.isPublished
                        ? 'Unpublish'
                        : 'Publish',
                child: GlassSwitch(value: m.isPublished, onChanged: onPublish),
              ),
              const SizedBox(width: 6),
              GlassIconButton(icon: Icons.visibility_outlined, tooltip: 'Preview', onPressed: onPreview),
              if (onEdit != null) ...[
                const SizedBox(width: 6),
                GlassIconButton(icon: Icons.edit_outlined, tooltip: 'Edit', onPressed: onEdit),
              ],
              if (onDelete != null) ...[
                const SizedBox(width: 8),
                GlassIconButton(
                  icon: Icons.delete_outline,
                  tooltip: 'Delete',
                  color: GlassTokens.danger,
                  onPressed: onDelete,
                ),
              ],
            ],
          );
    final decoration = BoxDecoration(
      color: GlassTokens.overlay.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
      border: Border.all(color: GlassTokens.overlay.withValues(alpha: 0.08)),
    );
    if (narrow) {
      // Phone: text gets the full width; actions sit on their own line.
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: decoration,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ModuleIcon(published: m.isPublished, size: 38),
                const SizedBox(width: 12),
                Expanded(child: _ModuleText(module: m, meta: meta)),
              ],
            ),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight, child: actions),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: decoration,
      child: Row(
        children: [
          _ModuleIcon(published: m.isPublished, size: 44),
          const SizedBox(width: 14),
          Expanded(child: _ModuleText(module: m, meta: meta)),
          const SizedBox(width: 10),
          actions,
        ],
      ),
    );
  }
}

class _ModuleIcon extends StatelessWidget {
  const _ModuleIcon({required this.published, required this.size});

  final bool published;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: published ? GlassTokens.accent2 : GlassTokens.overlay.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        Icons.menu_book_rounded,
        size: 20,
        color: published ? Colors.white : GlassTokens.textMuted,
      ),
    );
  }
}

class _ModuleText extends StatelessWidget {
  const _ModuleText({required this.module, required this.meta});

  final LearnModule module;
  final String meta;

  @override
  Widget build(BuildContext context) {
    final m = module;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(m.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            GlassBadge(
              label: m.isPublished ? 'Published' : 'Draft',
              color: m.isPublished ? GlassTokens.success : GlassTokens.warning,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          m.description,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13),
        ),
        const SizedBox(height: 4),
        Text(meta, style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12)),
      ],
    );
  }
}

class _ModuleEditor extends StatefulWidget {
  const _ModuleEditor({required this.store, this.module});

  final AdminStore store;
  final LearnModule? module;

  @override
  State<_ModuleEditor> createState() => _ModuleEditorState();
}

class _LessonFields {
  _LessonFields(this.draft)
      : title = TextEditingController(text: draft.title),
        content = TextEditingController(text: draft.content);

  final LessonDraft draft;
  final TextEditingController title;
  final TextEditingController content;

  LessonDraft build() => LessonDraft(
        title: title.text,
        content: content.text,
        extra: draft.extra,
      );

  void dispose() {
    title.dispose();
    content.dispose();
  }
}

class _ModuleEditorState extends State<_ModuleEditor> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.module?.title);
  late final _description = TextEditingController(text: widget.module?.description);
  late final List<_LessonFields> _lessons = [
    for (final l in widget.module?.lessons ?? [LessonDraft(title: '', content: '')]) _LessonFields(l),
  ];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    for (final l in _lessons) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.saveModule(
        id: widget.module?.id,
        title: _title.text,
        description: _description.text,
        lessons: [for (final l in _lessons) l.build()],
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _required(String? v, String what) => (v == null || v.trim().isEmpty) ? '$what is required' : null;

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassTextField(
            controller: _title,
            label: 'Module title',
            icon: Icons.title_rounded,
            validator: (v) => _required(v, 'Title'),
          ),
          const SizedBox(height: 12),
          GlassTextField(
            controller: _description,
            label: 'Description',
            maxLines: 3,
            validator: (v) => _required(v, 'Description'),
          ),
          const SizedBox(height: 20),
          GlassSectionTitle(
            'Lessons',
            subtitle: 'Quiz questions and media already on a lesson are kept when you save.',
            trailing: GlassButton(
              label: 'Add lesson',
              icon: Icons.add_rounded,
              variant: GlassButtonVariant.ghost,
              onPressed: () => setState(
                () => _lessons.add(_LessonFields(LessonDraft(title: '', content: ''))),
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < _lessons.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: GlassTokens.overlay.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
                  border: Border.all(color: GlassTokens.overlay.withValues(alpha: 0.1)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Lesson ${i + 1}',
                          style: const TextStyle(fontWeight: FontWeight.w700, color: GlassTokens.accent),
                        ),
                        if (_lessons[i].draft.quizCount > 0) ...[
                          const SizedBox(width: 8),
                          GlassBadge(
                            label: '${_lessons[i].draft.quizCount} quiz',
                            color: GlassTokens.textMuted,
                          ),
                        ],
                        const Spacer(),
                        if (_lessons.length > 1)
                          GlassIconButton(
                            icon: Icons.close_rounded,
                            tooltip: 'Remove lesson',
                            color: GlassTokens.danger,
                            onPressed: () => setState(() => _lessons.removeAt(i).dispose()),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    GlassTextField(
                      controller: _lessons[i].title,
                      label: 'Lesson title',
                      validator: (v) => _required(v, 'Lesson title'),
                    ),
                    const SizedBox(height: 10),
                    GlassTextField(
                      controller: _lessons[i].content,
                      label: 'Lesson content',
                      maxLines: 5,
                      validator: (v) => _required(v, 'Lesson content'),
                    ),
                    const SizedBox(height: 10),
                    for (final kind in MediaKind.values) ...[
                      MediaField(
                        key: ValueKey(('media', _lessons[i], kind)),
                        store: widget.store,
                        kind: kind,
                        url: _lessons[i].draft.extra[kind.lessonKey] as String?,
                        moduleId: widget.module?.id,
                        // Only lessons the server already has can be linked.
                        lessonIndex:
                            widget.module != null && i < widget.module!.lessons.length ? i : null,
                        onChanged: (url) => setState(() => _lessons[i].draft.extra[kind.lessonKey] = url),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                ),
              ),
            ),
          if (_error != null) ...[
            Text(_error!, style: const TextStyle(color: GlassTokens.danger)),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 4),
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
                label: _saving ? 'Saving…' : 'Save module',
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
