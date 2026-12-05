import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../app/responsive_layout.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/info_note.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/learnlite_progress_indicator.dart';
import '../../widgets/section_header.dart';
import '../auth/auth_gateway.dart';
import '../content/content_gateway.dart';
import 'lesson_screen.dart';

/// A tappable tool shortcut shown on the Lessons screen (Dictionary,
/// Offline downloads). At least 56 px tall, so it is an easy touch target.
class ModulesScreen extends StatefulWidget {
  const ModulesScreen({
    required this.gateway,
    required this.onProgressChanged,
    this.onModuleSelected,
    this.onOpenDictionary,
    this.onOpenDownloads,
    super.key,
  });

  final AuthGateway gateway;
  final VoidCallback onProgressChanged;
  final ValueChanged<LearningModule>? onModuleSelected;

  /// Opens the Dictionary. When null, the tool card is hidden.
  final VoidCallback? onOpenDictionary;

  /// Opens Offline downloads. When null, the tool card is hidden.
  final VoidCallback? onOpenDownloads;

  @override
  State<ModulesScreen> createState() => _ModulesScreenState();
}

class _ModulesScreenState extends State<ModulesScreen> {
  final _searchController = TextEditingController();
  Timer? _searchTimer;
  late Future<List<LearningModule>> _modulesFuture;
  late Future<String?> _syncNoticeFuture;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _modulesFuture = widget.gateway.fetchModules();
    _syncNoticeFuture = _loadSyncNotice(_modulesFuture);
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _searchChanged(String value) {
    _searchTimer?.cancel();
    _searchTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _search = value.trim();
        _modulesFuture = widget.gateway.fetchModules(search: _search);
        _syncNoticeFuture = _loadSyncNotice(_modulesFuture);
      });
    });
  }

  Future<void> _refresh() async {
    final future = widget.gateway.fetchModules(search: _search);
    setState(() {
      _modulesFuture = future;
      _syncNoticeFuture = _loadSyncNotice(future);
    });
    await future;
  }

  Future<String?> _loadSyncNotice(
    Future<List<LearningModule>> modulesFuture,
  ) async {
    try {
      await modulesFuture;
    } on AuthFailure {
      // The module list presents its own error or offline-cache state.
    }
    final gateway = widget.gateway;
    if (gateway is OfflineSyncStatusGateway) {
      return (gateway as OfflineSyncStatusGateway).offlineSyncNotice();
    }
    return null;
  }

  Future<void> _openModule(LearningModule module) async {
    try {
      final detail = await widget.gateway.fetchModule(module.id);
      if (!mounted) return;
      final updated = await Navigator.of(context).push<LearningModule>(
        MaterialPageRoute(
          builder: (_) =>
              ModuleDetailScreen(gateway: widget.gateway, module: detail),
        ),
      );
      if (updated != null) {
        widget.onProgressChanged();
        await _refresh();
      }
    } on AuthFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = ResponsiveLayout.horizontalPadding(
          constraints.maxWidth,
        );
        return FutureBuilder<List<LearningModule>>(
          future: _modulesFuture,
          builder: (context, snapshot) {
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  26,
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
                          const SectionHeader(
                            title: 'Learning Modules',
                            subtitle: 'Explore available language and culture lessons.',
                          ),
                          const SizedBox(height: AppSpace.md),
                          const InfoNote(
                            icon: Icons.offline_pin_outlined,
                            message:
                                'Lessons stored on this device work offline.',
                          ),
                          FutureBuilder<String?>(
                            future: _syncNoticeFuture,
                            builder: (context, notice) {
                              if (notice.data == null) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(
                                  top: AppSpace.sm,
                                ),
                                child: InfoNote(
                                  icon: Icons.sync_problem_rounded,
                                  tone: InfoNoteTone.danger,
                                  message: notice.data!,
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: AppSpace.lg),
                          TextField(
                            controller: _searchController,
                            onChanged: _searchChanged,
                            decoration: InputDecoration(
                              hintText: 'Search modules',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _searchController.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear search',
                                      onPressed: () {
                                        _searchController.clear();
                                        _searchChanged('');
                                      },
                                      icon: const Icon(Icons.close),
                                    ),
                            ),
                          ),
                          const SizedBox(height: AppSpace.lg),
                          if (snapshot.connectionState ==
                              ConnectionState.waiting)
                            const LoadingCard(height: 150)
                          else if (snapshot.hasError)
                            _LoadError(
                              onRetry: () {
                                setState(() {
                                  _modulesFuture = widget.gateway.fetchModules(
                                    search: _search,
                                  );
                                  _syncNoticeFuture = _loadSyncNotice(
                                    _modulesFuture,
                                  );
                                });
                              },
                            )
                          else if ((snapshot.data ?? []).isEmpty)
                            EmptyState(
                              icon: Icons.auto_stories_outlined,
                              title: _search.isEmpty
                                  ? 'No learning modules yet'
                                  : 'No modules found',
                              message: _search.isEmpty
                                  ? 'New modules will appear here after approved learning content is uploaded.'
                                  : 'Try a different search.',
                            )
                          else ...[
                            for (
                              var index = 0;
                              index < snapshot.data!.length;
                              index++
                            ) ...[
                              _ModuleCard(
                                number: index + 1,
                                module: snapshot.data![index],
                                showProgress: true,
                                onTap: () => _openModule(snapshot.data![index]),
                              ),
                              if (index < snapshot.data!.length - 1)
                                const SizedBox(height: AppSpace.md),
                            ],
                          ],
                          if (widget.onOpenDictionary != null ||
                              widget.onOpenDownloads != null) ...[
                            const SizedBox(height: AppSpace.xl),
                            const SectionHeader(title: 'Study tools'),
                            const SizedBox(height: AppSpace.sm),
                            LearnLiteCard(
                              padding: EdgeInsets.zero,
                              child: Column(
                                children: [
                                  if (widget.onOpenDictionary != null)
                                    _ToolRow(
                                      key: const ValueKey(
                                        'lessons-open-dictionary',
                                      ),
                                      icon: Icons.translate_rounded,
                                      label: 'Dictionary',
                                      caption: 'Search Subanen words',
                                      onTap: widget.onOpenDictionary!,
                                    ),
                                  if (widget.onOpenDictionary != null &&
                                      widget.onOpenDownloads != null)
                                    const Divider(indent: 56),
                                  if (widget.onOpenDownloads != null)
                                    _ToolRow(
                                      key: const ValueKey(
                                        'lessons-open-downloads',
                                      ),
                                      icon: Icons.download_for_offline_outlined,
                                      label: 'Offline downloads',
                                      caption:
                                          'Save content packs to this phone',
                                      onTap: widget.onOpenDownloads!,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.number,
    required this.module,
    required this.showProgress,
    required this.onTap,
  });

  final int number;
  final LearningModule module;
  final bool showProgress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final progress = module.lessonCount == 0
        ? 0.0
        : module.completedLessons / module.lessonCount;
    final status = module.completedLessons == module.lessonCount
        ? 'Completed'
        : module.completedLessons > 0
        ? 'In progress'
        : 'Not started';
    final textTheme = Theme.of(context).textTheme;
    final isComplete =
        module.lessonCount > 0 && module.completedLessons == module.lessonCount;
    return Semantics(
      button: true,
      child: LearnLiteCard(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.md,
          AppSpace.lg,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ModuleNumberTile(number: number),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(module.title, style: textTheme.titleMedium),
                  if (module.description.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      module.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpace.md),
                  if (showProgress) ...[
                    LearnLiteProgressIndicator(
                      progress: progress,
                      minHeight: 6,
                    ),
                    const SizedBox(height: AppSpace.sm),
                  ],
                  // Wraps at large text sizes instead of overflowing.
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpace.sm,
                    runSpacing: AppSpace.xs,
                    children: [
                      Text(
                        showProgress
                            ? '${module.completedLessons} of ${module.lessonCount} lessons'
                            : '${module.lessonCount} ${module.lessonCount == 1 ? 'lesson' : 'lessons'}',
                        style: textTheme.labelMedium?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                      if (showProgress)
                        StatusPill(
                          icon: isComplete
                              ? Icons.check_circle_rounded
                              : module.completedLessons > 0
                              ? Icons.timelapse_rounded
                              : null,
                          label: status,
                          tone: isComplete
                              ? IconBadgeTone.dark
                              : module.completedLessons > 0
                              ? IconBadgeTone.red
                              : IconBadgeTone.cream,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.xs),
            const ExcludeSemantics(
              child: Icon(Icons.chevron_right_rounded, color: AppColors.gray),
            ),
          ],
        ),
      ),
    );
  }
}

/// The module number on a flat red tile.
class _ModuleNumberTile extends StatelessWidget {
  const _ModuleNumberTile({required this.number});

  final int number;

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppColors.primary,
      borderRadius: BorderRadius.circular(AppRadius.sm),
    ),
    child: Text(
      '$number',
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(color: AppColors.white),
    ),
  );
}

/// A tool link inside the Study tools panel.
class _ToolRow extends StatelessWidget {
  const _ToolRow({
    required this.icon,
    required this.label,
    required this.caption,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final String caption;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    // Its own Material so the ripple shows on the white panel.
    type: MaterialType.transparency,
    child: ListTile(
      onTap: onTap,
      minVerticalPadding: AppSpace.md,
      leading: Icon(icon, color: AppColors.primary),
      title: Text(label),
      subtitle: Text(caption),
      trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.gray),
    ),
  );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Modules could not be loaded',
          message: 'Check your connection and try again.',
        ),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    );
  }
}

