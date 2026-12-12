import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../../app/app_colors.dart';
import '../../widgets/async_states.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_search_field.dart';
import '../../widgets/section_header.dart';
import '../../widgets/skeleton.dart';
import '../auth/auth_gateway.dart';
import 'content_gateway.dart';
import 'local_vocabulary.dart';
import 'vocabulary_practice_screen.dart';
import '../../core/localization/app_language.dart';

class LocalVocabularyScreen extends StatefulWidget {
  const LocalVocabularyScreen({required this.gateway, super.key});

  final DictionaryGateway gateway;

  @override
  State<LocalVocabularyScreen> createState() => _LocalVocabularyScreenState();
}

class _LocalVocabularyScreenState extends State<LocalVocabularyScreen> {
  final _queryController = TextEditingController();
  late Future<LocalVocabularyCatalog> _catalogFuture;
  Timer? _searchDebounce;
  String _searchQuery = '';
  final Map<int, ({bool learned, bool bookmarked})> _optimistic = {};
  final Set<int> _inFlight = {};
  String _source = 'All';
  String _category = 'All categories';

  static const _sources = [
    'All',
    'LearnLite vocabulary',
    'Starter list',
    'Still needed',
    LocalVocabularyCatalog.dictionarySource,
  ];

  @override
  void initState() {
    super.initState();
    _catalogFuture = widget.gateway.localVocabulary();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  void _handleSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() => _searchQuery = value.trim());
    });
  }

  LocalVocabularyEntry _shown(LocalVocabularyEntry entry) {
    final pending = _optimistic[entry.id];
    return pending == null
        ? entry
        : entry.withStatus(
            learned: pending.learned,
            bookmarked: pending.bookmarked,
          );
  }

  /// Optimistic update: the new status shows at once, the SQLite write runs
  /// behind it, and the change is rolled back with a message if the write
  /// fails. A second tap on the same word is ignored until the first one
  /// finishes, so the screen and the database cannot disagree.
  Future<void> _setVocabularyStatus(
    LocalVocabularyEntry entry, {
    bool? learned,
    bool? bookmarked,
  }) async {
    final id = entry.id;
    if (id == null || _inFlight.contains(id)) return;
    final target = (
      learned: learned ?? entry.isLearned,
      bookmarked: bookmarked ?? entry.isBookmarked,
    );
    setState(() {
      _inFlight.add(id);
      _optimistic[id] = target;
    });
    String? failure;
    try {
      await widget.gateway.setVocabularyLearningStatus(
        vocabularyId: id,
        learned: target.learned,
        bookmarked: target.bookmarked,
      );
      if (!mounted) return;
      final reload = widget.gateway.localVocabulary();
      // Block body: setState must not receive the Future returned by an
      // assignment expression (asserts in debug builds).
      setState(() {
        _catalogFuture = reload;
      });
      // The optimistic value stays until the reloaded catalog carries it.
      await reload.then<void>((_) {}, onError: (Object _) {});
      if (mounted) setState(() => _optimistic.remove(id));
    } on AuthFailure catch (error) {
      failure = error.message;
    } on DatabaseException {
      failure = 'Could not save vocabulary progress.';
    } on Exception {
      failure = 'Could not save vocabulary progress.';
    } finally {
      _inFlight.remove(id);
    }
    if (failure != null && mounted) {
      setState(() => _optimistic.remove(id));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: TrText(failure)));
    }
  }

  static Widget _constrained(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: child,
    ),
  );

  // The list is built lazily: only the visible vocabulary cards are created,
  // so typing in the search field does not rebuild every workbook entry.
  @override
  Widget build(BuildContext context) => FutureBuilder<LocalVocabularyCatalog>(
    future: _catalogFuture,
    builder: (context, snapshot) {
      // While a reload is in flight, keep showing the previous catalog so the
      // list does not collapse and lose its scroll position.
      final catalog = snapshot.data;
      final entries = catalog == null
          ? const <LocalVocabularyEntry>[]
          : catalog.search(_searchQuery, source: _source, category: _category);
      return ListView.builder(
        key: const ValueKey('vocabulary-list'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 26, 20, 32),
        itemCount: 1 + entries.length,
        itemBuilder: (context, index) {
          if (index == 0) {
            return _constrained(_buildHeader(context, snapshot, entries));
          }
          final entry = _shown(entries[index - 1]);
          return _constrained(
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _VocabularyCard(
                key: ValueKey('vocabulary-entry-${entry.id ?? index}'),
                entry: entry,
                onLearnedChanged: (learned) =>
                    _setVocabularyStatus(entry, learned: learned),
                onBookmarkedChanged: (bookmarked) =>
                    _setVocabularyStatus(entry, bookmarked: bookmarked),
              ),
            ),
          );
        },
      );
    },
  );

  Widget _buildHeader(
    BuildContext context,
    AsyncSnapshot<LocalVocabularyCatalog> snapshot,
    List<LocalVocabularyEntry> entries,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SectionHeader(title: 'Offline Vocabulary Reference'),
      const SizedBox(height: 8),
      TrText(
        'Bundled from the original workbooks. Entries retain their review status and are not presented as verified translations.',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: AppColors.gray),
      ),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.tonalIcon(
          key: const ValueKey('open-vocabulary-practice'),
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => VocabularyPracticeScreen(gateway: widget.gateway),
            ),
          ),
          icon: const Icon(Icons.style_outlined),
          label: const TrText('Practice vocabulary'),
        ),
      ),
      const SizedBox(height: 16),
      LearnLiteSearchField(
        controller: _queryController,
        hint: 'Search words and meanings',
        onChanged: _handleSearchChanged,
        onCleared: () {
          _searchDebounce?.cancel();
          setState(() => _searchQuery = '');
        },
      ),
      const SizedBox(height: 12),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final source in _sources)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: TrText(source),
                  selected: _source == source,
                  onSelected: (_) => setState(() => _source = source),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      Builder(
        builder: (context) {
          final catalog = snapshot.data;
          if (catalog == null) {
            if (snapshot.hasError) {
              return ErrorState(
                title: 'Vocabulary could not be loaded',
                message:
                    'The bundled vocabulary data is unavailable on this '
                    'device. Try again, or reopen the app.',
                onRetry: () => setState(() {
                  _catalogFuture = widget.gateway.localVocabulary();
                }),
              );
            }
            return const SkeletonList(
              key: ValueKey('vocabulary-skeleton'),
              label: 'Loading vocabulary',
            );
          }
          return Column(
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('vocabulary-category-filter'),
                // Long workbook category names otherwise overflow narrow
                // phones (94 px at 390 px wide).
                isExpanded: true,
                initialValue: _category,
                decoration: InputDecoration(
                  labelText: context.tr('Category'),
                  border: const OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: 'All categories',
                    child: TrText('All categories'),
                  ),
                  for (final category in catalog.categories)
                    DropdownMenuItem(value: category, child: Text(category)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _category = value);
                  }
                },
              ),
              const SizedBox(height: 14),
              if (entries.isEmpty)
                const EmptyState(
                  icon: Icons.search_off,
                  title: 'No matching workbook entries',
                  message: 'Try another word or choose a different source or category.',
                )
              else ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    context.tr(
                      entries.length == 1
                          ? '{count} workbook entry'
                          : '{count} workbook entries',
                      {'count': entries.length},
                    ),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    ],
  );
}

