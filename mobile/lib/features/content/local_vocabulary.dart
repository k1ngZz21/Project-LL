import 'dart:convert';

import 'package:flutter/services.dart';

/// 64-bit FNV-1a over the low and high byte of each value, kept as two
/// 32-bit halves so it gives the same result on Android and on the web
/// (JavaScript numbers cannot hold 64-bit integers exactly). Every
/// intermediate stays below 2^53.
class Fnv1a64 {
  static const _two32 = 0x100000000;
  // Offset basis 0xcbf29ce484222325.
  int _hi = 0xcbf29ce4;
  int _lo = 0x84222325;

  void mix(int value) {
    _byte(value & 0xff);
    _byte((value >> 8) & 0xff);
  }

  void _byte(int byte) {
    _lo = (_lo ^ byte) % _two32;
    // Multiply by the prime 0x100000001b3 = 2^40 + 0x1b3, modulo 2^64.
    final loProduct = _lo * 0x1b3;
    final carry = loProduct ~/ _two32;
    final hiProduct = _hi * 0x1b3 + carry + (_lo % 0x1000000) * 0x100;
    _lo = loProduct % _two32;
    _hi = hiProduct % _two32;
  }

  /// Hex text exactly as the original Android code printed it: Dart's
  /// signed 64-bit `toUnsigned(64).toRadixString(16)`, which shows values
  /// with the top bit set as negative ("-340d…").
  String get hex {
    var hi = _hi;
    var lo = _lo;
    var sign = '';
    if (hi >= 0x80000000) {
      // Two's complement: magnitude = 2^64 - value.
      sign = '-';
      lo = (_two32 - lo) % _two32;
      hi = (_two32 - 1 - hi + (_lo == 0 ? 1 : 0)) % _two32;
    }
    final digits = hi == 0
        ? lo.toRadixString(16)
        : '${hi.toRadixString(16)}${lo.toRadixString(16).padLeft(8, '0')}';
    return '$sign$digits';
  }
}

class LocalVocabularyEntry {
  const LocalVocabularyEntry({
    this.id,
    required this.english,
    required this.bisaya,
    required this.subanen,
    required this.module,
    required this.topic,
    required this.variety,
    required this.alternateForms,
    required this.source,
    required this.reviewStatus,
    required this.notes,
    required this.sourceFile,
    required this.sourceRow,
    this.isLearned = false,
    this.isBookmarked = false,
  });

  final int? id;
  final String english;
  final String bisaya;
  final String subanen;
  final String module;
  final String topic;
  final String variety;
  final String alternateForms;
  final String source;
  final String reviewStatus;
  final String notes;
  final String sourceFile;
  final int sourceRow;
  final bool isLearned;
  final bool isBookmarked;

  bool get needsSubanenForm => subanen.trim().isEmpty;

  /// A copy with a different learned or saved status, for showing a change
  /// on screen before the database write finishes (optimistic update).
  LocalVocabularyEntry withStatus({bool? learned, bool? bookmarked}) =>
      LocalVocabularyEntry(
        id: id,
        english: english,
        bisaya: bisaya,
        subanen: subanen,
        module: module,
        topic: topic,
        variety: variety,
        alternateForms: alternateForms,
        source: source,
        reviewStatus: reviewStatus,
        notes: notes,
        sourceFile: sourceFile,
        sourceRow: sourceRow,
        isLearned: learned ?? isLearned,
        isBookmarked: bookmarked ?? isBookmarked,
      );

  // Entries are immutable, so the lowercase search text is computed once per
  // entry instead of on every keystroke.
  static final _searchableTextCache = Expando<String>('searchableText');

  String get searchableText => _searchableTextCache[this] ??= [
    english,
    bisaya,
    subanen,
    module,
    topic,
    variety,
    alternateForms,
    source,
    notes,
  ].join(' ').toLowerCase();

  String get category => topic.trim().isNotEmpty ? topic.trim() : module.trim();

  /// Row 0 marks an entry added on this device by an admin, not a workbook row.
  bool get isLocalEntry => sourceRow <= 0;

  String get sourceLabel {
    final file = sourceFile.trim().isEmpty
        ? 'LearnLite local entry'
        : sourceFile.trim();
    return isLocalEntry
        ? '$file · added on this device'
        : '$file · row $sourceRow';
  }
}

class LocalVocabularyCatalog {
  const LocalVocabularyCatalog({
    required this.vocabulary,
    required this.starterList,
    required this.stillNeeded,
    required this.sourceRowCounts,
  });

  final List<LocalVocabularyEntry> vocabulary;
  final List<LocalVocabularyEntry> starterList;
  final List<LocalVocabularyEntry> stillNeeded;
  final Map<String, int> sourceRowCounts;

  List<LocalVocabularyEntry> search(
    String query, {
    String source = 'All',
    String category = 'All categories',
  }) {
    final normalized = query.trim().toLowerCase();
    final entries = switch (source) {
      'LearnLite vocabulary' => vocabulary,
      'Starter list' => starterList,
      'Still needed' => stillNeeded,
      _ => [...vocabulary, ...starterList, ...stillNeeded],
    };
    return entries.where((entry) {
      final matchesQuery =
          normalized.isEmpty || entry.searchableText.contains(normalized);
      final matchesCategory =
          category == 'All categories' || entry.category == category;
      return matchesQuery && matchesCategory;
    }).toList();
  }

