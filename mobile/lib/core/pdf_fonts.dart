import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

/// The font every LearnLite PDF uses: Noto Sans (SIL Open Font License,
/// `assets/fonts/NotoSans-OFL.txt`), bundled so PDFs work offline.
///
/// The PDF library's built-in Helvetica has no glyphs outside Latin-1, so
/// text such as the workbook topic "Numbers 1–10" lost its dash and
/// learners' names with other letters could lose characters.
const _regularAsset = 'assets/fonts/NotoSans-Regular.ttf';
const _boldAsset = 'assets/fonts/NotoSans-Bold.ttf';

Future<pw.ThemeData>? _theme;

/// The shared PDF theme (loaded once per app run).
Future<pw.ThemeData> learnLitePdfTheme() => _theme ??= _load().then(
  (theme) => theme,
  onError: (Object error, StackTrace stack) {
    _theme = null; // let a later call try again
    return Future<pw.ThemeData>.error(error, stack);
  },
);

Future<pw.ThemeData> _load() async {
  final regular = pw.Font.ttf(await rootBundle.load(_regularAsset));
  final bold = pw.Font.ttf(await rootBundle.load(_boldAsset));
  return pw.ThemeData.withFont(
    base: regular,
    bold: bold,
    italic: regular,
    boldItalic: bold,
  );
}