class _VocabularyCard extends StatelessWidget {
  const _VocabularyCard({
    super.key,
    required this.entry,
    required this.onLearnedChanged,
    required this.onBookmarkedChanged,
  });

  final LocalVocabularyEntry entry;
  final ValueChanged<bool> onLearnedChanged;
  final ValueChanged<bool> onBookmarkedChanged;

  @override
  Widget build(BuildContext context) => LearnLiteCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 4,
            children: [
              IconButton(
                tooltip: context.tr(
                  entry.isLearned ? 'Mark as not learned' : 'Mark as learned',
                ),
                onPressed: () => onLearnedChanged(!entry.isLearned),
                icon: Icon(
                  entry.isLearned
                      ? Icons.check_circle
                      : Icons.check_circle_outline,
                ),
              ),
              IconButton(
                tooltip: context.tr(
                  entry.isBookmarked ? 'Remove saved word' : 'Save word',
                ),
                onPressed: () => onBookmarkedChanged(!entry.isBookmarked),
                icon: Icon(
                  entry.isBookmarked ? Icons.bookmark : Icons.bookmark_outline,
                ),
              ),
            ],
          ),
        ),
        Text(
          entry.subanen.isEmpty
              ? context.tr('Subanen form not yet entered')
              : entry.subanen,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(color: AppColors.primary, fontWeight: FontWeight.w700),
        ),
        if (entry.english.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(context.tr('English: {word}', {'word': entry.english})),
        ],
        if (entry.bisaya.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(context.tr('Bisaya: {word}', {'word': entry.bisaya})),
        ],
        if (entry.topic.isNotEmpty || entry.module.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            [
              entry.module,
              entry.topic,
            ].where((value) => value.isNotEmpty).join(' · '),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: AppColors.gray),
          ),
        ],
        if (entry.variety.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(context.tr('Variety: {variety}', {'variety': entry.variety})),
        ],
        if (entry.alternateForms.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            context.tr('Other forms: {forms}', {'forms': entry.alternateForms}),
          ),
        ],
        if (entry.notes.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(entry.notes),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            Chip(
              avatar: const Icon(Icons.fact_check_outlined, size: 18),
              label: TrText(entry.reviewStatus),
            ),
            if (entry.source.isNotEmpty)
              Chip(
                avatar: const Icon(Icons.source_outlined, size: 18),
                label: Text(entry.source),
              ),
          ],
        ),
      ],
    ),
  );
}