class ModuleDetailScreen extends StatefulWidget {
  const ModuleDetailScreen({
    required this.gateway,
    required this.module,
    super.key,
  });

  final AuthGateway gateway;
  final LearningModule module;

  @override
  State<ModuleDetailScreen> createState() => _ModuleDetailScreenState();
}

class _ModuleDetailScreenState extends State<ModuleDetailScreen> {
  late LearningModule _module;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _module = widget.module;
  }

  Future<void> _openLesson(ModuleLesson lesson) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final updated = await widget.gateway.startModuleLesson(
        _module.id,
        lesson.index,
      );
      if (!mounted) return;
      setState(() => _module = updated);
      final activeLesson = updated.lessons[lesson.index];
      final completedModule = await Navigator.of(context).push<LearningModule>(
        MaterialPageRoute(
          builder: (_) => ModuleLessonScreen(
            gateway: widget.gateway,
            module: updated,
            lesson: activeLesson,
          ),
        ),
      );
      if (completedModule != null && mounted) {
        setState(() => _module = completedModule);
      }
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _closeModule() => Navigator.of(context).pop(_module);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_module.title),
        leading: IconButton(
          tooltip: 'Back to modules',
          onPressed: _closeModule,
          icon: const Icon(Icons.arrow_back),
        ),
        bottom: weaveAppBarBottom,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
        children: [
          _ModuleHeroCard(module: _module),
          const SizedBox(height: 24),
          const SectionHeader(title: 'Lessons'),
          const SizedBox(height: 12),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _errorMessage!,
                style: const TextStyle(
                  color: AppColors.danger,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator(),
            ),
          for (final lesson in _module.lessons)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _LessonRow(
                lesson: lesson,
                isResume:
                    !lesson.completed &&
                    _module.lastLessonIndex == lesson.index,
                onTap: _isLoading ? null : () => _openLesson(lesson),
              ),
            ),
        ],
      ),
    );
  }
}

