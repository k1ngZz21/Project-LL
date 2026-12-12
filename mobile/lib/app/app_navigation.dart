import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../core/app_log.dart';
import '../core/connectivity/connectivity_monitor.dart';
import '../core/learner_backup_sync.dart';
import '../core/learning_experience/experience_strings.dart';
import '../core/learning_experience/learning_experience.dart';
import '../core/learning_snapshot.dart';
import '../core/server_content_sync.dart';
import '../core/vocabulary_context.dart';
import '../features/auth/auth_gateway.dart';
import '../features/auth/avatar_creation_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/dashboard/progress_screen.dart';
import '../features/help/learning_help.dart';
import '../features/content/content_gateway.dart';
import '../features/content/dictionary_screen.dart';
import '../features/content/local_vocabulary.dart';
import '../features/content/local_vocabulary_screen.dart';
import '../features/content/offline_content_screen.dart';
import '../features/modules/lesson_screen.dart';
import '../features/modules/modules_screen.dart';
import '../features/profile/avatar_screen.dart';
import '../features/rewards/rewards_screen.dart';
import '../features/tutor/tutor_chat_store.dart';
import '../features/tutor/tutor_gateway.dart';
import '../features/tutor/tutor_home_screen.dart';
import '../features/tutor/tutor_learning_service.dart';
import '../features/connectivity/connectivity_status.dart';
import '../features/content/vocabulary_practice_screen.dart';
import '../widgets/decorative_border.dart';
import '../widgets/empty_state.dart';
import '../widgets/learnlite_brand_mark.dart';
import 'app_colors.dart';
import 'app_theme.dart';
import '../core/localization/app_language.dart';

enum AppDestination { home, learn, quiz, progress, profile }

class AppShell extends StatefulWidget {
  const AppShell({
    required this.profile,
    required this.authGateway,
    this.onProfileUpdated,
    this.onSignOut,
    super.key,
  });

  final LearnerProfile profile;
  final AuthGateway authGateway;
  final ValueChanged<LearnerProfile>? onProfileUpdated;
  final Future<void> Function()? onSignOut;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late AppDestination _destination;
  late LearnerProfile _profile;
  bool _isOpeningLearning = false;

