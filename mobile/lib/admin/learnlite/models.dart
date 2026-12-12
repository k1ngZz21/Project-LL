// Data shapes returned by the LearnLite backend (backend/learnlite_api).

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

DateTime? _date(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;
List<String> _strings(Object? v) =>
    v is List ? [for (final s in v) '$s'] : const [];

// ---- Roles and permissions (admin_security.py) ----

/// Display names and descriptions of the server's roles.
const roleInfo = <String, (String, String)>{
  'SUPER_ADMIN': (
    'Super Admin',
    'Full access, including roles and security settings',
  ),
  'ADMIN': (
    'Admin',
    'Runs the console; cannot change Super Admin or Admin accounts',
  ),
  'CONTENT_MANAGER': (
    'Content Manager',
    'Creates, edits and publishes learning content',
  ),
  'MODERATOR': (
    'Moderator',
    'Reviews dictionary entries: verifies, hides and restores them',
  ),
  'ANALYST': (
    'Analyst',
    'Read-only access to content, numbers and the audit log',
  ),
};

/// Most powerful first; used to pick the role shown as "primary".
const roleOrder = [
  'SUPER_ADMIN',
  'ADMIN',
  'CONTENT_MANAGER',
  'MODERATOR',
  'ANALYST',
];

String roleLabel(String role) => roleInfo[role]?.$1 ?? role;

/// Who the signed-in administrator is, as the server says. Roles and
/// permissions always come from the server; the app never decides them.
class AdminIdentity {
  const AdminIdentity({
    required this.uid,
    required this.email,
    required this.roles,
    required this.permissions,
    required this.bootstrap,
  });

  factory AdminIdentity.fromJson(Map<String, dynamic> json) {
    final roles = _strings(json['roles'])
      ..sort((a, b) {
        int rank(String r) =>
            roleOrder.contains(r) ? roleOrder.indexOf(r) : roleOrder.length;
        return rank(a).compareTo(rank(b));
      });
    return AdminIdentity(
      uid: '${json['uid'] ?? ''}',
      email: _str(json['email']),
      roles: roles,
      permissions: _strings(json['permissions']).toSet(),
      bootstrap: json['bootstrap'] == true,
    );
  }

  final String uid;
  final String? email;
  final List<String> roles;
  final Set<String> permissions;

  /// Super Admin through FIREBASE_ADMIN_UIDS on the server.
  final bool bootstrap;

  bool can(String permission) => permissions.contains(permission);
  bool canAny(Iterable<String> ps) => ps.any(permissions.contains);

  String get primaryRole =>
      roles.isEmpty ? 'Administrator' : roleLabel(roles.first);
  String get rolesLabel =>
      roles.isEmpty ? 'Administrator' : roles.map(roleLabel).join(', ');
}

/// Result of POST /admin/sessions.
class StartedSession {
  const StartedSession({
    required this.secret,
    required this.id,
    required this.startedAt,
    required this.expiresAt,
    required this.idleTimeout,
    required this.identity,
  });

  factory StartedSession.fromJson(Map<String, dynamic> json) => StartedSession(
    secret: '${json['session'] ?? ''}',
    id: '${json['session_id'] ?? ''}',
    startedAt: DateTime.now(),
    expiresAt:
        _date(json['expires_at']) ??
        DateTime.now().add(const Duration(hours: 12)),
    idleTimeout: Duration(
      minutes: _int(json['idle_timeout_minutes']) > 0
          ? _int(json['idle_timeout_minutes'])
          : 60,
    ),
    identity: AdminIdentity.fromJson(
      (json['admin'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
  );

  /// Sent back in the X-Admin-Session header. Never shown or logged.
  final String secret;
  final String id;
  final DateTime startedAt;
  final DateTime expiresAt;
  final Duration idleTimeout;
  final AdminIdentity identity;
}

class AdminSessionInfo {
  const AdminSessionInfo({
    required this.id,
    required this.uid,
    this.email,
    this.createdAt,
    this.lastSeenAt,
    this.expiresAt,
    this.revokedAt,
    this.revokeReason,
    this.ip,
    this.userAgent,
    required this.active,
    required this.current,
  });

  factory AdminSessionInfo.fromJson(Map<String, dynamic> json) =>
      AdminSessionInfo(
        id: '${json['id'] ?? ''}',
        uid: '${json['uid'] ?? ''}',
        email: _str(json['email']),
        createdAt: _date(json['created_at']),
        lastSeenAt: _date(json['last_seen_at']),
        expiresAt: _date(json['expires_at']),
        revokedAt: _date(json['revoked_at']),
        revokeReason: _str(json['revoke_reason']),
        ip: _str(json['ip']),
        userAgent: _str(json['user_agent']),
        active: json['active'] == true,
        current: json['current'] == true,
      );

  final String id;
  final String uid;
  final String? email;
  final DateTime? createdAt;
  final DateTime? lastSeenAt;
  final DateTime? expiresAt;
  final DateTime? revokedAt;
  final String? revokeReason;
  final String? ip;
  final String? userAgent;
  final bool active;
  final bool current;

  String get statusLabel {
    if (active) return 'Active';
    return switch (revokeReason) {
      'logout' => 'Signed out',
      'replaced' => 'Ended: page reloaded',
      'revoked' || 'revoked_all' => 'Revoked',
      'suspended' => 'Ended: account suspended',
      'expired' => 'Expired',
      'idle' => 'Timed out (idle)',
      'uid_mismatch' => 'Blocked: used with another account',
      _ => revokedAt != null ? 'Ended' : 'Expired',
    };
  }
}

class AdminAccount {
  const AdminAccount({
    required this.uid,
    this.email,
    required this.status,
    required this.source,
    required this.roles,
    required this.version,
    this.createdAt,
    this.lastLoginAt,
    required this.activeSessions,
    required this.isYou,
  });

  factory AdminAccount.fromJson(Map<String, dynamic> json) => AdminAccount(
    uid: '${json['uid'] ?? ''}',
    email: _str(json['email']),
    status: '${json['status'] ?? 'active'}',
    source: '${json['source'] ?? 'managed'}',
    roles: _strings(json['roles']),
    version: _int(json['version']),
    createdAt: _date(json['created_at']),
    lastLoginAt: _date(json['last_login_at']),
    activeSessions: _int(json['active_sessions']),
    isYou: json['is_you'] == true,
  );

  final String uid;
  final String? email;

  /// active, suspended, or removed (bootstrap UID no longer on the server list).
  final String status;

  /// bootstrap (FIREBASE_ADMIN_UIDS) or managed (added in this console).
  final String source;
  final List<String> roles;
  final int version;
  final DateTime? createdAt;
  final DateTime? lastLoginAt;
  final int activeSessions;
  final bool isYou;

  bool get bootstrap => source == 'bootstrap';
}

class AuditRecord {
  const AuditRecord({
    required this.seq,
    this.createdAt,
    this.actorUid,
    required this.actorRoles,
    required this.action,
    this.targetType,
    this.targetId,
    required this.outcome,
    required this.detail,
    required this.signed,
  });

  factory AuditRecord.fromJson(Map<String, dynamic> json) => AuditRecord(
    seq: _int(json['seq']),
    createdAt: _date(json['created_at']),
    actorUid: _str(json['actor_uid']),
    actorRoles: _strings(json['actor_roles']),
    action: '${json['action'] ?? ''}',
    targetType: _str(json['target_type']),
    targetId: _str(json['target_id']),
    outcome: '${json['outcome'] ?? ''}',
    detail: (json['detail'] as Map?)?.cast<String, dynamic>() ?? const {},
    signed: json['signed'] == true,
  );

  final int seq;
  final DateTime? createdAt;
  final String? actorUid;
  final List<String> actorRoles;
  final String action;
  final String? targetType;
  final String? targetId;

  /// success, failure or denied.
  final String outcome;
  final Map<String, dynamic> detail;
  final bool signed;
}

class AuditPage {
  const AuditPage({required this.items, this.nextBeforeSeq});

  factory AuditPage.fromJson(Map<String, dynamic> json) => AuditPage(
    items: [
      for (final r in (json['items'] as List? ?? const []))
        if (r is Map<String, dynamic>) AuditRecord.fromJson(r),
    ],
    nextBeforeSeq: json['next_before_seq'] is num
        ? _int(json['next_before_seq'])
        : null,
  );

  final List<AuditRecord> items;
  final int? nextBeforeSeq;
}

class AuditVerification {
  const AuditVerification({
    required this.ok,
    required this.checked,
    this.firstBadSeq,
    this.problem,
    required this.signedRecords,
    required this.keyConfigured,
  });

  factory AuditVerification.fromJson(Map<String, dynamic> json) =>
      AuditVerification(
        ok: json['ok'] == true,
        checked: _int(json['checked']),
        firstBadSeq: json['first_bad_seq'] is num
            ? _int(json['first_bad_seq'])
            : null,
        problem: _str(json['problem']),
        signedRecords: _int(json['signed_records']),
        keyConfigured: json['key_configured'] == true,
      );

  final bool ok;
  final int checked;
  final int? firstBadSeq;
  final String? problem;
  final int signedRecords;
  final bool keyConfigured;
}

class SecurityOverview {
  const SecurityOverview({
    required this.bootstrapSuperAdmins,
    required this.activeManaged,
    required this.suspended,
    required this.activeSuperAdmins,
    required this.activeSessions,
    required this.signIns24h,
    required this.signInsDenied24h,
    required this.accessDenied24h,
    required this.failures24h,
    required this.audit,
    required this.idleMinutes,
    required this.maxHours,
  });

  factory SecurityOverview.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> m(String k) =>
        (json[k] as Map?)?.cast<String, dynamic>() ?? const {};
    final admins = m('admins'),
        sessions = m('sessions'),
        day = m('last_24h'),
        cfg = m('config');
    return SecurityOverview(
      bootstrapSuperAdmins: _int(admins['bootstrap_super_admins']),
      activeManaged: _int(admins['active_managed']),
      suspended: _int(admins['suspended']),
      activeSuperAdmins: _int(admins['active_super_admins']),
      activeSessions: _int(sessions['active']),
      signIns24h: _int(day['sign_ins']),
      signInsDenied24h: _int(day['sign_ins_denied']),
      accessDenied24h: _int(day['access_denied']),
      failures24h: _int(day['failures']),
      audit: AuditVerification.fromJson(m('audit')),
      idleMinutes: _int(cfg['session_idle_minutes']),
      maxHours: _int(cfg['session_max_hours']),
    );
  }

  final int bootstrapSuperAdmins;
  final int activeManaged;
  final int suspended;
  final int activeSuperAdmins;
  final int activeSessions;
  final int signIns24h;
  final int signInsDenied24h;
  final int accessDenied24h;
  final int failures24h;
  final AuditVerification audit;
  final int idleMinutes;
  final int maxHours;

  /// Things an administrator should look at, most serious first.
  List<String> get alerts => [
    if (!audit.ok)
      'Audit log integrity check failed: ${audit.problem ?? 'unknown problem'}',
    if (signInsDenied24h > 0)
      '$signInsDenied24h refused admin sign-in${signInsDenied24h == 1 ? '' : 's'} in the last 24 hours',
    if (accessDenied24h > signInsDenied24h)
      '${accessDenied24h - signInsDenied24h} denied request${accessDenied24h - signInsDenied24h == 1 ? '' : 's'} in the last 24 hours',
    if (failures24h > 0)
      '$failures24h failed change${failures24h == 1 ? '' : 's'} in the last 24 hours',
  ];
}

class HealthStatus {
  const HealthStatus({
    required this.ok,
    required this.firebaseEnabled,
    required this.model,
  });

  factory HealthStatus.fromJson(Map<String, dynamic> json) => HealthStatus(
    ok: json['status'] == 'ok',
    firebaseEnabled: json['firebase_enabled'] == true,
    model: _str(json['ollama_model']) ?? 'unknown',
  );

  final bool ok;
  final bool firebaseEnabled;
  final String model;
}

class ResourceItem {
  const ResourceItem({
    required this.id,
    required this.name,
    required this.mediaType,
    required this.sizeBytes,
    required this.createdAt,
  });

  factory ResourceItem.fromJson(Map<String, dynamic> json) => ResourceItem(
    id: '${json['id']}',
    name: _str(json['name']) ?? 'Untitled',
    mediaType: _str(json['media_type']) ?? '',
    sizeBytes: _int(json['size_bytes']),
    createdAt: DateTime.tryParse('${json['created_at']}'),
  );

  final String id;
  final String name;
  final String mediaType;
  final int sizeBytes;
  final DateTime? createdAt;
}

class AdminSummary {
  const AdminSummary({
    required this.totalModules,
    required this.publishedModules,
    required this.totalLessons,
    required this.verifiedEntries,
    required this.uploadedResources,
    required this.quizAttempts,
    required this.lessonsCompleted,
    required this.recentUploads,
  });

  factory AdminSummary.fromJson(Map<String, dynamic> json) {
    var completed = 0;
    final activity = json['activity'];
    if (activity is List) {
      for (final a in activity) {
        if (a is Map && a['type'] == 'lesson_completed') {
          completed = _int(a['count']);
        }
      }
    }
    final uploads = json['recent_uploads'];
    return AdminSummary(
      totalModules: _int(json['total_modules']),
      publishedModules: _int(json['published_modules']),
      totalLessons: _int(json['total_lessons']),
      verifiedEntries: _int(json['verified_dictionary_entries']),
      uploadedResources: _int(json['uploaded_resources']),
      quizAttempts: _int(json['quiz_attempts']),
      lessonsCompleted: completed,
      recentUploads: uploads is List
          ? [
              for (final u in uploads)
                if (u is Map<String, dynamic>) ResourceItem.fromJson(u),
            ]
          : const [],
    );
  }

  final int totalModules;
  final int publishedModules;
  final int totalLessons;
  final int verifiedEntries;
  final int uploadedResources;
  final int quizAttempts;
  final int lessonsCompleted;
  final List<ResourceItem> recentUploads;
}

/// A lesson as the admin edits it. Fields the admin UI does not edit
/// (quiz, media, keywords...) are kept in [extra] so saving never drops them.
class LessonDraft {
  LessonDraft({
    required this.title,
    required this.content,
    Map<String, dynamic>? extra,
  }) : extra = extra ?? {};

  factory LessonDraft.fromJson(Map<String, dynamic> json) {
    final extra = Map<String, dynamic>.of(json)
      ..remove('index')
      ..remove('completed')
      ..remove('title')
      ..remove('content');
    return LessonDraft(
      title: '${json['title'] ?? ''}',
      content: '${json['content'] ?? ''}',
      extra: extra,
    );
  }

  String title;
  String content;
  final Map<String, dynamic> extra;

  int get quizCount =>
      extra['quiz'] is List ? (extra['quiz'] as List).length : 0;

  /// The lesson's quiz questions, as the editor works with them.
  List<QuizQuestionDraft> get quiz => [
    for (final q in extra['quiz'] is List ? extra['quiz'] as List : const [])
      if (q is Map) QuizQuestionDraft.fromJson(Map<String, dynamic>.from(q)),
  ];

  set quiz(List<QuizQuestionDraft> questions) =>
      extra['quiz'] = [for (final q in questions) q.toJson()];

  /// Body accepted by the backend's LessonInput model.
  Map<String, dynamic> toInput() => {
    for (final e in extra.entries)
      if (e.value != null) e.key: e.value,
    'title': title.trim(),
    'content': content.trim(),
  };
}

/// One multiple-choice question of a lesson quiz. [problem] mirrors the
/// server's QuizQuestionInput checks so the admin sees them before saving.
class QuizQuestionDraft {
  const QuizQuestionDraft({
    required this.question,
    required this.choices,
    required this.correctAnswerIndex,
    this.explanation,
  });

  factory QuizQuestionDraft.fromJson(Map<String, dynamic> json) =>
      QuizQuestionDraft(
        question: '${json['question'] ?? ''}',
        choices: [
          for (final c
              in json['choices'] is List ? json['choices'] as List : const [])
            '$c',
        ],
        correctAnswerIndex: _int(json['correct_answer_index']),
        explanation: json['explanation'] is String
            ? json['explanation'] as String
            : null,
      );

  static const minChoices = 2;
  static const maxChoices = 6;

  final String question;
  final List<String> choices;
  final int correctAnswerIndex;
  final String? explanation;

  static String _collapse(String text) =>
      text.trim().split(RegExp(r'\s+')).join(' ');

  /// Plain reason the server would refuse this question, or null.
  String? get problem {
    final q = question.trim();
    if (q.isEmpty) return 'Write the question.';
    if (q.length > 1000) {
      return 'The question can have at most 1000 characters.';
    }
    if (choices.length < minChoices || choices.length > maxChoices) {
      return 'A question needs $minChoices to $maxChoices answer choices.';
    }
    final seen = <String>{};
    for (final c in choices) {
      final text = _collapse(c);
      if (text.isEmpty || text.length > 300) {
        return 'Each answer choice needs 1 to 300 characters.';
      }
      if (!seen.add(text.toLowerCase())) {
        return 'A question cannot have the same answer choice twice.';
      }
    }
    if (correctAnswerIndex < 0 || correctAnswerIndex >= choices.length) {
      return 'Choose the correct answer.';
    }
    if ((explanation ?? '').trim().length > 2000) {
      return 'The explanation can have at most 2000 characters.';
    }
    return null;
  }

  /// Key used to spot the same question twice in one lesson.
  String get duplicateKey => _collapse(question).toLowerCase();

  Map<String, dynamic> toJson() {
    final note = explanation?.trim() ?? '';
    return {
      'question': question.trim(),
      'choices': [for (final c in choices) c.trim()],
      'correct_answer_index': correctAnswerIndex,
      'explanation': note.isEmpty ? null : note,
    };
  }
}

class LearnModule {
  const LearnModule({
    required this.id,
    required this.title,
    required this.description,
    required this.isPublished,
    required this.lessons,
    this.updatedAt,
  });

  factory LearnModule.fromJson(Map<String, dynamic> json) {
    final lessons = json['lessons'];
    return LearnModule(
      id: _int(json['id']),
      title: '${json['title'] ?? ''}',
      description: '${json['description'] ?? ''}',
      isPublished: json['is_published'] == true,
      updatedAt: json['updated_at'] is String
          ? json['updated_at'] as String
          : null,
      lessons: lessons is List
          ? [
              for (final l in lessons)
                if (l is Map<String, dynamic>) LessonDraft.fromJson(l),
            ]
          : const [],
    );
  }

  final int id;
  final String title;
  final String description;
  final bool isPublished;
  final List<LessonDraft> lessons;

  /// Server time of the last change; sent back on save so a newer change made
  /// by someone else is not overwritten.
  final String? updatedAt;

  int get quizCount => lessons.fold(0, (sum, l) => sum + l.quizCount);
}

class DictionaryEntry {
  const DictionaryEntry({
    required this.id,
    required this.subanenWord,
    required this.englishTranslation,
    this.bisayaTranslation,
    this.definition,
    this.exampleSentence,
    this.pronunciation,
    this.module,
    this.topic,
    this.source,
    this.audioUrl,
    required this.isVerified,
    required this.isActive,
  });

  factory DictionaryEntry.fromJson(Map<String, dynamic> json) =>
      DictionaryEntry(
        id: _int(json['id']),
        subanenWord: '${json['subanen_word'] ?? ''}',
        englishTranslation: '${json['english_translation'] ?? ''}',
        bisayaTranslation: _str(json['bisaya_translation']),
        definition: _str(json['definition']),
        exampleSentence: _str(json['example_sentence']),
        pronunciation: _str(json['pronunciation']),
        module: _str(json['module']),
        topic: _str(json['topic']),
        source: _str(json['source']),
        audioUrl: _str(json['audio_url']),
        isVerified: json['is_verified'] == true,
        isActive: json['is_active'] != false,
      );

  final int id;
  final String subanenWord;
  final String englishTranslation;
  final String? bisayaTranslation;
  final String? definition;
  final String? exampleSentence;
  final String? pronunciation;
  final String? module;
  final String? topic;
  final String? source;

  /// Pronunciation recording on the server (`/resources/{id}`), or null.
  final String? audioUrl;
  final bool isVerified;
  final bool isActive;

  /// Editable text fields keyed by their backend names.
  Map<String, String?> get textFields => {
    'subanen_word': subanenWord,
    'english_translation': englishTranslation,
    'bisaya_translation': bisayaTranslation,
    'definition': definition,
    'example_sentence': exampleSentence,
    'pronunciation': pronunciation,
    'module': module,
    'topic': topic,
    'source': source,
  };
}

/// A file uploaded to the LearnLite server (POST /admin/resources). Lessons
/// and dictionary entries point to it with [url]; phones download it during
/// content sync.
class AdminResource {
  const AdminResource({
    required this.id,
    required this.name,
    required this.mediaType,
    required this.sizeBytes,
    required this.url,
  });

  factory AdminResource.fromJson(Map<String, dynamic> json) => AdminResource(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    mediaType: '${json['media_type'] ?? ''}',
    sizeBytes: _int(json['size_bytes']),
    url: '${json['url'] ?? ''}',
  );

  final String id;
  final String name;
  final String mediaType;
  final int sizeBytes;
  final String url;
}

/// What kind of file a media field takes, with the extensions the server
/// accepts for it (ALLOWED_RESOURCE_TYPES in the backend).
enum MediaKind {
  audio(['mp3', 'm4a', 'wav', 'ogg'], 'Audio'),
  image(['png', 'jpg', 'jpeg', 'webp'], 'Picture');

  const MediaKind(this.extensions, this.label);
  final List<String> extensions;
  final String label;

  /// The lesson field that holds this kind of file.
  String get lessonKey => this == audio ? 'audio_url' : 'image_url';
}

/// Largest file the server accepts (MAX_UPLOAD_BYTES).
const maxUploadBytes = 25 * 1024 * 1024;

// ---- Learner progress reports (decision D8) ----

/// One learner's latest progress report, as listed on the Learners page.
class LearnerSummary {
  const LearnerSummary({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.username,
    required this.reportedAt,
    required this.xp,
    required this.streakDays,
    required this.lessonsCompleted,
    required this.quizAttempts,
    required this.quizAveragePercent,
    required this.lastActiveAt,
    required this.modulesFinished,
    required this.modulesTotal,
  });

  factory LearnerSummary.fromJson(Map<String, dynamic> j) => LearnerSummary(
    uid: '${j['uid'] ?? ''}',
    email: _str(j['email']),
    displayName: '${j['display_name'] ?? ''}',
    username: '${j['username'] ?? ''}',
    reportedAt: _date(j['reported_at']),
    xp: _int(j['xp']),
    streakDays: _int(j['streak_days']),
    lessonsCompleted: _int(j['lessons_completed']),
    quizAttempts: _int(j['quiz_attempts']),
    quizAveragePercent: j['quiz_average_percent'] is num
        ? _int(j['quiz_average_percent'])
        : null,
    lastActiveAt: _date(j['last_active_at']),
    modulesFinished: _int(j['modules_finished']),
    modulesTotal: _int(j['modules_total']),
  );

  final String uid;
  final String? email;
  final String displayName;
  final String username;
  final DateTime? reportedAt;
  final int xp;
  final int streakDays;
  final int lessonsCompleted;
  final int quizAttempts;
  final int? quizAveragePercent;
  final DateTime? lastActiveAt;
  final int modulesFinished;
  final int modulesTotal;

  /// Best name to show: full name, then username, then email, then UID.
  String get name => displayName.trim().isNotEmpty
      ? displayName.trim()
      : username.trim().isNotEmpty
      ? username.trim()
      : email ?? uid;
}

class ModuleProgress {
  const ModuleProgress({
    required this.title,
    required this.lessonsTotal,
    required this.lessonsCompleted,
    required this.bestQuizPercent,
  });

  factory ModuleProgress.fromJson(Map<String, dynamic> j) => ModuleProgress(
    title: '${j['title'] ?? ''}',
    lessonsTotal: _int(j['lessons_total']),
    lessonsCompleted: _int(j['lessons_completed']),
    bestQuizPercent: j['best_quiz_percent'] is num
        ? _int(j['best_quiz_percent'])
        : null,
  );

  final String title;
  final int lessonsTotal;
  final int lessonsCompleted;
  final int? bestQuizPercent;

  double get fraction => lessonsTotal == 0
      ? 0
      : (lessonsCompleted / lessonsTotal).clamp(0, 1).toDouble();
}

class MissedWord {
  const MissedWord({
    required this.word,
    required this.answer,
    required this.misses,
  });

  factory MissedWord.fromJson(Map<String, dynamic> j) => MissedWord(
    word: '${j['word'] ?? ''}',
    answer: '${j['answer'] ?? ''}',
    misses: _int(j['misses']),
  );

  final String word;
  final String answer;
  final int misses;
}

class LearnerDetail {
  const LearnerDetail({
    required this.summary,
    required this.modules,
    required this.missedWords,
    required this.vocabularyQuizzes,
  });

  factory LearnerDetail.fromJson(Map<String, dynamic> j) => LearnerDetail(
    summary: LearnerSummary.fromJson(j),
    modules: [
      for (final m in j['modules'] as List? ?? const [])
        ModuleProgress.fromJson(m as Map<String, dynamic>),
    ],
    missedWords: [
      for (final w in j['missed_words'] as List? ?? const [])
        MissedWord.fromJson(w as Map<String, dynamic>),
    ],
    vocabularyQuizzes: _int(j['vocabulary_quizzes']),
  );

  final LearnerSummary summary;
  final List<ModuleProgress> modules;
  final List<MissedWord> missedWords;
  final int vocabularyQuizzes;
}

class ModuleClassProgress {
  const ModuleClassProgress({
    required this.title,
    required this.learners,
    required this.started,
    required this.finished,
    required this.averageCompletionPercent,
  });

  factory ModuleClassProgress.fromJson(Map<String, dynamic> j) =>
      ModuleClassProgress(
        title: '${j['title'] ?? ''}',
        learners: _int(j['learners']),
        started: _int(j['started']),
        finished: _int(j['finished']),
        averageCompletionPercent: _int(j['average_completion_percent']),
      );

  final String title;
  final int learners;
  final int started;
  final int finished;
  final int averageCompletionPercent;
}

class ClassReport {
  const ClassReport({
    required this.learners,
    required this.activeLast7Days,
    required this.lessonsCompleted,
    required this.quizAveragePercent,
    required this.modules,
    required this.missedWords,
  });

  factory ClassReport.fromJson(Map<String, dynamic> j) => ClassReport(
    learners: _int(j['learners']),
    activeLast7Days: _int(j['active_last_7_days']),
    lessonsCompleted: _int(j['lessons_completed']),
    quizAveragePercent: j['quiz_average_percent'] is num
        ? _int(j['quiz_average_percent'])
        : null,
    modules: [
      for (final m in j['modules'] as List? ?? const [])
        ModuleClassProgress.fromJson(m as Map<String, dynamic>),
    ],
    missedWords: [
      for (final w in j['missed_words'] as List? ?? const [])
        MissedWord.fromJson(w as Map<String, dynamic>),
    ],
  );

  final int learners;
  final int activeLast7Days;
  final int lessonsCompleted;
  final int? quizAveragePercent;
  final List<ModuleClassProgress> modules;
  final List<MissedWord> missedWords;
}

/// A learner account as this classroom server knows it (learner_accounts):
/// created on the learner's first sign-in to the server. Separate from the
/// progress report, which a learner sends only when syncing.
class LearnerAccount {
  const LearnerAccount({
    required this.uid,
    required this.email,
    required this.status,
    required this.statusReason,
    required this.statusChangedAt,
    required this.lastSignInAt,
    required this.version,
  });

  factory LearnerAccount.fromJson(Map<String, dynamic> j) => LearnerAccount(
    uid: '${j['uid'] ?? ''}',
    email: _str(j['email']),
    status: '${j['status'] ?? 'active'}',
    statusReason: _str(j['status_reason']),
    statusChangedAt: _date(j['status_changed_at']),
    lastSignInAt: _date(j['last_sign_in_at']),
    version: _int(j['version']),
  );

  final String uid;
  final String? email;

  /// `active` or `deactivated`.
  final String status;
  final String? statusReason;
  final DateTime? statusChangedAt;
  final DateTime? lastSignInAt;

  /// For optimistic concurrency: sent back as `expected_version`.
  final int version;

  bool get isDeactivated => status == 'deactivated';
}

/// An in-app announcement, as the admin console sees it.
class AdminNotification {
  const AdminNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.targetUid,
    required this.createdBy,
    required this.createdAt,
    required this.expiresAt,
    required this.withdrawnAt,
    required this.delivered,
    required this.read,
  });

  factory AdminNotification.fromJson(Map<String, dynamic> j) =>
      AdminNotification(
        id: _int(j['id']),
        title: '${j['title'] ?? ''}',
        body: '${j['body'] ?? ''}',
        targetUid: _str(j['target_uid']),
        createdBy: '${j['created_by'] ?? ''}',
        createdAt: _date(j['created_at']),
        expiresAt: _date(j['expires_at']),
        withdrawnAt: _date(j['withdrawn_at']),
        delivered: _int(j['delivered']),
        read: _int(j['read']),
      );

  final int id;
  final String title;
  final String body;

  /// Null: every learner.
  final String? targetUid;
  final String createdBy;
  final DateTime? createdAt;
  final DateTime? expiresAt;
  final DateTime? withdrawnAt;

  /// Learners whose app fetched it, and those who opened it.
  final int delivered;
  final int read;

  bool get isWithdrawn => withdrawnAt != null;
  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());
}

