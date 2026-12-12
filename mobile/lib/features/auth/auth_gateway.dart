import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:pdf/widgets.dart' as pw;

import '../../core/app_log.dart';
import '../../core/auth/firebase_auth_core.dart';
import '../../core/pdf_exporter.dart';
import '../../core/pdf_fonts.dart';
import '../../core/vocabulary_pdf.dart';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/bundled_learning_content.dart';
import '../../core/dashboard_message.dart';
import '../../core/learner_backup.dart';
import '../../core/learner_cloud_store.dart';
import '../../core/learning_database.dart';
import '../../core/local_day.dart';
import '../../core/offline_content_store.dart';
import '../../core/server_content_sync.dart';
import '../../core/privacy_notice.dart';
import '../../core/server_notifications.dart';
import '../../core/server_security_reports.dart';
import '../../core/startup/startup_progress.dart';
import '../content/content_gateway.dart';
import '../content/local_vocabulary.dart';
import '../tutor/tutor_chat_store.dart';
import '../tutor/tutor_gateway.dart';
import '../tutor/tutor_state.dart';
import 'auth_models.dart';

export 'auth_models.dart';

/// Account deletion's first step: delete the account's online backup, so no
/// copy of the learner's data is left behind (D2 revised).
///
/// Only a verified account can have a backup: the app writes one only for
/// verified accounts, and firestore.rules refuse every backup read, write and
/// delete without a verified email. For an unverified account the step is
/// skipped; trying it would always be refused and block the deletion.
/// For a verified account a failure throws [AuthFailure], so the caller keeps
/// the account rather than leave an orphaned backup.
///
/// It only ever touches [uid], the signed-in account being deleted.
Future<void> deleteOnlineBackupBeforeAccount({
  required LearnerCloudStore? store,
  required String uid,
  required bool emailVerified,
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (store == null || !emailVerified) return;
  try {
    await store.delete(uid).timeout(timeout);
  } on Object catch (error) {
    appLog('LearnLite: online backup not deleted (${error.runtimeType})');
    throw const AuthFailure(
      'Your saved progress online could not be deleted, so the account '
      'was kept. Check your internet connection and try again.',
    );
  }
}

class FirebaseAuthGateway
    implements
        AuthGateway,
        DictionaryGateway,
        OfflineSyncStatusGateway,
        TutorTokenProvider,
        ContentSyncProvider,
        NotificationsProvider,
        SecurityReportsProvider,
        PrivacyNoticeProvider,
        LearnerActivityGateway,
        TutorStateStore,
        TutorChatStore {
  FirebaseAuthGateway({
    this.firebaseAuth,
    LearningDatabase? database,
    this.initializationError,
    this.cloudStore,
    @visibleForTesting this.testOwnerUid,
  }) : _database = database ?? LearningDatabase.instance,
       super();

  final FirebaseAuth? firebaseAuth;

  /// Online copy of each account's profile and progress, so they survive a
  /// reinstall or a new phone. `null` keeps everything on this phone only.
  final LearnerCloudStore? cloudStore;

  /// Accounts whose online backup was merged in this app session.
  final Set<String> _cloudRestored = {};
  DateTime? _cloudRestoreFailedAt;
  Future<void> _cloudSyncQueue = Future.value();
  Timer? _cloudPushTimer;
  String? _cloudPushUid;

  /// Tests only: the local learner that owns progress when no Firebase user
  /// is signed in. The app never sets it, so without a signed-in account
  /// nothing is read or saved (there is no guest mode).
  final String? testOwnerUid;
  final LearningDatabase _database;

  /// Each learner's `last_login` as it was when this app session first read
  /// it. `last_login` is refreshed on every profile load, so without this
  /// the dashboard could not tell a returning learner from an active one.
  final Map<String, Future<DateTime?>> _previousActiveByUid = {};

  /// The dashboard message shown in this app session, per learner.
  final Map<String, String> _sessionMessageByUid = {};

  /// The dashboard message stored by the previous app session, per learner.
  final Map<String, Future<String?>> _lastShownMessageByUid = {};

  static String _dashboardMessageKey(String uid) =>
      'dashboard_message_last_shown:$uid';

  /// Reads the learner's previous activity time once per app session. The
  /// future is stored before any await, so a concurrent login update cannot
  /// be read in its place.
  Future<DateTime?> _capturePreviousActive(String uid) =>
      _previousActiveByUid[uid] ??= () async {
        final row = await _database.learner(uid);
        final value = row?['last_login'] as String?;
        return value == null ? null : DateTime.tryParse(value);
      }();

  String? get currentEmail => firebaseAuth?.currentUser?.email;

  @override
  final String? initializationError;

  /// Downloads published modules and dictionary entries from the classroom
  /// server, using the same verified sign-in as the AI Tutor.
  @override
  late final ServerContentSync contentSync = ServerContentSync(
    database: _database,
    idTokenProvider: tutorIdToken,
    // Off by default: no learner progress is sent to the classroom server.
    progressReport: ServerContentSync.progressReportsEnabled
        ? _progressReport
        : null,
  );

  /// Announcements from the classroom server (in-app only, no push).
  @override
  late final ServerNotifications notifications = ServerNotifications(
    server: contentSync,
  );

  @override
  String? get notificationsUid {
    final user = firebaseAuth?.currentUser;
    return user != null && user.emailVerified ? user.uid : null;
  }

  /// Suspected-incident reports to the classroom server, queued offline.
  @override
  late final ServerSecurityReports securityReports = ServerSecurityReports(
    server: contentSync,
  );

  @override
  String? get securityReportsUid => notificationsUid;

  /// Which accounts on this phone accepted the privacy and security notice.
  @override
  PrivacyNoticeStore get privacyNotice => const PrivacyNoticeStore();

  /// The signed-in learner's summary for the classroom server (D8). Guests
  /// never reach this: sync needs a verified sign-in.
  Future<Map<String, Object?>?> _progressReport() async {
    final user = firebaseAuth?.currentUser;
    if (user == null || !user.emailVerified) return null;
    return _database.progressReport(
      user.uid,
      streakDays: await _currentStreak(user.uid),
    );
  }

  /// An ID token for the classroom server, which accepts only tokens whose
  /// `email_verified` claim is true.
  ///
  /// Both the local [User.emailVerified] flag and a cached ID token keep the
  /// value from when they were issued: an account verified later (from the
  /// email link, on another device, or by an administrator) still looks
  /// unverified until they refresh. So an unverified flag is reloaded from
  /// Firebase first, and a token that still carries the old claim is
  /// replaced with a fresh one.
  @override
  Future<String?> tutorIdToken({bool forceRefresh = false}) async {
    final auth = firebaseAuth;
    var user = auth?.currentUser;
    if (auth == null || user == null) {
      throw const AuthFailure('Sign in to use the AI Tutor.');
    }
    try {
      var refresh = forceRefresh;
      if (!user.emailVerified) {
        await user.reload();
        user = auth.currentUser;
        if (user == null) {
          throw const AuthFailure('Your session expired. Sign in again.');
        }
        if (!user.emailVerified) {
          throw const AuthFailure(
            'Verify your email before using the AI Tutor.',
          );
        }
        refresh = true;
      }
      var token = await user.getIdToken(refresh);
      if (!refresh && token != null && !_tokenSaysVerified(token)) {
        token = await user.getIdToken(true);
      }
      return token;
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(
        _firebaseErrorMessage(_codeOf(error)),
        isOffline: _codeOf(error) == 'network-request-failed',
      );
    }
  }

  /// Whether a Firebase ID token's `email_verified` claim is true. The
  /// payload is only read here, not trusted: the server verifies the token.
  /// An unreadable token counts as unverified, so a fresh one is fetched.
  static bool _tokenSaysVerified(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return false;
    try {
      final payload = utf8.decode(
        base64Url.decode(base64Url.normalize(parts[1])),
      );
      final claims = jsonDecode(payload);
      return claims is Map && claims['email_verified'] == true;
    } on FormatException {
      return false;
    }
  }

  /// See [LearnLiteFirebase.authEmulatorAddress].
  static const authEmulatorAddress = LearnLiteFirebase.authEmulatorAddress;

  static ({String host, int port})? parseEmulatorAddress(
    String value, {
    bool releaseMode = kReleaseMode,
  }) => LearnLiteFirebase.parseEmulatorAddress(value, releaseMode: releaseMode);

  /// The student interface, on Android and on the web (where the web entry
  /// point has already switched SQLite to the browser database).
  ///
  /// [progress] receives each real startup stage (see [StartupProgress]);
  /// a failure there is rethrown so the startup screen can offer a retry.
  static Future<AuthGateway> initialize({StartupProgress? progress}) async {
    Future<T> stage<T>(String id, Future<T> Function() task, String failure) =>
        progress == null ? task() : progress.run(id, task, failure: failure);

    // Startup timing (debug and profile builds only) so slow steps are
    // measured rather than guessed.
    final timer = _StartupTimer();
    final database = LearningDatabase.instance;
    await stage(
      StartupProgress.database,
      () => database.database,
      'Your learning database could not be opened. Check that the phone has free storage, then try again.',
    );
    timer.lap('open database');
    await stage(
      StartupProgress.vocabulary,
      () => database.seedVocabularyIfChanged(LocalVocabularyRepository()),
      'The vocabulary list could not be prepared. Try again.',
    );
    timer.lap('vocabulary seed check');
    await stage(StartupProgress.savedData, () async {
      await _migrateLegacyCache(database, OfflineContentStore());
      timer.lap('legacy cache check');
      // The old "Offline Study Guide" taught the app's own tools (SQLite,
      // Firebase), not Subanen, so it is no longer offered. Devices that have
      // it keep its records, but it is hidden from the learner.
      await database.retireBundledModule(bundledOfflineModuleKey);
      timer.lap('bundled module');
    }, 'Your saved learning data could not be checked. Try again.');
    progress?.begin(StartupProgress.lessons);
    try {
      await database.seedWorkbookModulesIfChanged(LocalVocabularyRepository());
    } on Exception catch (error) {
      // The app still opens with the existing modules; the next launch
      // retries because the fingerprint was not stored.
      appLog('LearnLite: workbook modules were not updated: $error');
    }
    progress?.complete(StartupProgress.lessons);
    timer.lap('workbook modules');

    progress?.begin(StartupProgress.firebase);
    final (:auth, error: authError) = await LearnLiteFirebase.initializeAuth();
    progress?.complete(StartupProgress.firebase);
    if (authError != null) {
      // The app still opens, on the login screen with this error.
      progress?.note('Sign-in is unavailable right now.');
    }
    timer
      ..lap('firebase init')
      ..report();

    LearnerCloudStore? cloudStore;
    if (auth != null) {
      try {
        final firestore = FirebaseFirestore.instanceFor(app: auth.app);
        // Every read goes to the server, so an offline phone never mistakes
        // a stale cache for the account's backup.
        firestore.settings = const Settings(persistenceEnabled: false);
        LearnLiteFirebase.useFirestoreEmulatorIfRequested(firestore);
        cloudStore = FirestoreLearnerCloudStore(firestore);
      } on Object catch (error) {
        appLog('LearnLite: online backup unavailable (${error.runtimeType})');
      }
    }

    return FirebaseAuthGateway(
      firebaseAuth: auth,
      database: database,
      initializationError: authError,
      cloudStore: cloudStore,
    );
  }

  static const _cloudTimeout = Duration(seconds: 10);

  /// Pulls the account's online backup, merges it into this phone, then
  /// uploads the merged result when it differs. Runs one at a time. It
  /// always reads before it writes, so a freshly installed, empty phone can
  /// never overwrite the backup.
  Future<void> _syncWithCloud(String uid) {
    final store = cloudStore;
    if (store == null) return Future.value();
    final run = _cloudSyncQueue.then((_) async {
      final remote = await store.read(uid).timeout(_cloudTimeout);
      if (remote != null) await _database.mergeLearnerBackup(uid, remote);
      final local = await _database.exportLearnerBackup(uid);
      if (remote == null || jsonEncode(remote) != jsonEncode(local)) {
        await store.write(uid, local).timeout(_cloudTimeout);
      }
    });
    _cloudSyncQueue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// The signed-in account, when it may use the online backup
  /// (firestore.rules accept only verified accounts).
  User? get _cloudUser {
    final user = firebaseAuth?.currentUser;
    return cloudStore == null || user == null || !user.emailVerified
        ? null
        : user;
  }

  /// Restores the account's online backup once per app session, before the
  /// profile is read. Offline, the phone's own data is used and the restore
  /// is retried a minute later.
  Future<void> _restoreFromCloud() async {
    final user = _cloudUser;
    if (user == null || _cloudRestored.contains(user.uid)) return;
    final failedAt = _cloudRestoreFailedAt;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < const Duration(minutes: 1)) {
      return;
    }
    try {
      await _syncWithCloud(user.uid);
      _cloudRestored.add(user.uid);
      _cloudRestoreFailedAt = null;
    } on Object catch (error) {
      _cloudRestoreFailedAt = DateTime.now();
      appLog('LearnLite: online backup not restored (${error.runtimeType})');
    }
  }

  /// Uploads the account's changes a few seconds after the last one.
  void _scheduleCloudPush() {
    final user = _cloudUser;
    if (user == null) return;
    _cloudPushTimer?.cancel();
    _cloudPushUid = user.uid;
    _cloudPushTimer = Timer(const Duration(seconds: 3), () {
      unawaited(_flushCloudPush());
    });
  }

  Future<void> _flushCloudPush() async {
    _cloudPushTimer?.cancel();
    _cloudPushTimer = null;
    final uid = _cloudPushUid;
    _cloudPushUid = null;
    if (uid == null) return;
    try {
      await _syncWithCloud(uid);
      _cloudRestored.add(uid);
    } on Object catch (error) {
      appLog('LearnLite: online backup not saved (${error.runtimeType})');
    }
  }

  @override
  Future<VocabularyQuizAttempt> saveVocabularyQuizAttempt({
    required String category,
    required List<VocabularyQuizResponse> responses,
  }) async {
    if (responses.isEmpty) {
      throw const AuthFailure('A vocabulary quiz must contain answers.');
    }
    final uid = await _ownerUid();
    final attempt = VocabularyQuizAttempt(
      id: const Uuid().v4(),
      category: category,
      completedAt: DateTime.now().toUtc(),
      responses: List.unmodifiable(responses),
    );
    await _database.addHistory(
      id: '${uid}_vocabulary_quiz_${attempt.id}',
      uid: uid,
      eventType: 'vocabulary_quiz_completed',
      entityId: category,
      eventData: attempt.toHistoryJson(),
    );
    _scheduleCloudPush();
    return attempt;
  }

  @override
  Future<List<VocabularyQuizAttempt>> fetchVocabularyQuizAttempts() async {
    final rows = await _database.historyEvents(
      uid: await _ownerUid(),
      eventType: 'vocabulary_quiz_completed',
    );
    return rows.map(VocabularyQuizAttempt.fromHistory).toList();
  }

  @override
  Future<LearnerActivity> fetchLearnerActivity() async {
    final uid = await _ownerUid();
    final previousActive = await _capturePreviousActive(uid);
    final db = await _database.database;
    final learner = await _database.learner(uid);
    final todayKey = localDateKey(_database.clock());

    final completionRows = await db.query(
      'lesson_completions',
      columns: ['completed_at'],
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'completed_at DESC',
    );
    final completionTimes = completionRows
        .map((row) => DateTime.parse(row['completed_at']! as String))
        .toList();
    final started = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM learning_progress '
      'WHERE uid = ? AND last_lesson_index IS NOT NULL',
      [uid],
    );

    // The latest lesson quiz, with its lesson title for the message.
    final lessonQuiz = await db.rawQuery(
      '''
      SELECT q.score, q.completed_at, l.title AS lesson_title
      FROM quiz_results q
      LEFT JOIN lessons l
        ON l.module_id = q.module_id AND l.lesson_index = q.lesson_index
      WHERE q.uid = ?
      ORDER BY q.completed_at DESC
      LIMIT 1
      ''',
      [uid],
    );
    int? quizScore;
    DateTime? quizAt;
    String? quizTopic;
    if (lessonQuiz.isNotEmpty) {
      quizScore = lessonQuiz.single['score'] as int?;
      quizAt = DateTime.tryParse(lessonQuiz.single['completed_at'] as String);
      quizTopic = lessonQuiz.single['lesson_title'] as String?;
    }
    // A newer vocabulary quiz replaces it.
    final vocabularyQuizzes = await fetchVocabularyQuizAttempts();
    if (vocabularyQuizzes.isNotEmpty) {
      final latest = vocabularyQuizzes.first;
      if (quizAt == null || latest.completedAt.isAfter(quizAt)) {
        quizScore = latest.score;
        quizAt = latest.completedAt;
        quizTopic = latest.category;
      }
    }

    final lastShown = await (_lastShownMessageByUid[uid] ??= () async {
      final rows = await db.query(
        'app_metadata',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: [_dashboardMessageKey(uid)],
        limit: 1,
      );
      return rows.isEmpty ? null : rows.single['value'] as String?;
    }());

    final createdAt = learner?['created_at'] as String?;
    return LearnerActivity(
      accountCreatedAt: createdAt == null ? null : DateTime.tryParse(createdAt),
      previousActiveAt: previousActive,
      completedLessons: completionTimes.length,
      lessonsCompletedToday: completionTimes
          .where((time) => localDateKey(time) == todayKey)
          .length,
      startedLessons: (started.single['count'] as int?) ?? 0,
      streak: await _currentStreak(uid),
      lastLessonCompletedAt: completionTimes.isEmpty
          ? null
          : completionTimes.first,
      lastQuizScore: quizScore,
      lastQuizAt: quizAt,
      lastQuizTopic: quizTopic,
      lastShownMessageId: lastShown,
      sessionMessageId: _sessionMessageByUid[uid],
    );
  }

  static String _tutorStateKey(String uid) => 'tutor_state_v1:$uid';

  @override
  Future<TutorProgressState> readTutorState() async {
    final uid = await _ownerUid();
    final rows = await (await _database.database).query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [_tutorStateKey(uid)],
      limit: 1,
    );
    return TutorProgressState.decode(
      rows.isEmpty ? null : rows.single['value'] as String?,
    );
  }

  @override
  Future<void> saveTutorState(TutorProgressState state) async {
    final uid = await _ownerUid();
    await (await _database.database).insert('app_metadata', {
      'key': _tutorStateKey(uid),
      'value': state.encode(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _scheduleCloudPush();
  }

  // AI Tutor conversation (SQLite on this phone; never in the online
  // backup and never sent anywhere except with a question to the Tutor).

  @override
  Future<List<TutorStoredMessage>> loadTutorChat(String conversation) async {
    final uid = await _ownerUid();
    final rows = await _database.tutorMessages(uid, conversation);
    return rows.map(tutorStoredMessageFromRow).toList();
  }

  @override
  Future<int> addTutorChatMessage(
    String conversation, {
    required TutorMessageRole role,
    required String content,
    required TutorStoredStatus status,
    bool isNotice = false,
  }) async {
    final uid = await _ownerUid();
    return _database.addTutorMessage(
      uid: uid,
      conversation: conversation,
      role: tutorStoredRole(role, isNotice: isNotice),
      content: content,
      status: status.name,
    );
  }

  @override
  Future<void> setTutorChatStatus(int id, TutorStoredStatus status) async {
    final uid = await _ownerUid();
    await _database.updateTutorMessageStatus(uid, id, status.name);
  }

  @override
  Future<void> archiveTutorChat(String conversation) async {
    final uid = await _ownerUid();
    await _database.archiveTutorConversation(uid, conversation);
  }

  @override
  Future<String> readTutorDraft(String conversation) async {
    final uid = await _ownerUid();
    return _database.tutorDraft(uid, conversation);
  }

  @override
  Future<void> saveTutorDraft(String conversation, String text) async {
    final uid = await _ownerUid();
    await _database.saveTutorDraft(uid, conversation, text);
  }

  @override
  Future<void> rememberDashboardMessage(String messageId) async {
    final uid = await _ownerUid();
    if (_sessionMessageByUid[uid] == messageId) return;
    _sessionMessageByUid[uid] = messageId;
    await (await _database.database).insert('app_metadata', {
      'key': _dashboardMessageKey(uid),
      'value': messageId,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> _migrateLegacyCache(
    LearningDatabase database,
    OfflineContentStore oldStore,
  ) async {
    const migrationKey = 'legacy_shared_preferences_import_v1';
    final db = await database.database;
    final markers = await db.query(
      'app_metadata',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [migrationKey],
      limit: 1,
    );
    if (markers.isNotEmpty) return;

    final legacy = await oldStore.exportLegacyData();
    final packs = legacy['packs'];
    if (packs is List) {
      for (final value in packs.whereType<Map>()) {
        final pack = Map<String, dynamic>.from(value);
        await database.savePack(pack);
        final packId = pack['id'];
        final data = pack['data'];
        if (packId is String &&
            packId.startsWith('module:') &&
            data is Map<String, dynamic>) {
          final moduleId = int.tryParse(packId.substring('module:'.length));
          if (moduleId != null) {
            await database.saveModule(
              Map<String, dynamic>.from(data)..['is_published'] = true,
              moduleId: moduleId,
              importIfMissing: true,
            );
          }
        }
      }
    }
    await database.importLegacyData(legacy);

    await db.insert('app_metadata', {
      'key': migrationKey,
      'value': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  bool get isConfigured => firebaseAuth != null;

  @override
  Stream<AuthSession?> get authStateChanges {
    final auth = firebaseAuth;
    if (auth == null) return Stream<AuthSession?>.value(null);
    return auth.idTokenChanges().map(
      (user) => user == null
          ? null
          : AuthSession(
              user.uid,
              email: user.email,
              emailVerified: user.emailVerified,
            ),
    );
  }

  @override
  Future<bool> isUsernameAvailable(String username) =>
      _database.usernameAvailable(username);

  @override
  Future<LearnerProfile> fetchProfile() async {
    final user = firebaseAuth?.currentUser;
    if (user == null) {
      // No guest mode: a profile exists only for a signed-in account.
      final uid = await _ownerUid();
      await _capturePreviousActive(uid);
      await _database.recordLearnerLogin(uid: uid, email: '');
      final row = await _database.learner(uid);
      if (row == null) {
        throw const AuthFailure(
          'Your local learner profile could not be loaded.',
        );
      }
      return _profileFromRow(row, uid);
    }
    await _database.ensureLearner(
      uid: user.uid,
      email: user.email ?? '',
      fullName: user.displayName ?? '',
    );
    // Before anything is read: a reinstalled app gets the account's
    // username, avatar and progress back here.
    await _restoreFromCloud();
    await _capturePreviousActive(user.uid);
    await _database.recordLearnerLogin(uid: user.uid, email: user.email ?? '');
    final row = await _database.learner(user.uid);
    if (row == null) {
      throw const AuthFailure(
        'Your local learner profile could not be loaded.',
      );
    }
    return _profileFromRow(row, user.uid);
  }

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    final user = _requireUser();
    final email = user.email;
    if (email == null || email.isEmpty) {
      throw const AuthFailure('This account does not have an email address.');
    }
    try {
      final credential = EmailAuthProvider.credential(
        email: email,
        password: currentPassword,
      );
      await user.reauthenticateWithCredential(credential);
      await user.updatePassword(newPassword);
    } on FirebaseAuthException catch (error) {
      if (_codeOf(error) == 'wrong-password' ||
          _codeOf(error) == 'invalid-credential' ||
          _codeOf(error) == 'invalid-login-credentials') {
        throw const AuthFailure('Your current password is incorrect.');
      }
      throw AuthFailure(
        _firebaseErrorMessage(_codeOf(error)),
        isOffline: _codeOf(error) == 'network-request-failed',
      );
    }
  }

  /// Deletes the signed-in Firebase account after checking its password,
  /// then erases that account's records from this phone. Guest progress,
  /// other accounts and the lessons stay. Needs internet; nothing is
  /// erased locally unless Firebase deleted the account.
  @override
  Future<void> deleteAccount({required String currentPassword}) async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    final user = _requireUser();
    final uid = user.uid;
    final email = user.email;
    if (email == null || email.isEmpty) {
      throw const AuthFailure('This account does not have an email address.');
    }
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: currentPassword),
      );
      _cloudPushTimer?.cancel();
      _cloudPushUid = null;
      // Read the verification state from Firebase, not the cached user: a
      // stale "not verified" would skip deleting a real backup. If the reload
      // fails, assume verified so the backup is still deleted first.
      var emailVerified = true;
      try {
        await user.reload();
        emailVerified = auth.currentUser?.emailVerified ?? user.emailVerified;
      } on Object catch (error) {
        appLog(
          'LearnLite: verification state not reloaded (${error.runtimeType})',
        );
      }
      await deleteOnlineBackupBeforeAccount(
        store: cloudStore,
        uid: uid,
        emailVerified: emailVerified,
        timeout: _cloudTimeout,
      );
      await user.delete();
    } on FirebaseAuthException catch (error) {
      final code = _codeOf(error);
      if (code == 'wrong-password' ||
          code == 'invalid-credential' ||
          code == 'invalid-login-credentials') {
        throw const AuthFailure('Your password is incorrect.');
      }
      throw AuthFailure(
        _firebaseErrorMessage(code),
        isOffline: code == 'network-request-failed',
      );
    }
    _previousActiveByUid.remove(uid);
    try {
      await _database.deleteLearnerData(uid);
    } on Object catch (error) {
      appLog(
        'LearnLite: local data of a deleted account not erased '
        '(${error.runtimeType})',
      );
      throw const AuthFailure(
        'Your account was deleted, but some of its progress could not be '
        'removed from this phone.',
      );
    } finally {
      // Firebase normally signs a deleted user out; make sure of it.
      try {
        await auth.signOut();
      } on Object catch (_) {}
    }
  }

  Future<LearnerProfile> _profileFromRow(
    Map<String, Object?> row,
    String uid,
  ) async {
    final db = await _database.database;
    final completions = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM lesson_completions WHERE uid = ?',
      [uid],
    );
    final streak = await _currentStreak(uid);
    return LearnerProfile.fromJson({
      'username': row['username'],
      'full_name': row['full_name'],
      'nickname': row['nickname'],
      'avatar_id': row['avatar_id'],
      'outfit_color': row['outfit_color'],
      'avatar_completed': row['avatar_completed'] == 1,
      'user_level': ((row['xp'] as int? ?? 0) ~/ 100) + 1,
      'xp': row['xp'] ?? 0,
      'streak': streak,
      'completed_lessons': completions.single['count'] ?? 0,
    });
  }

  @override
  Future<LearnerProfile> updateAvatarProfile(LearnerProfile profile) async {
    final user = _requireUser();
    final fullName = profile.fullName.trim();
    if (fullName.isEmpty || fullName.length > 80) {
      throw const AuthFailure('Name must be between 1 and 80 characters.');
    }
    final existing = await _database.learner(user.uid);
    if (existing == null) {
      throw const AuthFailure('Your learner profile could not be loaded.');
    }
    if (existing['full_name'] != fullName) {
      try {
        await user.updateDisplayName(fullName);
      } on FirebaseAuthException catch (error) {
        throw AuthFailure(
          _firebaseErrorMessage(_codeOf(error)),
          isOffline: _codeOf(error) == 'network-request-failed',
        );
      }
    }
    await _database.updateLearner(user.uid, {
      'full_name': fullName,
      'nickname': profile.nickname,
      'avatar_id': profile.avatarId,
      'outfit_color': profile.outfitColor,
      'avatar_completed': profile.avatarCompleted ? 1 : 0,
    });
    _scheduleCloudPush();
    final row = await _database.learner(user.uid);
    if (row == null) {
      throw const AuthFailure('Your learner profile could not be saved.');
    }
    return _profileFromRow(row, user.uid);
  }

  @override
  Future<List<LearningModule>> fetchModules({String search = ''}) async {
    final uid = await _ownerUid();
    final modules = await _database.modules(uid: uid, search: search);
    return modules.map(LearningModule.fromJson).toList();
  }

  @override
  Future<LearningModule> fetchModule(int moduleId) async {
    final data = await _database.module(moduleId, uid: await _ownerUid());
    if (data == null) {
      throw const AuthFailure('This module is not available on this device.');
    }
    return LearningModule.fromJson(data);
  }

  @override
  Future<LearningModule> startModuleLesson(
    int moduleId,
    int lessonIndex,
  ) async {
    final uid = await _ownerUid();
    await _database.startLesson(uid, moduleId, lessonIndex);
    _scheduleCloudPush();
    return fetchModule(moduleId);
  }

  @override
  Future<LearningModule> completeModuleLesson(
    int moduleId,
    int lessonIndex,
  ) async {
    final uid = await _ownerUid();
    await _database.completeLesson(uid, moduleId, lessonIndex);
    _scheduleCloudPush();
    return fetchModule(moduleId);
  }

  @override
  Future<QuizResult> submitLessonQuiz(
    int moduleId,
    int lessonIndex,
    List<int> answers,
  ) async {
    final result = await _database.submitQuiz(
      await _ownerUid(),
      moduleId,
      lessonIndex,
      answers,
    );
    _scheduleCloudPush();
    return QuizResult.fromJson(result);
  }

  @override
  Future<List<QuizResult>> fetchLessonQuizAttempts(
    int moduleId,
    int lessonIndex,
  ) async {
    final results = await _database.quizAttempts(
      await _ownerUid(),
      moduleId,
      lessonIndex,
    );
    return results.map(QuizResult.fromJson).toList();
  }

  @override
  Future<RewardsOverview> fetchRewards() async {
    final uid = await _ownerUid();
    final db = await _database.database;
    // Rewards follow the learner's local calendar day (stored times are UTC).
    final now = _database.clock();
    final today = localCalendarDate(now);
    final todayKey = dateKeyOf(today);
    final localWeek = localWeekStart(now);
    final weekStart = DateTime.utc(
      localWeek.year,
      localWeek.month,
      localWeek.day,
    );
    final completions = await db.query(
      'lesson_completions',
      columns: ['completed_at'],
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'completed_at DESC',
    );
    final completionTimes = completions
        .map((row) => DateTime.parse(row['completed_at']! as String))
        .toList();
    final activeDates = completionTimes.map(localCalendarDate).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final todayLessons = completionTimes
        .where((time) => localDateKey(time) == todayKey)
        .length;
    final thisWeekLessons = completionTimes
        .where((time) => !time.isBefore(localWeek))
        .length;
    final streak = await _currentStreak(uid);
    final longestStreak = _longestStreak(activeDates);
    final calendar = List.generate(7, (index) {
      final date = DateTime.utc(today.year, today.month, today.day - 6 + index);
      return RewardCalendarDay(
        date: date,
        weekday: _weekday(date.weekday),
        active: activeDates.contains(date),
        isToday: dateKeyOf(date) == todayKey,
        isFuture: date.isAfter(today),
      );
    });
    final badges = [
      _badge(
        id: 'first-lesson',
        title: 'First Steps',
        description: 'Complete your first lesson.',
        progress: completions.length,
        target: 1,
      ),
      _badge(
        id: 'five-lessons',
        title: 'Dedicated Learner',
        description: 'Complete five lessons.',
        progress: completions.length,
        target: 5,
      ),
      _badge(
        id: 'perfect-quiz',
        title: 'Perfect Score',
        description: 'Earn a perfect quiz score.',
        progress: await _hasPerfectQuiz(uid) ? 1 : 0,
        target: 1,
      ),
      _badge(
        id: 'seven-day-streak',
        title: 'Weekly Streak',
        description: 'Learn seven days in a row.',
        progress: streak,
        target: 7,
      ),
    ];
    final certificates = await _completedCertificates(uid);
    return RewardsOverview(
      timezone: now.timeZoneName,
      today: today,
      streak: streak,
      longestStreak: longestStreak,
      activeDates: activeDates,
      calendar: calendar,
      dailyQuest: DailyQuestStatus(
        title: 'Daily learning',
        description: 'Complete one lesson today.',
        progress: todayLessons.clamp(0, 1),
        target: 1,
        completed: todayLessons > 0,
        xpReward: 5,
        xpAwarded: await _hasHistoryEvent(uid, 'daily_bonus_awarded', todayKey)
            ? 5
            : 0,
      ),
      weeklyChest: WeeklyChestStatus(
        title: 'Weekly chest',
        description: 'Complete five lessons this week.',
        progress: thisWeekLessons.clamp(0, 5),
        target: 5,
        unlocked: thisWeekLessons >= 5,
        xpReward: 25,
        xpAwarded:
            await _hasHistoryEvent(
              uid,
              'weekly_bonus_awarded',
              dateKeyOf(weekStart),
            )
            ? 25
            : 0,
        weekStart: weekStart,
      ),
      badges: badges,
      certificates: certificates,
    );
  }

  @override
  Future<Uint8List> fetchCertificatePdf(String certificateId) async {
    final uid = await _ownerUid();
    final certificates = await _completedCertificates(uid);
    final certificate = certificates.where(
      (item) => item.certificateId == certificateId,
    );
    if (certificate.isEmpty) {
      throw const AuthFailure('This certificate is not available locally.');
    }
    final document = pw.Document(theme: await learnLitePdfTheme());
    document.addPage(
      pw.Page(
        build: (_) => pw.Center(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              pw.Text('LearnLite', style: pw.TextStyle(fontSize: 28)),
              pw.SizedBox(height: 32),
              pw.Text('Certificate of Completion'),
              pw.SizedBox(height: 20),
              pw.Text(
                pdfSafeText(certificate.single.learnerName),
                style: pw.TextStyle(fontSize: 24),
              ),
              pw.SizedBox(height: 12),
              pw.Text(
                pdfSafeText('completed ${certificate.single.moduleTitle}'),
              ),
              pw.SizedBox(height: 28),
              pw.Text(localDateKey(certificate.single.issuedAt)),
            ],
          ),
        ),
      ),
    );
    return document.save();
  }

  @override
  Future<List<DictionaryTranslation>> searchDictionary(
    String query, {
    String sourceLanguage = 'Subanen',
    String targetLanguage = 'English',
  }) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return const [];
    final sourceColumn = _languageColumn(sourceLanguage);
    final targetColumn = _languageColumn(targetLanguage);
    final rows = await _database.searchVocabulary(
      column: sourceColumn,
      query: normalized,
    );
    return rows
        .where((row) => (row[targetColumn] as String? ?? '').isNotEmpty)
        .map((row) {
          final entry = DictionaryEntry.fromJson({
            'id': row['id'],
            'subanen_word': row['subanen'],
            'english_translation': row['english'],
            'bisaya_translation': row['bisaya'],
            'pronunciation': row['pronunciation'],
            'audio_url': row['audio_url'],
            'module': row['module'],
            'topic': row['topic'],
            'source': row['source'],
            'review_status': row['review_status'],
            'is_verified': row['is_verified'] == 1,
          });
          return DictionaryTranslation(
            entry: entry,
            sourceLanguage: sourceLanguage,
            targetLanguage: targetLanguage,
            translation: row[targetColumn]! as String,
          );
        })
        .toList();
  }

  @override
  Future<LocalVocabularyCatalog> localVocabulary() async =>
      _database.vocabularyCatalog(uid: await _ownerUid());

  @override
  Future<void> setVocabularyLearningStatus({
    required int vocabularyId,
    required bool learned,
    required bool bookmarked,
  }) async {
    await _database.setVocabularyProgress(
      uid: await _ownerUid(),
      vocabularyId: vocabularyId,
      learned: learned,
      bookmarked: bookmarked,
    );
    _scheduleCloudPush();
  }

  @override
  Future<List<String>> recentDictionarySearches() async =>
      _database.recentSearches(await _ownerUid());

  @override
  Future<void> recordDictionarySearch(String query) async {
    await _database.addRecentSearch(await _ownerUid(), query);
  }

  @override
  Future<List<ContentPackDescriptor>> availableContentPacks() async {
    final packs = await downloadedContentPacks();
    final downloadedIds = packs.map((item) => item.id).toSet();
    final modules = await _database.modules(uid: null);
    final wordList = packs
        .where((pack) => pack.id == vocabularyPdfPackId)
        .firstOrNull;
    return [
      wordList ??
          const ContentPackDescriptor(
            id: vocabularyPdfPackId,
            type: 'pdf',
            title: vocabularyPdfTitle,
            sizeBytes: 0,
          ),
      ...modules.map((module) {
        final id = 'module:${module['id']}';
        return ContentPackDescriptor(
          id: id,
          type: 'module',
          title: module['title']! as String,
          sizeBytes: utf8.encode(jsonEncode(module)).length,
          downloaded: downloadedIds.contains(id),
        );
      }),
      ...packs.where(
        (pack) =>
            pack.id != vocabularyPdfPackId &&
            !modules.any((module) => pack.id == 'module:${module['id']}'),
      ),
    ];
  }

  @override
  Future<void> downloadContentPack(String id) async {
    if (id == vocabularyPdfPackId) {
      final bytes = await buildVocabularyPdf(
        await _database.vocabularyCatalog(),
      );
      await _database.savePack({
        'id': vocabularyPdfPackId,
        'type': 'pdf',
        'title': vocabularyPdfTitle,
        'data': {'file_name': vocabularyPdfResourceKey},
        'media': {vocabularyPdfResourceKey: base64Encode(bytes)},
      });
      return;
    }
    if (id == 'dictionary') {
      final entries = await _database.adminVocabulary();
      final verified = entries
          .where((row) => row['is_verified'] == 1 && row['is_active'] == 1)
          .map(_dictionaryJson)
          .toList();
      if (verified.isEmpty) {
        throw const AuthFailure(
          'There is no verified dictionary content to download.',
        );
      }
      await _database.savePack({
        'id': id,
        'type': 'dictionary',
        'title': 'Verified dictionary',
        'data': verified,
        'media': <String, String>{},
      });
      return;
    }
    if (!id.startsWith('module:')) {
      throw const AuthFailure('This content pack is not available.');
    }
    final moduleId = int.tryParse(id.substring('module:'.length));
    if (moduleId == null) throw const AuthFailure('This module ID is invalid.');
    final module = await _database.module(moduleId, uid: null);
    if (module == null) {
      throw const AuthFailure('This module is not available on this device.');
    }
    await _database.savePack({
      'id': id,
      'type': 'module',
      'title': module['title'],
      'data': module,
      'media': <String, String>{},
    });
  }

  @override
  Future<void> removeContentPack(String id) => _database.removePack(id);

  @override
  Future<List<ContentPackDescriptor>> downloadedContentPacks() async =>
      (await _database.packs())
          .map((pack) => ContentPackDescriptor.fromJson(pack, downloaded: true))
          .toList();

  @override
  Future<int> offlineStorageBytes() => _database.storedBytes();

  @override
  Future<String?> offlineSyncNotice() async => null;

  @override
  Future<Uint8List?> cachedResource(String path) async {
    final uri = Uri.tryParse(path);
    if (uri?.scheme == 'local' && uri?.host == 'resource') {
      final bytes = await _database.resourceBytes(uri!.pathSegments.last);
      return bytes == null ? null : Uint8List.fromList(bytes);
    }
    for (final pack in await _database.packs()) {
      final media = pack['media'];
      if (media is Map && media[path] is String) {
        return base64Decode(media[path] as String);
      }
    }
    return null;
  }

  @override
  Future<Uint8List> fetchResourceBytes(String path) async {
    final cached = await cachedResource(path);
    if (cached != null) return cached;
    throw const AuthFailure('This resource has not been saved on this device.');
  }

  @override
  Future<void> register({
    required String fullName,
    required String username,
    required String email,
    required String password,
    required String learningPreference,
  }) async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    if (!await isUsernameAvailable(username)) {
      throw const AuthFailure('That username is already used on this phone.');
    }
    try {
      final credential = await auth.createUserWithEmailAndPassword(
        email: email.trim().toLowerCase(),
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        throw const AuthFailure('Firebase did not return the new account.');
      }
      await user.updateDisplayName(fullName.trim());
      // A sign-up abandoned on this phone must not keep the name reserved.
      await _database.releaseAbandonedUsername(username);
      await _database.createLearner(
        uid: user.uid,
        email: email.trim().toLowerCase(),
        username: username.trim(),
        fullName: fullName.trim(),
        learningPreference: learningPreference,
      );
      try {
        await user.sendEmailVerification();
      } on FirebaseAuthException catch (error) {
        try {
          await auth.signOut();
        } on FirebaseAuthException {
          throw AuthFailure(
            'Your account was created, but Firebase could not send the verification email. Your session is still active; request another email from the verification screen.',
            isOffline: _codeOf(error) == 'network-request-failed',
          );
        }
        throw AuthFailure(
          'Your account was created, but the verification email could not be sent. ${_verificationErrorMessage(_codeOf(error))}',
          isOffline: _codeOf(error) == 'network-request-failed',
        );
      }
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(
        _firebaseErrorMessage(_codeOf(error)),
        isOffline: _codeOf(error) == 'network-request-failed',
      );
    } on DatabaseException {
      throw const AuthFailure(
        'Your Firebase account was created, but the local profile could not be saved. Sign in again to restore it.',
      );
    }
  }

  @override
  Future<void> signIn({
    required String username,
    required String password,
  }) async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    final identifier = username.trim();
    String email;
    if (identifier.contains('@')) {
      email = identifier.toLowerCase();
    } else {
      // Usernames are kept on the phone, not in Firebase: only an account
      // already used here can log in with its username.
      final saved = await _database.emailForUsername(identifier);
      if (saved == null) {
        throw const AuthFailure(
          'That username is not saved on this phone. Log in with your '
          'email this time; after that, your username works too.',
        );
      }
      email = saved.toLowerCase();
    }
    try {
      final credential = await auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        throw const AuthFailure('Firebase did not return your account.');
      }
      await user.reload();
      final refreshedUser = auth.currentUser;
      if (refreshedUser == null) {
        throw const AuthFailure('Your session expired. Sign in again.');
      }
      await refreshedUser.getIdToken(true);
      await _database.ensureLearner(
        uid: refreshedUser.uid,
        email: refreshedUser.email ?? email,
        fullName: refreshedUser.displayName ?? '',
      );
      await _capturePreviousActive(refreshedUser.uid);
      await _database.recordLearnerLogin(
        uid: refreshedUser.uid,
        email: refreshedUser.email ?? email,
      );
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(
        _firebaseErrorMessage(_codeOf(error)),
        isOffline: _codeOf(error) == 'network-request-failed',
      );
    } on DatabaseException {
      throw const AuthFailure(
        'You are signed in, but your local learning profile could not be initialized. Retry profile loading, or sign out and sign in again.',
      );
    }
  }

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    try {
      await auth.sendPasswordResetEmail(email: email.trim().toLowerCase());
    } on FirebaseAuthException catch (error) {
      if (_codeOf(error) == 'user-not-found') return;
      throw AuthFailure(
        _firebaseErrorMessage(_codeOf(error)),
        isOffline: _codeOf(error) == 'network-request-failed',
      );
    }
  }

  @override
  Future<void> resendVerificationEmail() async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    final user = _requireUser();
    try {
      await user.reload();
      final refreshedUser = auth.currentUser;
      if (refreshedUser == null) {
        throw const AuthFailure('Your session expired. Sign in again.');
      }
      if (refreshedUser.emailVerified) {
        throw const AuthFailure(
          'This email is already verified. Try signing in again.',
        );
      }
      if (refreshedUser.email == null) {
        throw const AuthFailure('Your Firebase account has no email address.');
      }
      await refreshedUser.sendEmailVerification();
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(
        _verificationErrorMessage(_codeOf(error)),
        isOffline: _codeOf(error) == 'network-request-failed',
      );
    }
  }

  @override
  Future<bool> refreshEmailVerification() async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    final user = _requireUser();
    try {
      await user.reload();
      final refreshedUser = auth.currentUser;
      if (refreshedUser == null) {
        throw const AuthFailure('Your session expired. Sign in again.');
      }
      await refreshedUser.getIdToken(true);
      return auth.currentUser?.emailVerified ?? refreshedUser.emailVerified;
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(
        _verificationErrorMessage(_codeOf(error)),
        isOffline: _codeOf(error) == 'network-request-failed',
      );
    }
  }

  @override
  Future<void> signOut() async {
    final auth = firebaseAuth;
    if (auth == null) throw AuthFailure(_configurationError);
    // Sends unsaved changes online while the account can still write them.
    if (_cloudPushUid != null) await _flushCloudPush();
    try {
      await auth.signOut();
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(_firebaseErrorMessage(_codeOf(error)));
    }
  }

  User _requireUser() {
    final user = firebaseAuth?.currentUser;
    if (user == null) {
      throw const AuthFailure('Sign in to continue.');
    }
    return user;
  }

  Future<String> _ownerUid() async {
    final user = firebaseAuth?.currentUser;
    if (user != null) {
      await _database.ensureLearner(
        uid: user.uid,
        email: user.email ?? '',
        fullName: user.displayName ?? '',
      );
      return user.uid;
    }
    // No guest mode: nothing is read or saved without a signed-in account.
    final testUid = testOwnerUid;
    if (testUid == null) throw const AuthFailure('Sign in to continue.');
    await _database.ensureLearner(uid: testUid, email: '', fullName: '');
    return testUid;
  }

  Future<int> _currentStreak(String uid) async {
    final rows = await (await _database.database).query(
      'lesson_completions',
      columns: ['completed_at'],
      where: 'uid = ?',
      whereArgs: [uid],
    );
    final dates = rows
        .map((row) => DateTime.parse(row['completed_at']! as String))
        .map(localDateKey)
        .toSet();
    // Walk back one local calendar day at a time (date arithmetic, not
    // 24-hour durations).
    var current = localCalendarDate(_database.clock());
    DateTime previousDay(DateTime date) =>
        DateTime.utc(date.year, date.month, date.day - 1);
    if (!dates.contains(dateKeyOf(current))) current = previousDay(current);
    var streak = 0;
    while (dates.contains(dateKeyOf(current))) {
      streak++;
      current = previousDay(current);
    }
    return streak;
  }

  int _longestStreak(List<DateTime> activeDates) {
    final dates = activeDates.toSet().toList()..sort();
    var longest = 0;
    var current = 0;
    DateTime? previous;
    for (final date in dates) {
      if (previous != null && date.difference(previous).inDays == 1) {
        current++;
      } else {
        current = 1;
      }
      if (current > longest) longest = current;
      previous = date;
    }
    return longest;
  }

  Future<bool> _hasPerfectQuiz(String uid) async {
    final rows = await (await _database.database).query(
      'quiz_results',
      columns: ['id'],
      where: 'uid = ? AND score = 100',
      whereArgs: [uid],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<bool> _hasHistoryEvent(
    String uid,
    String eventType,
    String date,
  ) async {
    final rows = await (await _database.database).query(
      'learning_history',
      columns: ['id'],
      where: 'uid = ? AND event_type = ? AND entity_id = ?',
      whereArgs: [uid, eventType, date],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<List<LearnerCertificate>> _completedCertificates(String uid) async {
    final db = await _database.database;
    final modules = await _database.modules(uid: uid);
    final certificates = <LearnerCertificate>[];
    for (final module in modules) {
      final count = module['lesson_count']! as int;
      if (count == 0 || module['completed_lessons'] != count) continue;
      final completions = await db.query(
        'lesson_completions',
        columns: ['completed_at'],
        where: 'uid = ? AND module_id = ?',
        whereArgs: [uid, module['id']],
        orderBy: 'completed_at DESC',
        limit: 1,
      );
      if (completions.isEmpty) continue;
      final profile = await _database.learner(uid);
      certificates.add(
        LearnerCertificate(
          certificateId: '$uid-${module['id']}',
          moduleId: module['id']! as int,
          moduleTitle: module['title']! as String,
          learnerName:
              (profile?['nickname'] as String?)?.trim().isNotEmpty == true
              ? profile!['nickname']! as String
              : profile?['full_name'] as String? ?? 'LearnLite learner',
          issuedAt: DateTime.parse(
            completions.single['completed_at']! as String,
          ),
        ),
      );
    }
    return certificates;
  }

  RewardBadge _badge({
    required String id,
    required String title,
    required String description,
    required int progress,
    required int target,
  }) => RewardBadge(
    id: id,
    title: title,
    description: description,
    earned: progress >= target,
    progress: progress.clamp(0, target).toInt(),
    target: target,
  );

  Map<String, dynamic> _dictionaryJson(Map<String, Object?> row) => {
    'id': row['id'],
    'subanen_word': row['subanen'],
    'english_translation': row['english'],
    'bisaya_translation': row['bisaya'],
    'pronunciation': row['pronunciation'],
    'module': row['module'],
    'topic': row['topic'],
    'source': row['source'],
    'audio_url': row['audio_url'],
    'review_status': row['review_status'],
  };

  String _languageColumn(String language) => switch (language.toLowerCase()) {
    'subanen' => 'subanen',
    'english' => 'english',
    'cebuano' || 'bisaya' => 'bisaya',
    _ => throw const AuthFailure('This language pair is not supported.'),
  };

  String _weekday(int weekday) => const [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ][weekday - 1];

  String get _configurationError =>
      initializationError ??
      'Firebase is not configured. Register Android package com.innobytes.learnlite and supply the LearnLite Firebase app options.';

  String _firebaseErrorMessage(String code) =>
      FirebaseAuthErrors.signInMessage(code);

  /// See [FirebaseAuthErrors.normalizedCode].
  @visibleForTesting
  static String normalizedAuthErrorCode(String code, String? message) =>
      FirebaseAuthErrors.normalizedCode(code, message);

  static String _codeOf(FirebaseAuthException error) =>
      FirebaseAuthErrors.codeOf(error);

  String _verificationErrorMessage(String code) =>
      FirebaseAuthErrors.verificationMessage(code);
}

/// Records how long each startup step takes and prints one summary line in
/// debug and profile builds (never in release builds).
class _StartupTimer {
  final _stopwatch = Stopwatch()..start();
  final _laps = <String>[];
  Duration _last = Duration.zero;

  void lap(String step) {
    final now = _stopwatch.elapsed;
    _laps.add('$step ${(now - _last).inMilliseconds}ms');
    _last = now;
  }

  void report() {
    if (kReleaseMode) return;
    appLog(
      'LearnLite startup: ${_laps.join(' · ')} · '
      'total ${_stopwatch.elapsedMilliseconds}ms',
    );
  }
}

class UnavailableAuthGateway implements AuthGateway {
  const UnavailableAuthGateway();

  AuthFailure get _failure =>
      const AuthFailure('Firebase Authentication is not configured.');

  @override
  Stream<AuthSession?> get authStateChanges => Stream<AuthSession?>.value(null);

  @override
  bool get isConfigured => false;

  @override
  String? get initializationError => null;

  @override
  Future<bool> isUsernameAvailable(String username) => Future.value(true);

  @override
  Future<LearnerProfile> fetchProfile() => Future.error(_failure);

  @override
  Future<LearnerProfile> updateAvatarProfile(LearnerProfile profile) =>
      Future.error(_failure);

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) => Future.error(_failure);

  @override
  Future<void> deleteAccount({required String currentPassword}) =>
      Future.error(_failure);

  @override
  Future<List<LearningModule>> fetchModules({String search = ''}) =>
      Future.error(_failure);

  @override
  Future<LearningModule> fetchModule(int moduleId) => Future.error(_failure);

  @override
  Future<LearningModule> startModuleLesson(int moduleId, int lessonIndex) =>
      Future.error(_failure);

  @override
  Future<LearningModule> completeModuleLesson(int moduleId, int lessonIndex) =>
      Future.error(_failure);

  @override
  Future<QuizResult> submitLessonQuiz(
    int moduleId,
    int lessonIndex,
    List<int> answers,
  ) => Future.error(_failure);

  @override
  Future<List<QuizResult>> fetchLessonQuizAttempts(
    int moduleId,
    int lessonIndex,
  ) => Future.error(_failure);

  @override
  Future<RewardsOverview> fetchRewards() => Future.error(_failure);

  @override
  Future<Uint8List> fetchCertificatePdf(String certificateId) =>
      Future.error(_failure);

  @override
  Future<void> register({
    required String fullName,
    required String username,
    required String email,
    required String password,
    required String learningPreference,
  }) => Future.error(_failure);

  @override
  Future<void> signIn({required String username, required String password}) =>
      Future.error(_failure);

  @override
  Future<void> sendPasswordResetEmail(String email) => Future.error(_failure);

  @override
  Future<void> resendVerificationEmail() => Future.error(_failure);

  @override
  Future<bool> refreshEmailVerification() => Future.error(_failure);

  @override
  Future<void> signOut() => Future.error(_failure);
}
