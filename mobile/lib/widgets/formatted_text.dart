import 'package:flutter/material.dart';

/// Turns light Markdown (from the Tutor's model or a lesson author) into
/// styled text, so learners never see raw symbols: "### Greetings" becomes a bold line, "**word**"
/// bold, "- item" a bullet, and "#hashtags" plain words. Anything else is
/// left exactly as written; Subanen words are never changed.
List<InlineSpan> formattedSpans(String text, TextStyle? base) {
  final bold = (base ?? const TextStyle()).copyWith(
    fontWeight: FontWeight.w700,
  );
  final spans = <InlineSpan>[];
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];
    final trimmed = line.trim();
    // Horizontal rules ("---", "***") carry no words.
    if (_rule.hasMatch(trimmed)) continue;
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      line = heading.group(1)!;
      _inline(line, bold, bold, spans);
    } else {
      final bullet = _bullet.firstMatch(line);
      if (bullet != null) {
        spans.add(TextSpan(text: '${bullet.group(1)}•  '));
        line = bullet.group(2)!;
      }
      _inline(line, base, bold, spans);
    }
    if (i < lines.length - 1) spans.add(const TextSpan(text: '\n'));
  }
  return spans;
}

/// [text] with its Markdown marks shown as styling. Selectable by default,
/// so learners can copy a word or a sentence.
class FormattedText extends StatelessWidget {
  const FormattedText(
    this.text, {
    this.style,
    this.selectable = true,
    super.key,
  });

  final String text;
  final TextStyle? style;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final effective = DefaultTextStyle.of(context).style.merge(style);
    final span = TextSpan(children: formattedSpans(text, effective));
    return selectable
        ? SelectableText.rich(span, style: effective)
        : Text.rich(span, style: effective);
  }
}

final _rule = RegExp(r'^([-*_]\s*){3,}$');
final _heading = RegExp(r'^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$');
final _bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$');
// **bold**, __bold__, `code`, *italic*, and #hashtag (a # glued to a word,
// at the start or after a space, so "C#" or "#1" in a sentence stay put).
final _inlineMarks = RegExp(
  r'\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`|(?<![\w*])\*(?!\s)([^*\n]+?)\*(?!\w)|(?<=^|\s)#([A-Za-z][\w-]*)',
);

void _inline(
  String text,
  TextStyle? style,
  TextStyle bold,
  List<InlineSpan> out,
) {
  var start = 0;
  for (final match in _inlineMarks.allMatches(text)) {
    if (match.start > start) {
      out.add(TextSpan(text: text.substring(start, match.start), style: style));
    }
    if (match.group(1) ?? match.group(2) case final strong?) {
      out.add(TextSpan(text: strong, style: bold));
    } else if (match.group(4) case final emphasis?) {
      out.add(
        TextSpan(
          text: emphasis,
          style: (style ?? const TextStyle()).copyWith(
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    } else {
      // Code and hashtags: the words, without the marks.
      out.add(TextSpan(text: match.group(3) ?? match.group(5), style: style));
    }
    start = match.end;
  }
  if (start < text.length) {
    out.add(TextSpan(text: text.substring(start), style: style));
  }
}

/// [text] without its Markdown marks, for places that show plain text.
String formattedPlain(String text) =>
    formattedSpans(text, null).map((span) => span.toPlainText()).join();
