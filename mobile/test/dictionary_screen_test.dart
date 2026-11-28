import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/features/content/content_gateway.dart';
import 'package:learnlite/features/content/dictionary_screen.dart';
import 'package:learnlite/features/content/local_vocabulary.dart';

void main() {
  testWidgets('unverified dictionary results show a Pending review badge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DictionaryScreen(gateway: _SearchGateway())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'gempya');
    await tester.tap(find.text('Search dictionary'));
    await tester.pumpAndSettle();

    expect(find.text('gempya gendao'), findsOneWidget);
    expect(find.byKey(const ValueKey('dictionary-pending-7')), findsOneWidget);
    expect(find.text('Pending review'), findsOneWidget);
    expect(find.byKey(const ValueKey('dictionary-verified-8')), findsOneWidget);
    expect(find.text('Verified'), findsOneWidget);
    expect(find.text('2 results'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('dictionary-pending-note')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('dictionary-initial')), findsNothing);
  });

  Future<void> pumpDictionary(
    WidgetTester tester,
    DictionaryGateway gateway,
  ) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: DictionaryScreen(gateway: gateway))),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('initial screen: one offline indicator, browse, no clutter', (
    tester,
  ) async {
    await pumpDictionary(tester, _SearchGateway());

    expect(find.text('Search the dictionary'), findsOneWidget);
    expect(find.byKey(const ValueKey('dictionary-offline')), findsOneWidget);
    expect(find.textContaining(RegExp('offline', caseSensitive: false)),
        findsOneWidget,
        reason: 'offline is stated once, by the "Works offline" chip');
    expect(find.text('Offline content'), findsNothing);
    expect(find.text('Browse vocabulary'), findsOneWidget);
    expect(find.byKey(const ValueKey('dictionary-initial')), findsOneWidget);
    expect(find.text('From'), findsOneWidget);
    expect(find.text('To'), findsOneWidget);
  });

  testWidgets('browse vocabulary opens the vocabulary reference', (
    tester,
  ) async {
    await pumpDictionary(tester, _SearchGateway());
    await tester.tap(find.text('Browse vocabulary'));
    await tester.pumpAndSettle();
    expect(find.text('Offline Vocabulary Reference'), findsWidgets);
    expect(find.text('Search the dictionary'), findsNothing,
        reason: 'the reference page is on top');
  });

  testWidgets('a search with no match explains it', (tester) async {
    await pumpDictionary(tester, _SearchGateway(results: const []));
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.tap(find.text('Search dictionary'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('dictionary-no-results')), findsOneWidget);
    expect(find.text('No matching word found'), findsOneWidget);
  });

  testWidgets('a failed search shows the error and can retry', (tester) async {
    final gateway = _SearchGateway(failFirst: true);
    await pumpDictionary(tester, gateway);
    await tester.enterText(find.byType(TextField), 'gempya');
    await tester.tap(find.text('Search dictionary'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('dictionary-error')), findsOneWidget);
    expect(find.text('The vocabulary could not be read.'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dictionary-error')), findsNothing);
    expect(find.text('gempya gendao'), findsOneWidget);
  });
}

class _SearchGateway implements DictionaryGateway {
  _SearchGateway({this.results, this.failFirst = false});

  final List<DictionaryTranslation>? results;
  bool failFirst;

  @override
  Future<List<DictionaryTranslation>> searchDictionary(
    String query, {
    String sourceLanguage = 'Subanen',
    String targetLanguage = 'English',
  }) async {
    if (failFirst) {
      failFirst = false;
      throw const FormatException('The vocabulary could not be read.');
    }
    return results ?? _defaultResults;
  }

  static const _defaultResults = [
    DictionaryTranslation(
      entry: DictionaryEntry(
        id: 8,
        subanenWord: 'verified word',
        englishTranslation: 'verified meaning',
        isVerified: true,
      ),
      sourceLanguage: 'Subanen',
      targetLanguage: 'English',
      translation: 'verified meaning',
    ),
    DictionaryTranslation(
      entry: DictionaryEntry(
        id: 7,
        subanenWord: 'gempya gendao',
        englishTranslation: 'Good day',
        reviewStatus: 'Pending review',
      ),
      sourceLanguage: 'Subanen',
      targetLanguage: 'English',
      translation: 'Good day',
    ),
  ];

  @override
  Future<LocalVocabularyCatalog> localVocabulary() async =>
      const LocalVocabularyCatalog(
        vocabulary: [],
        starterList: [],
        stillNeeded: [],
        sourceRowCounts: {},
      );

  @override
  Future<List<String>> recentDictionarySearches() async => const [];

  @override
  Future<void> recordDictionarySearch(String query) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
