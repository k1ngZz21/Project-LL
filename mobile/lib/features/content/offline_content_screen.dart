import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../core/offline_content_store.dart';
import '../../core/server_content_sync.dart';
import '../../core/vocabulary_pdf.dart';
import '../../core/user_message.dart';
import '../../widgets/async_states.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/icon_badge.dart';
import '../../widgets/learnlite_card.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/section_header.dart';
import '../auth/auth_gateway.dart';
import 'content_gateway.dart';
import '../../core/localization/app_language.dart';

class OfflineContentScreen extends StatefulWidget {
  const OfflineContentScreen({required this.gateway, super.key});

  final DictionaryGateway gateway;

  @override
  State<OfflineContentScreen> createState() => _OfflineContentScreenState();
}

class _OfflineContentScreenState extends State<OfflineContentScreen> {
  late Future<List<ContentPackDescriptor>> _packsFuture;
  late Future<int> _storageFuture;
  String? _busyPackId;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _packsFuture = widget.gateway.availableContentPacks();
    _storageFuture = widget.gateway.offlineStorageBytes();
  }

  void _refresh() {
    setState(() {
      _errorMessage = null;
      _packsFuture = widget.gateway.availableContentPacks();
      _storageFuture = widget.gateway.offlineStorageBytes();
    });
  }

  Future<void> _download(ContentPackDescriptor pack) async {
    setState(() {
      _busyPackId = pack.id;
      _errorMessage = null;
    });
    try {
      await widget.gateway.downloadContentPack(pack.id);
      if (mounted) _refresh();
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on FormatException catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on OfflineStorageFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _busyPackId = null);
    }
  }

  /// Asks before removing: the pack's content stops working offline, and
  /// getting it back needs an internet connection.
  Future<bool> _confirmRemove(ContentPackDescriptor pack) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const TrText('Remove this download?'),
        content: Text(
          context.tr(
            '"{title}" will be removed from this phone, so its content '
            'will no longer be available offline. Downloading it again needs '
            'an internet connection.',
            {'title': pack.title},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const TrText('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.redDark),
            child: const TrText('Remove'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _remove(ContentPackDescriptor pack) async {
    if (!await _confirmRemove(pack) || !mounted) return;
    setState(() {
      _busyPackId = pack.id;
      _errorMessage = null;
    });
    try {
      await widget.gateway.removeContentPack(pack.id);
      if (mounted) _refresh();
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on FormatException catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on OfflineStorageFailure catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } finally {
      if (mounted) setState(() => _busyPackId = null);
    }
  }

  /// Opens (print/preview, which includes "Save as PDF") or shares a saved
  /// PDF pack. Both work offline because the bytes are on the device.
  Future<void> _openPdf(
    ContentPackDescriptor pack, {
    bool share = false,
  }) async {
    setState(() => _errorMessage = null);
    try {
      final bytes = await widget.gateway.fetchResourceBytes(
        vocabularyPdfResourceKey,
      );
      if (share || kIsWeb) {
        // On the web this is a download: the print route injects an inline
        // script, which the site's Content-Security-Policy blocks
        // (PdfExporter.webDownload).
        await Printing.sharePdf(
          bytes: bytes,
          filename: vocabularyPdfResourceKey,
        );
      } else {
        await Printing.layoutPdf(
          name: vocabularyPdfResourceKey,
          onLayout: (_) async => bytes,
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _errorMessage = userMessage(
            error,
            fallback:
                'The word list could not be opened. Remove it and '
                'download it again.',
          ),
        );
      }
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async => _refresh(),
    child: ListView(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 32),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionHeader(
                  title: 'Offline Content Packs',
                  subtitle:
                      'Save lessons and the word list on this device '
                      'so they open without internet.',
                ),
                const SizedBox(height: 16),
                FutureBuilder<int>(
                  future: _storageFuture,
                  builder: (context, snapshot) => LearnLiteCard(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.lg,
                      AppSpace.md,
                      AppSpace.xs,
                      AppSpace.md,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TrText(
                                'Downloaded content',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                snapshot.hasError
                                    ? context.tr(
                                        userMessage(
                                          snapshot.error,
                                          fallback: 'Storage usage is unavailable right now.',
                                        ),
                                      )
                                    : context.tr(
                                        '{size} stored on this device',
                                        {
                                          'size': _formatSize(
                                            snapshot.data ?? 0,
                                          ),
                                        },
                                      ),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: AppColors.inkSoft),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: context.tr('Refresh content packs'),
                          onPressed: _refresh,
                          color: AppColors.primary,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
                if (widget.gateway case final ContentSyncProvider provider) ...[
                  const SizedBox(height: 12),
                  ServerSyncCard(
                    sync: provider.contentSync,
                    onSynced: _refresh,
                  ),
                ],
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  TrText(
                    _errorMessage!,
                    style: const TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                const SectionHeader(title: 'Available packs'),
                const SizedBox(height: 12),
                FutureBuilder<List<ContentPackDescriptor>>(
                  future: _packsFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const LoadingCard(height: 120);
                    }
                    if (snapshot.hasError) {
                      return LearnLiteCard(
                        child: EmptyState(
                          icon: Icons.cloud_off_outlined,
                          title: 'Content packs unavailable',
                          message: 'Connect to LearnLite to check for published resources, or retry if content was downloaded before.',
                          action: TextButton(
                            onPressed: _refresh,
                            child: const TrText('Try again'),
                          ),
                        ),
                      );
                    }
                    final packs = snapshot.data ?? const [];
                    if (packs.isEmpty) {
                      return const LearnLiteCard(
                        child: EmptyState(
                          icon: Icons.download_for_offline_outlined,
                          title: 'No content packs available',
                          message: 'Published lessons and verified dictionary entries will appear here when they are available.',
                        ),
                      );
                    }
                    return Column(
                      children: [
                        for (final pack in packs) ...[
                          _PackCard(
                            pack: pack,
                            isBusy: _busyPackId == pack.id,
                            onDownload: () => _download(pack),
                            onRemove: () => _remove(pack),
                            onOpen: pack.type == 'pdf'
                                ? () => _openPdf(pack)
                                : null,
                            onShare: pack.type == 'pdf'
                                ? () => _openPdf(pack, share: true)
                                : null,
                            formatSize: _formatSize,
                          ),
                          const SizedBox(height: 12),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _PackCard extends StatelessWidget {
  const _PackCard({
    required this.pack,
    required this.isBusy,
    required this.onDownload,
    required this.onRemove,
    required this.formatSize,
    this.onOpen,
    this.onShare,
  });

  final ContentPackDescriptor pack;
  final bool isBusy;
  final VoidCallback onDownload;
  final VoidCallback onRemove;
  final VoidCallback? onOpen;
  final VoidCallback? onShare;
  final String Function(int bytes) formatSize;

  String get _kind => switch (pack.type) {
    'dictionary' => 'Dictionary',
    'pdf' => 'Word list PDF, made from the workbooks',
    _ => 'Learning module',
  };

  @override
  Widget build(BuildContext context) => LearnLiteCard(
    padding: const EdgeInsets.all(16),
    child: Row(
      children: [
        IconBadge(
          icon: switch (pack.type) {
            'dictionary' => Icons.menu_book_rounded,
            'pdf' => Icons.picture_as_pdf_rounded,
            _ => Icons.auto_stories_rounded,
          },
          tone: pack.type == 'module' ? IconBadgeTone.red : IconBadgeTone.gold,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(pack.title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(
                pack.downloaded || pack.sizeBytes > 0
                    ? '${context.tr(_kind)} · ${formatSize(pack.sizeBytes)}'
                    : context.tr(_kind),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: AppColors.gray),
              ),
            ],
          ),
        ),
        if (isBusy)
          const SizedBox(
            width: 36,
            height: 36,
            child: Padding(
              padding: EdgeInsets.all(8),
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.primary,
              ),
            ),
          )
        else if (pack.downloaded)
          PopupMenuButton<String>(
            tooltip: context.tr('Downloaded pack options'),
            onSelected: (value) {
              switch (value) {
                case 'open':
                  onOpen?.call();
                case 'share':
                  onShare?.call();
                case 'remove':
                  onRemove();
              }
            },
            itemBuilder: (context) => [
              if (onOpen != null)
                const PopupMenuItem(value: 'open', child: TrText('Open')),
              if (onShare != null)
                const PopupMenuItem(
                  value: 'share',
                  child: TrText('Share or save'),
                ),
              const PopupMenuItem(
                value: 'remove',
                child: TrText('Remove download'),
              ),
            ],
            child: const StatusPill(
              icon: Icons.check_circle_rounded,
              label: 'Downloaded',
              tone: IconBadgeTone.dark,
            ),
          )
        else
          IconButton.filled(
            tooltip: context.tr('Download content pack'),
            onPressed: onDownload,
            icon: const Icon(Icons.download_rounded),
          ),
      ],
    ),
  );
}

/// Shows when lessons were last downloaded from the classroom server and
/// lets the learner download the latest ones.
class ServerSyncCard extends StatefulWidget {
  const ServerSyncCard({required this.sync, this.onSynced, super.key});

  final ServerContentSync sync;
  final VoidCallback? onSynced;

  @override
  State<ServerSyncCard> createState() => _ServerSyncCardState();
}

class _ServerSyncCardState extends State<ServerSyncCard> {
  late Future<DateTime?> _lastSync = widget.sync.lastSync();
  bool _syncing = false;
  ContentSyncProgress? _progress;
  String? _message;
  ContentSyncResult? _result;
  bool _failed = false;

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _progress = null;
      _message = null;
      _result = null;
      _failed = false;
    });
    try {
      final result = await widget.sync.sync(
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      if (!mounted) return;
      setState(() {
        _message = result.summary;
        _result = result;
        _lastSync = widget.sync.lastSync();
      });
      widget.onSynced?.call();
    } on ContentSyncFailure catch (error) {
      if (mounted) {
        setState(() {
          _message = error.message;
          _failed = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _syncing = false;
          _progress = null;
        });
      }
    }
  }

  String _describe(DateTime? time) {
    if (time == null) return context.tr('Not synced on this device yet.');
    final ago = DateTime.now().difference(time);
    final when = ago.inMinutes < 1
        ? context.tr('just now')
        : ago.inMinutes < 60
        ? context.tr('{count} min ago', {'count': ago.inMinutes})
        : ago.inHours < 24
        ? context.tr('{count} h ago', {'count': ago.inHours})
        : context.tr(ago.inDays == 1 ? '{count} day ago' : '{count} days ago', {
            'count': ago.inDays,
          });
    return context.tr('Last synced {when}.', {'when': when});
  }

  @override
  Widget build(BuildContext context) {
    final configProblem = widget.sync.configurationMessage;
    final theme = Theme.of(context);
    return LearnLiteCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconBadge(
                icon: Icons.cloud_sync_rounded,
                tone: IconBadgeTone.red,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TrText(
                      'Classroom server',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 3),
                    FutureBuilder<DateTime?>(
                      future: _lastSync,
                      builder: (context, snapshot) => Text(
                        configProblem == null
                            ? _describe(snapshot.data)
                            : context.tr(configProblem),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.gray,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const ValueKey('sync-now'),
                onPressed: configProblem == null && !_syncing ? _syncNow : null,
                icon: _syncing
                    ? const InlineSpinner(
                        size: 16,
                        color: AppColors.gray,
                        label: 'Syncing',
                      )
                    : const Icon(Icons.sync_rounded, size: 18),
                label: TrText(_syncing ? 'Syncing' : 'Sync now'),
              ),
            ],
          ),
          if (configProblem == null) ...[
            const SizedBox(height: 10),
            Text(
              context.tr(
                ServerContentSync.progressReportsEnabled
                    ? 'Syncing also shares a progress summary with your teacher: '
                          'lessons finished, quiz scores and words you often miss. '
                          'Your individual quiz answers and dictionary searches are not shared.'
                    // Syncing sends no progress to the classroom server, but a
                    // verified account's progress is backed up to its own
                    // online backup (Firestore, D2 revised), so this note must
                    // not say progress never leaves the phone.
                    : 'Syncing only downloads lessons and dictionary entries; '
                          'it sends nothing to your teacher. Your progress is '
                          'backed up to your own LearnLite account so it comes '
                          'back if you reinstall the app.',
              ),
              key: const ValueKey('progress-sharing-note'),
              style: theme.textTheme.bodySmall?.copyWith(color: AppColors.gray),
            ),
          ],
          if (_syncing) ...[
            const SizedBox(height: 12),
            TaskProgress(
              key: const ValueKey('sync-progress'),
              label: _progress?.label ?? 'Checking the classroom server',
              value: _progress?.fraction,
              detail: switch (_progress) {
                final progress? when progress.detail != null => context.tr(
                  progress.total == 1
                      ? '{done} of {total} file'
                      : '{done} of {total} files',
                  {'done': progress.done, 'total': progress.total},
                ),
                _ => null,
              },
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: 10),
            Text(
              _result?.localizedSummary(context.tr) ?? context.tr(_message!),
              style: theme.textTheme.bodySmall?.copyWith(
                color: _failed ? AppColors.primary : AppColors.success,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