  @override
  void initState() {
    super.initState();
    _destination = AppDestination.home;
    _profile = widget.profile;
    _syncServerContentQuietly();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _noteMissingBackup());
  }

  ConnectivityMonitor? _connectivity;
  Reachability? _lastServerReachability;
  Reachability? _lastInternetReachability;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final monitor = ConnectivityScope.maybeOf(context);
    if (monitor == _connectivity) return;
    _connectivity?.removeListener(_connectivityChanged);
    _connectivity = monitor?..addListener(_connectivityChanged);
    _lastServerReachability = monitor?.snapshot.classroomServer;
    _lastInternetReachability = monitor?.snapshot.internet;
  }

  /// When the classroom computer answers again after not answering, new
  /// lessons are fetched (still at most every 30 minutes, see
  /// [_syncServerContentQuietly]). The first check at start does not count:
  /// [initState] already syncs.
  void _connectivityChanged() {
    final server = _connectivity?.snapshot.classroomServer;
    final cameBack =
        server == Reachability.reachable &&
        _lastServerReachability == Reachability.unreachable;
    _lastServerReachability = server;
    if (cameBack) _syncServerContentQuietly();

    // Back online: send changes saved offline and fetch progress made on
    // the account's other devices.
    final internet = _connectivity?.snapshot.internet;
    final internetBack =
        internet == Reachability.reachable &&
        _lastInternetReachability == Reachability.unreachable;
    _lastInternetReachability = internet;
    if (internetBack) _syncLearnerBackupQuietly(force: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final gateway = widget.authGateway;
    if (gateway is! LearnerBackupSyncProvider) return;
    switch (state) {
      case AppLifecycleState.resumed:
        _syncLearnerBackupQuietly();
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        // The app may be closed next: save pending changes online now.
        (gateway as LearnerBackupSyncProvider).flushLearnerBackup();
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        break;
    }
  }

  /// Syncs the learner's online backup; when progress from another device
  /// arrived, the profile and the open tab show it.
  Future<void> _syncLearnerBackupQuietly({bool force = false}) async {
    final gateway = widget.authGateway;
    if (gateway is! LearnerBackupSyncProvider) return;
    final changed = await (gateway as LearnerBackupSyncProvider)
        .refreshLearnerBackup(force: force);
    if (!changed || !mounted) return;
    setState(() => _contentVersion++);
    await _refreshProfileQuietly();
  }

  /// Says once, quietly, when the account's progress from other devices
  /// could not be loaded (offline at sign-in). It loads later by itself.
  void _noteMissingBackup() {
    final gateway = widget.authGateway;
    if (!mounted ||
        gateway is! LearnerBackupSyncProvider ||
        !(gateway as LearnerBackupSyncProvider).learnerBackupRestorePending) {
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: TrText(
          'Progress from your other devices has not loaded yet. It will load when you are back online.',
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivity?.removeListener(_connectivityChanged);
    super.dispose();
  }

  bool _syncingContent = false;

  /// Bumped after a server sync changed content, so the open tab reloads.
  int _contentVersion = 0;

  /// Downloads new lessons and dictionary entries from the classroom server
  /// in the background (at most every 30 minutes). Offline or unconfigured
  /// devices are left as they are, without an error.
  Future<void> _syncServerContentQuietly() async {
    final gateway = widget.authGateway;
    if (gateway is! ContentSyncProvider || _syncingContent) return;
    _syncingContent = true;
    final ContentSyncResult? result;
    try {
      result = await (gateway as ContentSyncProvider).contentSync.syncIfDue();
    } finally {
      _syncingContent = false;
    }
    if (result == null || !mounted) return;
    final c = result.counts;
    if (c.modules + c.entries + c.unpublishedModules + c.hiddenEntries == 0) {
      return;
    }
    setState(() => _contentVersion++);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(result.localizedSummary(context.tr))),
    );
  }

  /// Reloads XP, level, streak and lessons from the device database without
  /// interrupting the learner if it fails (the last values stay on screen).
  Future<void> _refreshProfileQuietly() async {
    try {
      final updated = await widget.authGateway.fetchProfile();
      if (mounted) setState(() => _profile = updated);
    } on Object catch (error) {
      appLog('LearnLite: profile refresh skipped: $error');
    }
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.profile != oldWidget.profile) _profile = widget.profile;
  }

  void _selectDestination(AppDestination destination) {
    setState(() => _destination = destination);
    // Lessons and quizzes taken from any tab change XP and streaks, so the
    // tabs that show them read the latest saved values.
    if (destination == AppDestination.home ||
        destination == AppDestination.progress ||
        destination == AppDestination.profile) {
      _refreshProfileQuietly();
    }
  }

  /// The tab a learner starts on.
  AppDestination get _rootDestination => AppDestination.home;

  @override
  Widget build(BuildContext context) {
    // System Back on a secondary tab returns to the first tab instead of
    // closing the app; Back on the first tab leaves as usual.
    return PopScope(
      canPop: _destination == _rootDestination,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectDestination(_rootDestination);
      },
      child: _buildShell(context),
    );
  }

  Widget _buildShell(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.darkBackground,
        foregroundColor: AppColors.gold,
        titleTextStyle: const TextStyle(
          fontFamily: AppTheme.fontFamily,
          color: AppColors.gold,
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
        title: const Row(
          children: [
            LearnLiteBrandMark(size: 32),
            SizedBox(width: 10),
            Flexible(child: Text('LearnLite', overflow: TextOverflow.ellipsis)),
          ],
        ),
        bottom: weaveAppBarBottom,
        actions: [
          const Center(child: ConnectionStatusChip()),
          // Easy Mode only: Standard keeps its existing app bar.
          if (LearningExperienceScope.isEasy(context))
            IconButton(
              key: const ValueKey('app-help'),
              tooltip: ExperienceStrings.of(context).helpTooltip,
              onPressed: () => showLearningHelp(context),
              style: IconButton.styleFrom(foregroundColor: AppColors.gold),
              icon: const Icon(Icons.help_outline_rounded),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: IconButton(
              tooltip: context.tr('Open AI Tutor'),
              onPressed: _openTutor,
              style: IconButton.styleFrom(foregroundColor: AppColors.gold),
              icon: const Icon(Icons.forum_outlined),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: MediaQuery.maybeDisableAnimationsOf(context) ?? false
              ? Duration.zero
              : const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          // Every page fills the body, so during a crossfade the old and
          // new page line up at the top instead of being centred by their
          // own heights (two greetings apart on tall screens).
          layoutBuilder: (current, previous) =>
              Stack(fit: StackFit.expand, children: [...previous, ?current]),
          child: KeyedSubtree(
            key: ValueKey((_destination, _contentVersion)),
            child: _buildDestination(context),
          ),
        ),
      ),
      bottomNavigationBar: LearnLiteNavigationBar(
        destination: _destination,
        onDestinationSelected: _selectDestination,
      ),
    );
  }

  Widget _buildDestination(BuildContext context) {
    return switch (_destination) {
      AppDestination.home => DashboardScreen(
        snapshot: LearningSnapshot(
          fullName: _profile.fullName,
          username: _profile.username,
          nickname: _profile.nickname,
          avatarUrl: null,
          avatarId: _profile.avatarId,
          userLevel: _profile.userLevel,
          xp: _profile.xp,
          streak: _profile.streak,
          completedLessons: _profile.completedLessons,
        ),
        gateway: widget.authGateway,
        onOpenModules: () => _selectDestination(AppDestination.learn),
        onContinueLearning: _continueLearning,
        onOpenRewards: _openRewards,
        onOpenVocabulary: _openVocabularyReference,
        onOpenQuiz: () => _selectDestination(AppDestination.quiz),
        onOpenProgress: () => _selectDestination(AppDestination.progress),
        onOpenDictionary: _openDictionary,
        onOpenTutor: _openTutor,
        onOpenHelp: () => showLearningHelp(context),
      ),
      AppDestination.learn => ModulesScreen(
        key: const ValueKey(AppDestination.learn),
        gateway: widget.authGateway,
        onProgressChanged: _reloadProfile,
        onOpenDictionary: _openDictionary,
        onOpenDownloads: _openDownloads,
      ),
      AppDestination.quiz => _buildQuiz(),
      AppDestination.progress => ProgressScreen(
        snapshot: _learningSnapshot,
        gateway: widget.authGateway,
        onOpenRewards: _openRewards,
      ),
      AppDestination.profile => _buildProfile(),
    };
  }

  LearningSnapshot get _learningSnapshot => LearningSnapshot(
    fullName: _profile.fullName,
    username: _profile.username,
    nickname: _profile.nickname,
    avatarUrl: null,
    avatarId: _profile.avatarId,
    userLevel: _profile.userLevel,
    xp: _profile.xp,
    streak: _profile.streak,
    completedLessons: _profile.completedLessons,
  );

  Widget _buildQuiz() {
    final gateway = widget.authGateway;
    if (gateway is! DictionaryGateway) {
      return _emptyPage(
        icon: Icons.quiz_outlined,
        title: 'Quiz unavailable',
        message: 'Vocabulary practice is not configured.',
      );
    }
    return VocabularyPracticeScreen(
      gateway: gateway as DictionaryGateway,
      startInQuiz: true,
      showAppBar: false,
    );
  }

  Widget _buildProfile() {
    return AvatarScreen(
      key: const ValueKey(AppDestination.profile),
      profile: _profile,
      gateway: widget.authGateway,
      onEditNickname: _editAvatar,
      onEditCharacter: () => _editAvatar(startEditing: true),
      onOpenRewards: _openRewards,
      onSignOut: widget.onSignOut,
    );
  }

  Widget _buildDictionary() {
    final gateway = widget.authGateway;
    if (gateway is! DictionaryGateway) {
      return _emptyPage(
        icon: Icons.menu_book_outlined,
        title: 'Dictionary unavailable',
        message: 'Dictionary services are not configured.',
      );
    }
    return DictionaryScreen(gateway: gateway as DictionaryGateway);
  }

  void _openDictionary() {
    _openToolPage(title: 'Dictionary', child: _buildDictionary());
  }

  void _openDownloads() {
    _openToolPage(title: 'Offline downloads', child: _buildDownloads());
  }

  void _openVocabularyReference() {
    final gateway = widget.authGateway;
    if (gateway is! DictionaryGateway) {
      _openDictionary();
      return;
    }
    _openToolPage(
      title: 'Offline Vocabulary Reference',
      child: LocalVocabularyScreen(gateway: gateway as DictionaryGateway),
    );
  }

  void _openToolPage({required String title, required Widget child}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: TrText(title), bottom: weaveAppBarBottom),
          body: SafeArea(child: child),
        ),
      ),
    );
  }

  Future<void> _continueLearning(LearningModule module) async {
    if (_isOpeningLearning) return;
    setState(() => _isOpeningLearning = true);
    try {
      final latestModule = await widget.authGateway.fetchModule(module.id);
      if (!mounted) return;
      if (latestModule.lessons.isEmpty) {
        _selectDestination(AppDestination.learn);
        return;
      }

      final nextLessonIndex = latestModule.lessons.indexWhere(
        (lesson) => !lesson.completed,
      );
      final lastLessonIndex = latestModule.lastLessonIndex;
      final canResumeLastLesson =
          lastLessonIndex != null &&
          lastLessonIndex >= 0 &&
          lastLessonIndex < latestModule.lessons.length &&
          !latestModule.lessons[lastLessonIndex].completed;
      final lessonIndex = canResumeLastLesson
          ? lastLessonIndex
          : nextLessonIndex >= 0
          ? nextLessonIndex
          : (lastLessonIndex != null &&
                lastLessonIndex >= 0 &&
                lastLessonIndex < latestModule.lessons.length)
          ? lastLessonIndex
          : 0;
      final startedModule = await widget.authGateway.startModuleLesson(
        latestModule.id,
        lessonIndex,
      );
      if (!mounted) return;
      final updatedModule = await Navigator.of(context).push<LearningModule>(
        MaterialPageRoute(
          builder: (_) => ModuleLessonScreen(
            gateway: widget.authGateway,
            module: startedModule,
            lesson: startedModule.lessons[lessonIndex],
          ),
        ),
      );
      if (updatedModule != null && mounted) await _reloadProfile();
    } on AuthFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: TrText(error.message)));
      }
    } finally {
      if (mounted) setState(() => _isOpeningLearning = false);
    }
  }

  Widget _buildDownloads() {
    final gateway = widget.authGateway;
    if (gateway is! DictionaryGateway) {
      return _emptyPage(
        icon: Icons.download_for_offline_outlined,
        title: 'Downloads unavailable',
        message: 'Offline content services are not configured.',
      );
    }
    return OfflineContentScreen(gateway: gateway as DictionaryGateway);
  }

  void _openRewards() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: const TrText('Badges & Certificates'),
            bottom: weaveAppBarBottom,
          ),
          body: RewardsScreen(gateway: widget.authGateway),
        ),
      ),
    );
  }

  /// Looks up workbook words for Tutor questions. The catalog is read from
  /// the device once per Tutor visit, not again for every question; a failed
  /// read is retried on the next question.
  Future<List<LocalVocabularyEntry>> Function(String) _cachedVocabularyLookup(
    DictionaryGateway dictionary,
  ) {
    Future<List<LocalVocabularyEntry>>? entries;
    return (question) async {
      entries ??= dictionary.localVocabulary().then(
        (catalog) => [...catalog.vocabulary, ...catalog.starterList],
      );
      try {
        return relevantVocabulary(question, await entries!);
      } on Object {
        entries = null;
        rethrow;
      }
    };
  }

  void _openTutor() {
    final gateway = widget.authGateway;
    final tokens = gateway is TutorTokenProvider
        ? gateway as TutorTokenProvider
        : null;
    final tokenProvider = tokens?.tutorIdToken;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TutorHomeScreen(
          service: TutorLearningService(
            auth: gateway,
            dictionary: gateway is DictionaryGateway
                ? gateway as DictionaryGateway
                : null,
          ),
          idTokenProvider: tokenProvider,
          refreshIdTokenProvider: tokens == null
              ? null
              : () => tokens.tutorIdToken(forceRefresh: true),
          onProgressChanged: _refreshProfileQuietly,
          chatStore: gateway is TutorChatStore
              ? gateway as TutorChatStore
              : null,
          vocabularyLookup: gateway is DictionaryGateway
              ? _cachedVocabularyLookup(gateway as DictionaryGateway)
              : null,
        ),
      ),
    );
  }

  Future<void> _editAvatar({bool startEditing = false}) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AvatarCreationScreen(
          profile: _profile,
          authGateway: widget.authGateway,
          startEditing: startEditing,
          onSaved: (updated) {
            setState(() => _profile = updated);
            widget.onProfileUpdated?.call(updated);
            Navigator.of(context).pop();
          },
          // Save Character keeps the editor open; the profile behind it
          // shows the new look straight away.
          onCharacterSaved: (updated) {
            setState(() => _profile = updated);
            widget.onProfileUpdated?.call(updated);
          },
        ),
      ),
    );
  }

  Future<void> _reloadProfile() async {
    try {
      final updated = await widget.authGateway.fetchProfile();
      if (mounted) setState(() => _profile = updated);
      widget.onProfileUpdated?.call(updated);
    } on AuthFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: TrText(error.message)));
      }
    }
  }

  Widget _emptyPage({
    required IconData icon,
    required String title,
    required String message,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: EmptyState(icon: icon, title: title, message: message),
      ),
    );
  }
}

