import 'dart:typed_data';

import 'local_vocabulary.dart';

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
    this.audioUrl,
    this.source,
    this.reviewStatus,
    this.isVerified = false,
  });

  final int id;
  final String subanenWord;
  final String englishTranslation;
  final String? bisayaTranslation;
  final String? definition;
  final String? exampleSentence;
  final String? pronunciation;
  final String? module;
  final String? topic;
  final String? audioUrl;
  final String? source;
  final String? reviewStatus;

  /// Whether an administrator verified this entry against a cited source.
  /// Unverified entries must be shown with a "Pending review" label.
  final bool isVerified;

  factory DictionaryEntry.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final word = json['subanen_word'];
    final translation = json['english_translation'];
    if (id is! int || word is! String || translation is! String) {
      throw const FormatException('Dictionary entry fields are missing.');
    }
    return DictionaryEntry(
      id: id,
      subanenWord: word,
      englishTranslation: translation,
      bisayaTranslation: json['bisaya_translation'] as String?,
      definition: json['definition'] as String?,
      exampleSentence: json['example_sentence'] as String?,
      pronunciation: json['pronunciation'] as String?,
      module: json['module'] as String?,
      topic: json['topic'] as String?,
      audioUrl: json['audio_url'] as String?,
      source: json['source'] as String?,
      reviewStatus: json['review_status'] as String?,
      isVerified: json['is_verified'] == true,
    );
  }
}

class DictionaryTranslation {
  const DictionaryTranslation({
    required this.entry,
    required this.sourceLanguage,
    required this.targetLanguage,
    required this.translation,
  });

  final DictionaryEntry entry;
  final String sourceLanguage;
  final String targetLanguage;
  final String translation;

  factory DictionaryTranslation.fromJson(Map<String, dynamic> json) =>
      DictionaryTranslation(
        entry: DictionaryEntry.fromJson(json['entry'] as Map<String, dynamic>),
        sourceLanguage: json['source_language'] as String,
        targetLanguage: json['target_language'] as String,
        translation: json['translation'] as String,
      );
}

class ContentPackDescriptor {
  const ContentPackDescriptor({
    required this.id,
    required this.type,
    required this.title,
    required this.sizeBytes,
    this.downloaded = false,
  });

  final String id;
  final String type;
  final String title;
  final int sizeBytes;
  final bool downloaded;

  factory ContentPackDescriptor.fromJson(
    Map<String, dynamic> json, {
    bool downloaded = false,
  }) {
    final id = json['id'];
    final type = json['type'];
    final title = json['title'];
    if (id is! String || type is! String || title is! String) {
      throw const FormatException('Content pack fields are missing.');
    }
    return ContentPackDescriptor(
      id: id,
      type: type,
      title: title,
      sizeBytes: json['size_bytes'] is int ? json['size_bytes'] as int : 0,
      downloaded: downloaded,
    );
  }
}

class VocabularyQuizResponse {
  const VocabularyQuizResponse({
    required this.english,
    required this.selectedAnswer,
    required this.correctAnswer,
  });

  final String english;
  final String selectedAnswer;
  final String correctAnswer;

  bool get isCorrect => selectedAnswer == correctAnswer;

  Map<String, String> toJson() => {
    'english': english,
    'selected_answer': selectedAnswer,
    'correct_answer': correctAnswer,
  };

  factory VocabularyQuizResponse.fromJson(Map<String, dynamic> json) {
    final english = json['english'];
    final selectedAnswer = json['selected_answer'];
    final correctAnswer = json['correct_answer'];
    if (english is! String ||
        selectedAnswer is! String ||
        correctAnswer is! String) {
      throw const FormatException('Vocabulary quiz answer fields are missing.');
    }
    return VocabularyQuizResponse(
      english: english,
      selectedAnswer: selectedAnswer,
      correctAnswer: correctAnswer,
    );
  }
}

class VocabularyQuizAttempt {
  const VocabularyQuizAttempt({
    required this.id,
    required this.category,
    required this.completedAt,
    required this.responses,
  });

  final String id;
  final String category;
  final DateTime completedAt;
  final List<VocabularyQuizResponse> responses;

  int get correctAnswers =>
      responses.where((answer) => answer.isCorrect).length;
  int get totalQuestions => responses.length;
  int get score =>
      totalQuestions == 0 ? 0 : (100 * correctAnswers / totalQuestions).round();

  Map<String, dynamic> toHistoryJson() => {
    'category': category,
    'responses': responses.map((answer) => answer.toJson()).toList(),
  };

  factory VocabularyQuizAttempt.fromHistory(Map<String, dynamic> json) {
    final id = json['id'];
    final completedAt = json['created_at'];
    final eventData = json['event_data'];
    if (id is! String ||
        completedAt is! String ||
        eventData is! Map ||
        eventData['category'] is! String ||
        eventData['responses'] is! List) {
      throw const FormatException('Vocabulary quiz history is incomplete.');
    }
    return VocabularyQuizAttempt(
      id: id,
      category: eventData['category'] as String,
      completedAt: DateTime.parse(completedAt),
      responses: (eventData['responses'] as List)
          .map(
            (answer) => VocabularyQuizResponse.fromJson(
              Map<String, dynamic>.from(answer as Map),
            ),
          )
          .toList(),
    );
  }
}

abstract interface class DictionaryGateway {
  Future<LocalVocabularyCatalog> localVocabulary();
  Future<void> setVocabularyLearningStatus({
    required int vocabularyId,
    required bool learned,
    required bool bookmarked,
  });
  Future<VocabularyQuizAttempt> saveVocabularyQuizAttempt({
    required String category,
    required List<VocabularyQuizResponse> responses,
  });
  Future<List<VocabularyQuizAttempt>> fetchVocabularyQuizAttempts();
  Future<List<DictionaryTranslation>> searchDictionary(
    String query, {
    String sourceLanguage = 'Subanen',
    String targetLanguage = 'English',
  });
  Future<List<String>> recentDictionarySearches();
  Future<void> recordDictionarySearch(String query);
  Future<List<ContentPackDescriptor>> availableContentPacks();
  Future<void> downloadContentPack(String id);
  Future<void> removeContentPack(String id);
  Future<List<ContentPackDescriptor>> downloadedContentPacks();
  Future<int> offlineStorageBytes();
  Future<Uint8List?> cachedResource(String path);
  Future<Uint8List> fetchResourceBytes(String path);
}

abstract interface class OfflineSyncStatusGateway {
  Future<String?> offlineSyncNotice();
}