/// A suspected incident reported by a learner (stage 6). The reporter is
/// null for roles without `learners.view`; the server leaves it out.
class SecurityReport {
  const SecurityReport({
    required this.id,
    required this.category,
    required this.description,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.handledBy,
    required this.resolutionNote,
    required this.version,
    required this.reporterUid,
    required this.reporterEmail,
  });

  factory SecurityReport.fromJson(Map<String, dynamic> j) => SecurityReport(
    id: _int(j['id']),
    category: '${j['category'] ?? 'other'}',
    description: '${j['description'] ?? ''}',
    status: '${j['status'] ?? 'open'}',
    createdAt: _date(j['created_at']),
    updatedAt: _date(j['updated_at']),
    handledBy: _str(j['handled_by']),
    resolutionNote: _str(j['resolution_note']),
    version: _int(j['version']),
    reporterUid: _str(j['reporter_uid']),
    reporterEmail: _str(j['reporter_email']),
  );

  static const categoryLabels = {
    'account_access': 'Someone else used the account',
    'suspicious_message': 'Suspicious message or link',
    'lost_device': 'Lost or stolen phone',
    'data_privacy': 'Information shown or shared wrongly',
    'other': 'Something else',
  };

  final int id;
  final String category;
  final String description;

  /// open, reviewing or closed.
  final String status;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? handledBy;
  final String? resolutionNote;
  final int version;
  final String? reporterUid;
  final String? reporterEmail;

