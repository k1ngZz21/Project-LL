import 'tutor_gateway.dart';

/// Where a Tutor message stands.
enum TutorStoredStatus {
  /// Sent and not answered yet. Found when the screen opens, it means the
  /// app was closed while waiting: shown as not answered, with Retry.
  pending,
  done,
  failed,

  /// The learner stopped the reply.
  cancelled,
}

/// One saved message of a Tutor conversation.
class TutorStoredMessage {
  const TutorStoredMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.status,
    this.isNotice = false,
  });

  final int id;
  final TutorMessageRole role;
  final String content;
  final TutorStoredStatus status;

  /// A note from the app, not from the learner or the Tutor.
  final bool isNotice;
}

/// Keeps Tutor conversations and unsent drafts on the phone (SQLite), so a
/// closed screen, a lost connection or an app restart never loses them.
/// Nothing here is sent anywhere.
abstract interface class TutorChatStore {
  Future<List<TutorStoredMessage>> loadTutorChat(String conversation);

  Future<int> addTutorChatMessage(
    String conversation, {
    required TutorMessageRole role,
    required String content,
    required TutorStoredStatus status,
    bool isNotice = false,
  });

  Future<void> setTutorChatStatus(int id, TutorStoredStatus status);

  /// "New conversation": the messages are kept but no longer shown.
  Future<void> archiveTutorChat(String conversation);

  Future<String> readTutorDraft(String conversation);

  Future<void> saveTutorDraft(String conversation, String text);
}

/// Encodes rows of `tutor_messages` (see `LearningDatabase`).
TutorStoredMessage tutorStoredMessageFromRow(Map<String, Object?> row) {
  final role = row['role'];
  return TutorStoredMessage(
    id: row['id']! as int,
    role: role == 'user' ? TutorMessageRole.user : TutorMessageRole.assistant,
    content: row['content']! as String,
    status: TutorStoredStatus.values.firstWhere(
      (value) => value.name == row['status'],
      orElse: () => TutorStoredStatus.done,
    ),
    isNotice: role == 'notice',
  );
}

String tutorStoredRole(TutorMessageRole role, {bool isNotice = false}) =>
    isNotice ? 'notice' : role.name;

/// Keeps the conversation in memory only; for tests and for an app without
/// a database.
class MemoryTutorChatStore implements TutorChatStore {
  final Map<String, List<TutorStoredMessage>> _chats = {};
  final Map<String, List<TutorStoredMessage>> archived = {};
  final Map<String, String> drafts = {};
  int _nextId = 1;

  List<TutorStoredMessage> messages(String conversation) =>
      List.unmodifiable(_chats[conversation] ?? const []);

  @override
  Future<List<TutorStoredMessage>> loadTutorChat(String conversation) async =>
      messages(conversation);

  @override
  Future<int> addTutorChatMessage(
    String conversation, {
    required TutorMessageRole role,
    required String content,
    required TutorStoredStatus status,
    bool isNotice = false,
  }) async {
    final id = _nextId++;
    (_chats[conversation] ??= []).add(
      TutorStoredMessage(
        id: id,
        role: role,
        content: content,
        status: status,
        isNotice: isNotice,
      ),
    );
    return id;
  }

  @override
  Future<void> setTutorChatStatus(int id, TutorStoredStatus status) async {
    for (final list in _chats.values) {
      for (var i = 0; i < list.length; i++) {
        final message = list[i];
        if (message.id == id) {
          list[i] = TutorStoredMessage(
            id: id,
            role: message.role,
            content: message.content,
            status: status,
            isNotice: message.isNotice,
          );
        }
      }
    }
  }

  @override
  Future<void> archiveTutorChat(String conversation) async {
    final current = _chats.remove(conversation) ?? const [];
    (archived[conversation] ??= []).addAll(current);
  }

  @override
  Future<String> readTutorDraft(String conversation) async =>
      drafts[conversation] ?? '';

  @override
  Future<void> saveTutorDraft(String conversation, String text) async {
    if (text.trim().isEmpty) {
      drafts.remove(conversation);
    } else {
      drafts[conversation] = text;
    }
  }
}
