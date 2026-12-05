import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';

/// Shows a module's lessons the way learners get them: text, picture,
/// recording and quiz, with the correct answers marked for the admin.
/// Read-only; works for every role that can see modules.
class LessonPreview extends StatefulWidget {
  const LessonPreview({super.key, required this.store, required this.module});

  final AdminStore store;
  final LearnModule module;

  @override
  State<LessonPreview> createState() => _LessonPreviewState();
}

class _LessonPreviewState extends State<LessonPreview> {
  var _index = 0;

  @override
  Widget build(BuildContext context) {
    final lessons = widget.module.lessons;
    if (lessons.isEmpty) {
      return const GlassMessage(icon: Icons.menu_book_outlined, title: 'This module has no lessons yet');
    }
    final lesson = lessons[_index];
    final quiz = [
      for (final q in (lesson.extra['quiz'] as List? ?? const []))
        if (q is Map) q,
    ];
    final image = lesson.extra['image_url'] as String?;
    final audio = lesson.extra['audio_url'] as String?;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            GlassBadge(
              label: widget.module.isPublished ? 'Published' : 'Draft — learners do not see it yet',
              color: widget.module.isPublished ? GlassTokens.success : GlassTokens.warning,
            ),
            const Spacer(),
            Text('Lesson ${_index + 1} of ${lessons.length}',
                style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 14),
        Flexible(
          child: SingleChildScrollView(
            child: AnimatedSwitcher(
              duration: GlassMotion.of(context, 200),
              child: Column(
                key: ValueKey(_index),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(lesson.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  if (image != null) ...[
                    _Picture(store: widget.store, url: image),
                    const SizedBox(height: 12),
                  ],
                  if (audio != null) ...[
                    const Row(children: [
                      Icon(Icons.graphic_eq_rounded, size: 18, color: GlassTokens.accent),
                      SizedBox(width: 6),
                      Text('Recording attached — learners can play it offline'),
                    ]),
                    const SizedBox(height: 12),
                  ],
                  Text(lesson.content, style: const TextStyle(height: 1.5)),
                  const SizedBox(height: 18),
                  GlassSectionTitle(
                    quiz.isEmpty ? 'No quiz on this lesson' : 'Quiz · ${quiz.length} question${quiz.length == 1 ? '' : 's'}',
                  ),
                  for (var q = 0; q < quiz.length; q++) _Question(number: q + 1, data: quiz[q]),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 10,
          children: [
            GlassButton(
              label: 'Previous',
              icon: Icons.chevron_left_rounded,
              variant: GlassButtonVariant.ghost,
              onPressed: _index == 0 ? null : () => setState(() => _index--),
            ),
            GlassButton(
              label: 'Next',
              icon: Icons.chevron_right_rounded,
              variant: GlassButtonVariant.ghost,
              onPressed: _index >= lessons.length - 1 ? null : () => setState(() => _index++),
            ),
            GlassButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
          ],
        ),
      ],
    );
  }
}

class _Question extends StatelessWidget {
  const _Question({required this.number, required this.data});

  final int number;
  final Map data;

  @override
  Widget build(BuildContext context) {
    final choices = [for (final c in (data['choices'] as List? ?? const [])) '$c'];
    final correct = data['correct_answer_index'];
    final explanation = data['explanation'];
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: GlassTokens.overlay.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('$number. ${data['question'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            for (var c = 0; c < choices.length; c++)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Semantics(
                  label: c == correct ? 'Correct answer: ${choices[c]}' : null,
                  child: Row(
                    children: [
                      Icon(
                        c == correct ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        size: 18,
                        color: c == correct ? GlassTokens.success : GlassTokens.textMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          choices[c],
                          style: TextStyle(color: c == correct ? GlassTokens.success : GlassTokens.text),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (explanation is String && explanation.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(explanation, style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.store, required this.url});

  final AdminStore store;
  final String url;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: FutureBuilder<List<int>>(
          future: store.resourceBytes(url),
          builder: (context, snap) {
            if (snap.hasError) {
              return const SizedBox(
                height: 80,
                child: Center(child: Text('Picture could not be loaded', style: TextStyle(color: GlassTokens.textMuted))),
              );
            }
            final bytes = snap.data;
            if (bytes == null) {
              return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
            }
            return Image.memory(Uint8List.fromList(bytes), fit: BoxFit.contain);
          },
        ),
      ),
    );
  }
}