  String get categoryLabel => categoryLabels[category] ?? category;
}

/// One suspicious-activity flag: a prompt to look, not proof.
class SecurityFlag {
  const SecurityFlag({
    required this.kind,
    required this.subject,
    required this.count,
    required this.message,
    required this.high,
  });

  factory SecurityFlag.fromJson(Map<String, dynamic> j) => SecurityFlag(
    kind: '${j['kind'] ?? ''}',
    subject: '${j['subject'] ?? ''}',
    count: _int(j['count']),
    message: '${j['message'] ?? ''}',
    high: j['severity'] == 'high',
  );

  final String kind;

  /// The account ID or network address the flag is about.
  final String subject;
  final int count;
  final String message;
  final bool high;
}

/// A learner sign-in or sign-out, or a refused request.
class LearnerActivityEvent {
  const LearnerActivityEvent({
    required this.kind,
    required this.uid,
    required this.email,
    required this.ip,
    required this.detail,
    required this.at,
  });

  factory LearnerActivityEvent.fromJson(Map<String, dynamic> j) =>
      LearnerActivityEvent(
        kind: '${j['kind'] ?? ''}',
        uid: '${j['uid'] ?? ''}',
        email: _str(j['email']),
        ip: '${j['ip'] ?? ''}',
        detail: '${j['path'] ?? j['user_agent'] ?? ''}',
        at: _date(j['recorded_at']),
      );

