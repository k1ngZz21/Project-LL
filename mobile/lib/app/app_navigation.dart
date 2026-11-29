import 'package:flutter/material.dart';

import '../core/app_log.dart';
import '../core/learning_snapshot.dart';
import '../core/progress_backup_sync.dart';
import '../core/server_content_sync.dart';
import '../core/vocabulary_context.dart';
import '../features/auth/auth_gateway.dart';
import '../features/auth/avatar_creation_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/dashboard/progress_screen.dart';
import '../features/content/content_gateway.dart';
import '../features/content/dictionary_screen.dart';
import '../features/content/local_vocabulary_screen.dart';
import '../features/content/offline_content_screen.dart';
import '../features/modules/lesson_screen.dart';
import '../features/modules/modules_screen.dart';
import '../features/profile/avatar_screen.dart';
import '../features/rewards/rewards_screen.dart';
import '../features/tutor/tutor_gateway.dart';
import '../features/tutor/tutor_home_screen.dart';
import '../features/tutor/tutor_learning_service.dart';
import '../features/content/vocabulary_practice_screen.dart';
import '../widgets/decorative_border.dart';
import '../widgets/empty_state.dart';
import '../widgets/learnlite_brand_mark.dart';
import 'app_colors.dart';

enum AppDestination { home, learn, quiz, progress, profile }

class AppShell extends StatefulWidget {
  const AppShell({
    required this.profile,
    required this.authGateway,
    this.onProfileUpdated,
    this.onSignOut,
    this.onSignIn,
    this.isGuest = false,
    super.key,
  });

  final LearnerProfile profile;
  final AuthGateway authGateway;
  final ValueChanged<LearnerProfile>? onProfileUpdated;
  final Future<void> Function()? onSignOut;
  final VoidCallback? onSignIn;
  final bool isGuest;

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
    _destination = widget.isGuest ? AppDestination.learn : AppDestination.home;
    _profile = widget.profile;
    // Guests start from an empty placeholder; load their saved progress.
    if (widget.isGuest) _refreshProfileQuietly();
    if (!widget.isGuest) {
      WidgetsBinding.instance.addObserver(this);
      _syncServerContentQuietly();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back in the foreground (often after joining the school Wi-Fi): send
  /// progress made offline. Retries also run on a timer while the app is
  /// open (ProgressBackupSync).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _backupSoon();
  }

  void _backupSoon() {
    final gateway = widget.authGateway;
    if (gateway is ProgressBackupProvider) {
      (gateway as ProgressBackupProvider).backupSync.syncSoon();
    }
  }

  /// Bumped after a server sync changed content, so the open tab reloads.
  int _contentVersion = 0;

  /// Downloads new lessons and dictionary entries from the classroom server
  /// in the background (at most every 30 minutes). Offline or unconfigured
  /// devices are left as they are, without an error.
  Future<void> _syncServerContentQuietly() async {
    final gateway = widget.authGateway;
    if (gateway is! ContentSyncProvider) return;
    final result = await (gateway as ContentSyncProvider).contentSync
        .syncIfDue();
    // New server modules may let waiting backup items (lessons from another
    // phone) apply now.
    if (result != null) _backupSoon();
    if (result == null || !mounted) return;
    final c = result.counts;
    if (c.modules + c.entries + c.unpublishedModules + c.hiddenEntries == 0) {
      return;
    }
    setState(() => _contentVersion++);
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(result.summary)));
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

  /// The tab a learner starts on: Home, or Lessons for offline guests.
  AppDestination get _rootDestination =>
      widget.isGuest ? AppDestination.learn : AppDestination.home;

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
          color: AppColors.gold,
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
        title: const Row(
          children: [
            LearnLiteBrandMark(size: 32),
            SizedBox(width: 10),
            Text('LearnLite'),
          ],
        ),
        bottom: weaveAppBarBottom,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: IconButton(
              tooltip: 'Open AI Tutor',
              onPressed: _openTutor,
              style: IconButton.styleFrom(
                backgroundColor: AppColors.white.withValues(alpha: 0.08),
                foregroundColor: AppColors.gold,
              ),
              icon: const Icon(Icons.auto_awesome_rounded),
            ),
          ),
          if (widget.isGuest)
            TextButton(
              onPressed: widget.onSignIn,
              style: TextButton.styleFrom(foregroundColor: AppColors.gold),
              child: const Text('Sign in'),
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
          child: KeyedSubtree(
            key: ValueKey((_destination, _contentVersion)),
            child: _buildDestination(context),
          ),
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          color: AppColors.white,
          boxShadow: [
            BoxShadow(
              color: Color(0x145A3A1A),
              blurRadius: 16,
              offset: Offset(0, -4),
            ),
          ],
        ),
        child: LearnLiteNavigationBar(
          destination: _destination,
          onDestinationSelected: _selectDestination,
        ),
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
      ),
      AppDestination.learn => ModulesScreen(
        key: const ValueKey(AppDestination.learn),
        gateway: widget.authGateway,
        onProgressChanged: _reloadProfile,
        isGuest: widget.isGuest,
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
    if (widget.isGuest) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: EmptyState(
            icon: Icons.person_outline,
            title: 'Guest learner',
            message: 'Your offline lessons and progress stay on this device. Sign in to manage your learner profile.',
            action: FilledButton(
              onPressed: widget.onSignIn,
              child: const Text('Sign in'),
            ),
          ),
        ),
      );
    }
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
          appBar: AppBar(title: Text(title), bottom: weaveAppBarBottom),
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
            isGuest: widget.isGuest,
          ),
        ),
      );
      if (updatedModule != null && mounted) {
        if (widget.isGuest) {
          await _refreshProfileQuietly();
        } else {
          await _reloadProfile();
        }
      }
    } on AuthFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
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
            title: const Text('Badges & Certificates'),
            bottom: weaveAppBarBottom,
          ),
          body: RewardsScreen(gateway: widget.authGateway),
        ),
      ),
    );
  }

  void _openTutor() {
    final gateway = widget.authGateway;
    final tokenProvider = gateway is TutorTokenProvider
        ? (gateway as TutorTokenProvider).tutorIdToken
        : null;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TutorHomeScreen(
          service: TutorLearningService(
            auth: gateway,
            dictionary: gateway is DictionaryGateway
                ? gateway as DictionaryGateway
                : null,
          ),
          isGuest: widget.isGuest,
          idTokenProvider: tokenProvider,
          onSignIn: widget.onSignIn,
          onProgressChanged: _refreshProfileQuietly,
          vocabularyLookup: gateway is DictionaryGateway
              ? (question) async {
                  final catalog = await (gateway as DictionaryGateway)
                      .localVocabulary();
                  return relevantVocabulary(question, [
                    ...catalog.vocabulary,
                    ...catalog.starterList,
                  ]);
                }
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
            .showSnackBar(SnackBar(content: Text(error.message)));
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

  @override
  Widget build(BuildContext context) {
    const destinations = _destinations;
    final selectedIndex = destinations.indexWhere(
      (item) => item.destination == destination,
    );

    return NavigationBar(
      selectedIndex: selectedIndex,
      onDestinationSelected: (index) =>
          onDestinationSelected(destinations[index].destination),
      destinations: [
        for (final item in destinations)
          NavigationDestination(
            icon: Icon(item.icon),
            selectedIcon: Icon(item.selectedIcon),
            label: item.label,
          ),
      ],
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
