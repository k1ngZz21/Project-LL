import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../learnlite/learnlite_api.dart' show plainErrorText;
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import '../platform/file_chooser.dart';

/// Attach, replace or remove one audio recording or picture on a lesson or
/// dictionary entry. The file is uploaded at once; [onChanged] receives the
/// server URL (or null when removed), which the editor saves with the rest
/// of the lesson or entry. Phones download it with the next content sync.
class MediaField extends StatefulWidget {
  const MediaField({
    super.key,
    required this.store,
    required this.kind,
    required this.url,
    required this.onChanged,
    this.moduleId,
    this.lessonIndex,
    this.vocabularyId,
  });

  final AdminStore store;
  final MediaKind kind;
  final String? url;
  final ValueChanged<String?> onChanged;
  final int? moduleId;
  final int? lessonIndex;
  final int? vocabularyId;

  @override
  State<MediaField> createState() => _MediaFieldState();
}

class _MediaFieldState extends State<MediaField> {
  bool _uploading = false;
  String? _error;

  /// Name of the file uploaded in this editor, shown instead of the URL.
  String? _name;

  bool get _canUpload => widget.store.can('resources.upload');

  Future<void> _upload() async {
    setState(() => _error = null);
    final ChosenFile? file;
    try {
      file = await chooseFile(widget.kind.extensions);
    } catch (_) {
      setState(() => _error = 'Could not open the file dialog.');
      return;
    }
    if (file == null || !mounted) return;
    final ext = file.name.split('.').last.toLowerCase();
    if (!widget.kind.extensions.contains(ext)) {
      setState(() => _error = 'Choose a ${widget.kind.extensions.join(', ')} file.');
      return;
    }
    setState(() => _uploading = true);
    try {
      final resource = await widget.store.uploadResource(
        file,
        moduleId: widget.moduleId,
        lessonIndex: widget.lessonIndex,
        vocabularyId: widget.vocabularyId,
      );
      if (!mounted) return;
      setState(() => _name = resource.name);
      widget.onChanged(resource.url);
    } catch (e) {
      if (mounted) setState(() => _error = plainErrorText(e));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    final icon = widget.kind == MediaKind.audio ? Icons.graphic_eq_rounded : Icons.image_outlined;
    final attached = url != null && url.isNotEmpty;
    final status = _uploading
        ? 'Uploading…'
        : attached
            ? (_name ?? 'Attached file')
            : 'No ${widget.kind.label.toLowerCase()}';

    return Semantics(
      label: '${widget.kind.label}: $status',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: GlassTokens.overlay.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          border: Border.all(color: GlassTokens.overlay.withValues(alpha: 0.08)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (attached && widget.kind == MediaKind.image)
                  _Thumbnail(store: widget.store, url: url)
                else
                  Icon(icon, size: 22, color: attached ? GlassTokens.accent : GlassTokens.textMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.kind.label,
                          style: const TextStyle(fontSize: 12, color: GlassTokens.textMuted)),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: attached ? FontWeight.w600 : FontWeight.w400,
                          color: attached ? GlassTokens.text : GlassTokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_uploading)
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                else if (_canUpload) ...[
                  GlassIconButton(
                    icon: attached ? Icons.swap_horiz_rounded : Icons.upload_rounded,
                    tooltip: attached
                        ? 'Replace ${widget.kind.label.toLowerCase()}'
                        : 'Upload ${widget.kind.label.toLowerCase()}',
                    onPressed: _upload,
                  ),
                  if (attached)
                    GlassIconButton(
                      icon: Icons.delete_outline_rounded,
                      tooltip: 'Remove ${widget.kind.label.toLowerCase()}',
                      color: GlassTokens.danger,
                      onPressed: () {
                        setState(() => _name = null);
                        widget.onChanged(null);
                      },
                    ),
                ],
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_error!, style: const TextStyle(color: GlassTokens.danger, fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }
}

/// A small preview of an uploaded picture, loaded with the admin's sign-in.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.store, required this.url});

  final AdminStore store;
  final String url;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 40,
        height: 40,
        child: FutureBuilder<List<int>>(
          future: store.resourceBytes(url),
          builder: (context, snap) {
            final bytes = snap.data;
            if (bytes == null) {
              return const ColoredBox(
                color: Color(0x141C1815),
                child: Icon(Icons.image_outlined, size: 20, color: GlassTokens.textMuted),
              );
            }
            return Image.memory(
              Uint8List.fromList(bytes),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined, size: 20, color: GlassTokens.textMuted),
            );
          },
        ),
      ),
    );
  }
}