  final String kind;
  final String uid;
  final String? email;
  final String ip;
  final String detail;
  final DateTime? at;
}

/// Learner sign-ins, refused requests and flags (`security.view`).
class LearnerActivity {
  const LearnerActivity({
    required this.signIns24h,
    required this.refused24h,
    required this.openReports,
    required this.flags,
    required this.signIns,
    required this.refused,
  });

  factory LearnerActivity.fromJson(Map<String, dynamic> j) {
    final last = (j['last_24h'] as Map?)?.cast<String, dynamic>() ?? const {};
    List<Map<String, dynamic>> rows(Object? v) => [
      for (final r in (v as List?) ?? const [])
        (r as Map).cast<String, dynamic>(),
    ];
    return LearnerActivity(
      signIns24h: _int(last['sign_ins']),
      refused24h: _int(last['refused']),
      openReports: _int(j['open_reports']),
      flags: [for (final f in rows(j['flags'])) SecurityFlag.fromJson(f)],
      signIns: [
        for (final e in rows(j['sign_ins'])) LearnerActivityEvent.fromJson(e),
      ],
      refused: [
        for (final e in rows(j['refused'])) LearnerActivityEvent.fromJson(e),
      ],
    );
  }

  final int signIns24h;
  final int refused24h;
  final int openReports;
  final List<SecurityFlag> flags;
  final List<LearnerActivityEvent> signIns;
  final List<LearnerActivityEvent> refused;
}