class LearnLiteNavigationBar extends StatelessWidget {
  const LearnLiteNavigationBar({
    required this.destination,
    required this.onDestinationSelected,
    super.key,
  });

  final AppDestination destination;
  final ValueChanged<AppDestination> onDestinationSelected;

  static const _destinations = [
    _NavigationItem(
      destination: AppDestination.home,
      label: 'Home',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
    ),
    _NavigationItem(
      destination: AppDestination.learn,
      label: 'Lessons',
      icon: Icons.auto_stories_outlined,
      selectedIcon: Icons.auto_stories_rounded,
    ),
    _NavigationItem(
      destination: AppDestination.quiz,
      label: 'Quiz',
      icon: Icons.quiz_outlined,
      selectedIcon: Icons.quiz_rounded,
    ),
    _NavigationItem(
      destination: AppDestination.progress,
      label: 'Progress',
      icon: Icons.insights_outlined,
      selectedIcon: Icons.insights_rounded,
    ),
    _NavigationItem(
      destination: AppDestination.profile,
      label: 'Profile',
      icon: Icons.person_outline_rounded,
      selectedIcon: Icons.person_rounded,
    ),
  ];

  /// Space between the floating capsule and the screen edges.
  static const outerMargin = EdgeInsets.fromLTRB(12, 0, 12, 10);