/// The dark module header: title, description and overall progress.
class _ModuleHeroCard extends StatelessWidget {
  const _ModuleHeroCard({required this.module});

  final LearningModule module;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final progress = module.lessonCount == 0
        ? 0.0
        : (module.completedLessons / module.lessonCount).clamp(0.0, 1.0);
    return LearnLiteCard(
      backgroundColor: AppColors.charcoal,
      padding: const EdgeInsets.all(AppSpace.xl - 4),
      elevated: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            module.title,
            style: textTheme.headlineSmall?.copyWith(color: AppColors.white),
          ),
          if (module.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              module.description,
              style: textTheme.bodyMedium?.copyWith(
                color: AppColors.white.withValues(alpha: 0.78),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                '${module.completedLessons} of ${module.lessonCount} lessons',
                style: textTheme.labelLarge?.copyWith(color: AppColors.white),
              ),
              const Spacer(),
              Text(
                '${(progress * 100).round()}%',
                style: textTheme.labelLarge?.copyWith(color: AppColors.gold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LearnLiteProgressIndicator(
            progress: progress,
            color: AppColors.gold,
            backgroundColor: AppColors.white.withValues(alpha: 0.12),
          ),
        ],
      ),
    );
  }
}

/// One lesson in a module: a step marker, the title and its status.
class _LessonRow extends StatelessWidget {
  const _LessonRow({
    required this.lesson,
    required this.isResume,
    required this.onTap,
  });

  final ModuleLesson lesson;
  final bool isResume;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final status = lesson.completed
        ? 'Completed'
        : isResume
        ? 'Resume'
        : 'Available';
    return LearnLiteCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
      borderColor: isResume ? AppColors.primary.withValues(alpha: 0.4) : null,
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: lesson.completed
                  ? AppColors.primary
                  : isResume
                  ? AppColors.lightPink
                  : AppColors.creamSecondary,
              shape: BoxShape.circle,
            ),
            child: lesson.completed
                ? const Icon(
                    Icons.check_rounded,
                    color: AppColors.white,
                    size: 22,
                  )
                : Text(
                    '${lesson.index + 1}',
                    style: TextStyle(
                      color: isResume ? AppColors.primary : AppColors.inkSoft,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(lesson.title, style: textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  status,
                  style: textTheme.labelMedium?.copyWith(
                    color: lesson.completed || isResume
                        ? AppColors.primary
                        : AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            isResume || !lesson.completed
                ? Icons.play_circle_fill_rounded
                : Icons.chevron_right_rounded,
            color: isResume ? AppColors.primary : AppColors.gray,
            size: isResume || !lesson.completed ? 30 : 24,
          ),
        ],
      ),
    );
  }
}
