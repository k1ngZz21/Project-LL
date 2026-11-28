import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../glassy/glassy.dart';

/// One action in the command palette.
class PaletteCommand {
  const PaletteCommand({required this.label, required this.icon, required this.run, this.hint = ''});

  final String label;
  final String hint;
  final IconData icon;
  final void Function() run;
}

/// Ctrl+K palette: type to filter pages and actions, arrows to move, Enter
/// to run. With [searchDictionary], any text can also search the dictionary.
Future<void> showCommandPalette(
  BuildContext context, {
  required List<PaletteCommand> commands,
  void Function(String query)? searchDictionary,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Command palette',
    barrierColor: Colors.black.withValues(alpha: 0.55),
    transitionDuration: GlassMotion.of(context, 160),
    pageBuilder: (ctx, _, _) => Align(
      alignment: const Alignment(0, -0.55),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            type: MaterialType.transparency,
            child: _Palette(commands: commands, searchDictionary: searchDictionary),
          ),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, _, child) => FadeTransition(opacity: anim, child: child),
  );
}

class _Palette extends StatefulWidget {
  const _Palette({required this.commands, required this.searchDictionary});

  final List<PaletteCommand> commands;
  final void Function(String query)? searchDictionary;

  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  final _query = TextEditingController();
  var _index = 0;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<PaletteCommand> get _results {
    final q = _query.text.trim().toLowerCase();
    final matches = [
      for (final c in widget.commands)
        if (q.isEmpty || c.label.toLowerCase().contains(q) || c.hint.toLowerCase().contains(q)) c,
    ];
    final search = widget.searchDictionary;
    if (search != null && q.isNotEmpty) {
      final text = _query.text.trim();
      matches.add(PaletteCommand(
        label: 'Search the dictionary for "$text"',
        hint: 'Subanen or English',
        icon: Icons.translate_rounded,
        run: () => search(text),
      ));
    }
    return matches;
  }

  void _run(PaletteCommand command) {
    Navigator.of(context).pop();
    command.run();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final results = _results;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _index = results.isEmpty ? 0 : (_index + 1) % results.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _index = results.isEmpty ? 0 : (_index - 1 + results.length) % results.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    final selected = results.isEmpty ? -1 : _index.clamp(0, results.length - 1);
    return GlassPanel(
      opacity: 0.14,
      padding: EdgeInsets.zero,
      child: Focus(
        onKeyEvent: _onKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              child: Row(
                children: [
                  const Icon(Icons.search_rounded, color: GlassTokens.accent, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _query,
                      autofocus: true,
                      style: const TextStyle(fontSize: 16),
                      cursorColor: GlassTokens.accent,
                      decoration: const InputDecoration(
                        hintText: 'Search pages and actions…',
                        hintStyle: TextStyle(color: GlassTokens.textMuted),
                        border: InputBorder.none,
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() => _index = 0),
                      onSubmitted: (_) {
                        if (selected >= 0) _run(results[selected]);
                      },
                    ),
                  ),
                  const Text('Esc', style: TextStyle(fontSize: 11, color: GlassTokens.textMuted)),
                ],
              ),
            ),
            const Divider(height: 1, color: GlassTokens.hairline),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: results.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Nothing matches.', textAlign: TextAlign.center,
                          style: TextStyle(color: GlassTokens.textMuted)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(8),
                      itemCount: results.length,
                      itemBuilder: (_, i) {
                        final c = results[i];
                        final active = i == selected;
                        return Material(
                          color: active ? GlassTokens.accent.withValues(alpha: 0.10) : Colors.transparent,
                          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
                            onTap: () => _run(c),
                            onHover: (h) {
                              if (h) setState(() => _index = i);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              child: Row(
                                children: [
                                  Icon(c.icon, size: 18, color: active ? GlassTokens.accent : GlassTokens.textMuted),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(c.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                                        if (c.hint.isNotEmpty)
                                          Text(c.hint,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontSize: 12, color: GlassTokens.textMuted)),
                                      ],
                                    ),
                                  ),
                                  if (active)
                                    const Icon(Icons.keyboard_return_rounded, size: 16, color: GlassTokens.textMuted),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