  /// Space between the capsule's edge and the tab row inside it.
  static const _innerPadding = 4.0;

  static const _radius = BorderRadius.all(Radius.circular(30));

  @override
  Widget build(BuildContext context) {
    const destinations = _destinations;
    final selectedIndex = destinations.indexWhere(
      (item) => item.destination == destination,
    );
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // High contrast gets an opaque surface; nothing shows through the bar.
    final highContrast = MediaQuery.maybeHighContrastOf(context) ?? false;

    // Labels grow with the system text size only as far as the widest one
    // still fits its slot on one line; past that, "Progress" broke mid-word
    // ("Progres" / "s") on a 320 px phone at 200% text.
    final rowWidth =
        MediaQuery.sizeOf(context).width -
        outerMargin.horizontal -
        _innerPadding * 2;
    final slot = rowWidth / destinations.length - 8;
    final labelStyle = NavigationBarTheme.of(context).labelTextStyle
        ?.resolve(const {WidgetState.selected});
    var widest = 0.0;
    for (final item in destinations) {
      final painter = TextPainter(
        text: TextSpan(text: context.tr(item.label), style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    final maxScale = widest == 0 ? 1.0 : math.max(1.0, slot / widest);

    final bar = MediaQuery.withClampedTextScaling(
      maxScaleFactor: maxScale,
      child: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: (index) =>
            onDestinationSelected(destinations[index].destination),
        // The capsule paints the surface; the bar itself stays clear.
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        height: 66,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        // A faint red-tinted pane with a hairline edge marks the open tab.
        indicatorColor: AppColors.primary.withValues(alpha: 0.10),
        indicatorShape: StadiumBorder(
          side: BorderSide(color: AppColors.primary.withValues(alpha: 0.22)),
        ),
        animationDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 260),
        destinations: [
          for (final item in destinations)
            NavigationDestination(
              icon: Icon(item.icon),
              selectedIcon: Icon(item.selectedIcon),
              label: context.tr(item.label),
            ),
        ],
      ),
    );

    return SafeArea(
      top: false,
      minimum: outerMargin,
      child: _GlassCapsule(
        radius: _radius,
        translucent: !highContrast,
        padding: const EdgeInsets.symmetric(horizontal: _innerPadding),
        child: bar,
      ),
    );
  }
}

/// The floating surface behind the tab row: a frosted cream capsule with a
/// hairline edge, a soft warm shadow and a faint light line along the top.
///
/// The blur only covers the capsule's own small area, so it stays cheap on
/// low-end phones. The fill is nearly opaque on its own, so the bar looks the
/// same where the blur cannot run; with [translucent] off (high contrast) it
/// is fully opaque and the blur is skipped.
class _GlassCapsule extends StatelessWidget {
  const _GlassCapsule({
    required this.radius,
    required this.translucent,
    required this.padding,
    required this.child,
  });

  final BorderRadius radius;
  final bool translucent;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fill = translucent
        ? [
            AppColors.white.withValues(alpha: 0.90),
            AppColors.cream.withValues(alpha: 0.86),
          ]
        : const [AppColors.white, AppColors.cream];
    final edge = translucent
        ? AppColors.border.withValues(alpha: 0.85)
        : AppColors.border;

    Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: fill,
        ),
        border: Border.all(color: edge),
      ),
      child: Stack(
        children: [
          Padding(padding: padding, child: child),
          // Light catching the top edge of the glass.
          Positioned(
            top: 1,
            left: 24,
            right: 24,
            height: 1,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppColors.white.withValues(alpha: 0),
                      AppColors.white.withValues(alpha: 0.95),
                      AppColors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (translucent) {
      surface = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: surface,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: AppColors.shadow.withValues(alpha: 0.14),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
          BoxShadow(
            color: AppColors.shadow.withValues(alpha: 0.06),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: ClipRRect(borderRadius: radius, child: surface),
    );
  }
}

class _NavigationItem {
  const _NavigationItem({
    required this.destination,
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final AppDestination destination;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}
