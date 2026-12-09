import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_button.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/learnlite_search_field.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/section_header.dart';
import '../auth/auth_gateway.dart';
import 'content_gateway.dart';
import 'local_vocabulary_screen.dart';
import '../../core/localization/app_language.dart';

class DictionaryScreen extends StatefulWidget {
  const DictionaryScreen({required this.gateway, super.key});

  final DictionaryGateway gateway;

  @override
  State<DictionaryScreen> createState() => _DictionaryScreenState();
}

class _DictionaryScreenState extends State<DictionaryScreen> {
  final _queryController = TextEditingController();
  final _audioPlayer = AudioPlayer();
  List<DictionaryTranslation> _results = const [];
  List<String> _recentSearches = const [];
  String _sourceLanguage = 'Subanen';
  String _targetLanguage = 'English';
  bool _isSearching = false;
  bool _hasSearched = false;
  String? _errorMessage;
  String? _playingError;

  @override
  void initState() {
    super.initState();
    _loadRecentSearches();
  }

  @override
  void dispose() {
    _queryController.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _loadRecentSearches() async {
    try {
      final searches = await widget.gateway.recentDictionarySearches();
      if (mounted) setState(() => _recentSearches = searches);
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on FormatException catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    }
  }

  Future<void> _search([String? query]) async {
    final value = (query ?? _queryController.text).trim();
    if (value.isEmpty) return;
    _queryController.text = value;
    FocusScope.of(context).unfocus();
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _errorMessage = null;
      _results = const [];
    });
    try {
      final results = await widget.gateway.searchDictionary(
        value,
        sourceLanguage: _sourceLanguage,
        targetLanguage: _targetLanguage,
      );
      await widget.gateway.recordDictionarySearch(value);
      final recent = await widget.gateway.recentDictionarySearches();
      if (mounted) {
        setState(() {
          _results = results;
          _recentSearches = recent;
        });
      }
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on FormatException catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _playAudio(DictionaryEntry entry) async {
    final path = entry.audioUrl;
    if (path == null) return;
    setState(() => _playingError = null);
    try {
      final cached = await widget.gateway.cachedResource(path);
      if (cached != null) {
        await _audioPlayer.play(BytesSource(cached));
      } else if (path.startsWith('/resources/')) {
        await _audioPlayer.play(
          BytesSource(await widget.gateway.fetchResourceBytes(path)),
        );
      } else {
        await _audioPlayer.play(UrlSource(path));
      }
    } on Exception {
      if (mounted) {
        setState(() => _playingError = 'Audio is not available right now.');
      }
    }
  }

  List<String> get _targetLanguages => _sourceLanguage == 'Subanen'
      ? const ['English', 'Cebuano']
      : const ['Subanen'];

  @override
  Widget build(BuildContext context) {
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionHeader(
                  title: 'Search the dictionary',
                  trailing: const StatusPill(
                    key: ValueKey('dictionary-offline'),
                    icon: Icons.offline_pin_rounded,
                    label: 'Works offline',
                    tone: IconBadgeTone.cream,
                  ),
                ),
                const SizedBox(height: 16),
                LearnLiteCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _sourceLanguage,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: context.tr('From'),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Subanen',
                                  child: TrText('Subanen'),
                                ),
                                DropdownMenuItem(
                                  value: 'English',
                                  child: TrText('English'),
                                ),
                                DropdownMenuItem(
                                  value: 'Cebuano',
                                  child: TrText('Cebuano'),
                                ),
                              ],
                              onChanged: (value) {
                                if (value == null) return;
                                setState(() {
                                  _sourceLanguage = value;
                                  if (!_targetLanguages.contains(
                                    _targetLanguage,
                                  )) {
                                    _targetLanguage = _targetLanguages.first;
                                  }
                                  _hasSearched = false;
                                  _results = const [];
                                });
                              },
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(
                              Icons.arrow_forward_rounded,
                              color: AppColors.gray,
                            ),
                          ),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _targetLanguage,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: context.tr('To'),
                              ),
                              items: [
                                for (final language in _targetLanguages)
                                  DropdownMenuItem(
                                    value: language,
                                    child: TrText(language),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setState(() => _targetLanguage = value);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      LearnLiteSearchField(
                        controller: _queryController,
                        hint: 'Enter a word or phrase',
                        onSubmitted: (_) => _search(),
                        // Clearing ends the search: back to the start view.
                        onCleared: () => setState(() {
                          _hasSearched = false;
                          _results = const [];
                          _errorMessage = null;
                        }),
                      ),
                      const SizedBox(height: 14),
                      LearnLiteButton(
                        onPressed: _isSearching ? null : _search,
                        isLoading: _isSearching,
                        icon: Icons.translate_rounded,
                        label: 'Search dictionary',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _DictionaryLink(
                  icon: Icons.menu_book_rounded,
                  label: 'Browse vocabulary',
                  subtitle: 'See every word by topic',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(
                          title: const TrText('Offline Vocabulary Reference'),
                          bottom: weaveAppBarBottom,
                        ),
                        body: SafeArea(
                          child: LocalVocabularyScreen(gateway: widget.gateway),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_recentSearches.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  const SectionHeader(title: 'Recent searches'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final search in _recentSearches)
                        ActionChip(
                          avatar: const Icon(
                            Icons.history_rounded,
                            size: 16,
                            color: AppColors.gray,
                          ),
                          label: Text(search),
                          onPressed: () => _search(search),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 22),
                if (_isSearching)
                  Semantics(
                    label: context.tr('Searching the dictionary'),
                    child: const LoadingCard(height: 140),
                  )
                else if (_errorMessage != null)
                  EmptyState(
                    key: const ValueKey('dictionary-error'),
                    icon: Icons.error_outline_rounded,
                    title: 'Search did not finish',
                    message: _errorMessage!,
                    action: _queryController.text.trim().isEmpty
                        ? null
                        : TextButton.icon(
                            onPressed: () => _search(),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const TrText('Try again'),
                          ),
                  )
                else if (_results.isNotEmpty) ...[
                  Text(
                    _results.length == 1
                        ? context.tr('1 result')
                        : context.tr('{count} results', {
                            'count': _results.length,
                          }),
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: AppColors.inkSoft),
                  ),
                  if (_results.any((result) => !result.entry.isVerified)) ...[
                    const SizedBox(height: 4),
                    TrText(
                      key: const ValueKey('dictionary-pending-note'),
                      '"Pending review" entries have not been verified yet.',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: AppColors.gray),
                    ),
                  ],
                  const SizedBox(height: 10),
                  for (final result in _results) ...[
                    _DictionaryResultCard(
                      result: result,
                      onPlayAudio: () => _playAudio(result.entry),
                    ),
                    const SizedBox(height: 12),
                  ],
                ] else if (_hasSearched)
                  const EmptyState(
                    key: ValueKey('dictionary-no-results'),
                    icon: Icons.search_off,
                    title: 'No matching word found',
                    message:
                        'Check the spelling, switch the languages, or browse '
                        'the vocabulary list.',
                  )
                else
                  const EmptyState(
                    key: ValueKey('dictionary-initial'),
                    icon: Icons.translate_rounded,
                    title: 'Look up a word',
                    message:
                        'Type a Subanen, English or Cebuano word above, or '
                        'browse the full vocabulary.',
                  ),
                if (_playingError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TrText(
                      _playingError!,
                      style: const TextStyle(color: AppColors.primary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DictionaryResultCard extends StatelessWidget {
  const _DictionaryResultCard({
    required this.result,
    required this.onPlayAudio,
  });

  final DictionaryTranslation result;
  final VoidCallback onPlayAudio;

  @override
  Widget build(BuildContext context) {
    final entry = result.entry;
    return LearnLiteCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  entry.subanenWord,
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(color: AppColors.primary),
                ),
              ),
              const SizedBox(width: 8),
              StatusPill(
                key: ValueKey(
                  entry.isVerified
                      ? 'dictionary-verified-${entry.id}'
                      : 'dictionary-pending-${entry.id}',
                ),
                icon: entry.isVerified
                    ? Icons.verified_rounded
                    : Icons.pending_outlined,
                label: entry.isVerified ? 'Verified' : 'Pending review',
                tone: entry.isVerified
                    ? IconBadgeTone.dark
                    : IconBadgeTone.gold,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(
                Icons.subdirectory_arrow_right_rounded,
                size: 18,
                color: AppColors.gray,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  result.translation,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ],
          ),
          if (entry.pronunciation != null) ...[
            const SizedBox(height: 10),
            Text(
              context.tr('Pronunciation: {text}', {
                'text': entry.pronunciation,
              }),
            ),
          ],
          if (entry.definition != null) ...[
            const SizedBox(height: 10),
            Text(entry.definition!),
          ],
          if (entry.exampleSentence != null) ...[
            const SizedBox(height: 10),
            Text(
              context.tr('Example: {text}', {'text': entry.exampleSentence}),
            ),
          ],
          if (entry.topic != null || entry.module != null) ...[
            const SizedBox(height: 10),
            Text(
              [entry.module, entry.topic]
                  .whereType<String>()
                  .where((value) => value.isNotEmpty)
                  .join(' · '),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: AppColors.gray),
            ),
          ],
          if (entry.audioUrl != null)
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: context.tr('Play recorded pronunciation'),
                onPressed: onPlayAudio,
                icon: const Icon(Icons.volume_up_outlined),
              ),
            ),
        ],
      ),
    );
  }
}

class _DictionaryLink extends StatelessWidget {
  const _DictionaryLink({
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => LearnLiteCard(
    onTap: onTap,
    padding: const EdgeInsets.all(14),
    child: Row(
      children: [
        IconBadge(icon: icon, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TrText(label, style: Theme.of(context).textTheme.titleSmall),
              if (subtitle != null)
                Text(
                  context.tr(subtitle!),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: AppColors.gray),
                ),
            ],
          ),
        ),
        const Icon(Icons.chevron_right_rounded, color: AppColors.gray),
      ],
    ),
  );
}