  List<String> get categories => {
    for (final entry in [...vocabulary, ...starterList, ...stillNeeded])
      if (entry.category.isNotEmpty) entry.category,
  }.toList()..sort();
}

class LocalVocabularyRepository {
  LocalVocabularyRepository({AssetBundle? bundle})
    : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;

  /// Bump when the way workbook columns map to vocabulary fields changes, so
  /// devices re-import even if the JSON files are unchanged.
  static const importerVersion = 1;

  static const assetPaths = [
    'assets/vocabulary/learnlite_subanen_vocabulary.json',
    'assets/vocabulary/learnlite_still_needed.json',
    'assets/vocabulary/subanen_vocabulary_starter_list.json',
  ];

  /// A cheap fingerprint (64-bit FNV-1a) of the bundled vocabulary files and
  /// the importer version. Startup compares it with the stored value and
  /// skips the import when nothing changed.
  Future<String> fingerprint() async {
    final hash = Fnv1a64();
    hash.mix(importerVersion);
    for (final path in assetPaths) {
      for (final unit in (await _bundle.loadString(path)).codeUnits) {
        hash.mix(unit);
      }
      hash.mix(0x1f);
    }
    return 'v$importerVersion:${hash.hex}';
  }

  Future<LocalVocabularyCatalog> load() async {
    final vocabularyData = await _readAsset(assetPaths[0]);
    final neededData = await _readAsset(assetPaths[1]);
    final starterData = await _readAsset(assetPaths[2]);

    final vocabulary = _entries(
      vocabularyData,
      sourceFile: 'LearnLite-Subanen-Vocabulary.xlsx',
      fields: const _Fields(
        english: 'D',
        bisaya: 'E',
        subanen: 'F',
        module: 'B',
        topic: 'C',
        variety: 'G',
        alternateForms: 'H',
        source: 'I',
        reviewStatus: 'K',
        notes: 'L',
      ),
    );
    final needed =
        _entries(
              neededData,
              sourceFile: 'LearnLite-Subanen-Vocabulary.xlsx',
              fields: const _Fields(
                english: 'C',
                bisaya: 'D',
                subanen: 'E',
                module: 'B',
                variety: 'F',
                notes: 'J',
              ),
              reviewStatus: 'Needs Subanen form',
            )
            .where(
              (entry) =>
                  entry.english.isNotEmpty &&
                  !entry.notes.toLowerCase().startsWith('example:'),
            )
            .toList();
    final starter = _entries(
      starterData,
      sourceFile: 'Subanen_Vocabulary_Starter_List.xlsx',
      fields: const _Fields(
        english: 'E',
        bisaya: 'D',
        subanen: 'C',
        module: 'B',
        notes: 'F',
      ),
      reviewStatus: 'Starter list · verify with a fluent speaker',
    );

    return LocalVocabularyCatalog(
      vocabulary: vocabulary,
      starterList: starter,
      stillNeeded: needed,
      sourceRowCounts: {
        'vocabulary': _rowCount(vocabularyData),
        'still_needed': _rowCount(neededData),
        'starter_list': _rowCount(starterData),
      },
    );
  }

  Future<Map<String, dynamic>> _readAsset(String path) async {
    final decoded = jsonDecode(await _bundle.loadString(path));
    if (decoded is! Map<String, dynamic> ||
        decoded['headers'] is! Map ||
        decoded['rows'] is! List) {
      throw FormatException('Vocabulary asset has an invalid structure: $path');
    }
    return decoded;
  }

  int _rowCount(Map<String, dynamic> data) => (data['rows'] as List).length;

  List<LocalVocabularyEntry> _entries(
    Map<String, dynamic> data, {
    required String sourceFile,
    required _Fields fields,
    String? reviewStatus,
  }) {
    final rows = data['rows'] as List;
    final entries = <LocalVocabularyEntry>[];
    for (final item in rows) {
      if (item is! Map<String, dynamic> ||
          item['cells'] is! Map ||
          item['row'] is! int) {
        throw const FormatException(
          'Vocabulary asset contains an invalid row.',
        );
      }
      final cells = Map<String, dynamic>.from(item['cells'] as Map);
      String value(String column) {
        final cell = cells[column];
        return cell is String ? cell.trim() : '';
      }

      final english = value(fields.english);
      final bisaya = value(fields.bisaya);
      final subanen = value(fields.subanen);
      if (english.isEmpty && bisaya.isEmpty && subanen.isEmpty) continue;

      entries.add(
        LocalVocabularyEntry(
          english: english,
          bisaya: bisaya,
          subanen: subanen,
          module: value(fields.module),
          topic: value(fields.topic),
          variety: value(fields.variety),
          alternateForms: value(fields.alternateForms),
          source: value(fields.source),
          reviewStatus: reviewStatus ?? value(fields.reviewStatus),
          notes: value(fields.notes),
          sourceFile: sourceFile,
          sourceRow: item['row'] as int,
        ),
      );
    }
    return entries;
  }
}

class _Fields {
  const _Fields({
    required this.english,
    required this.bisaya,
    required this.subanen,
    this.module = '',
    this.topic = '',
    this.variety = '',
    this.alternateForms = '',
    this.source = '',
    this.reviewStatus = '',
    this.notes = '',
  });

  final String english;
  final String bisaya;
  final String subanen;
  final String module;
  final String topic;
  final String variety;
  final String alternateForms;
  final String source;
  final String reviewStatus;
  final String notes;
}
