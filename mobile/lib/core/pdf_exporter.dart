import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

/// What happened when the learner asked to keep a PDF.
enum PdfSaveOutcome {
  /// Written to the phone's Downloads (see [PdfSaveResult.savedName]).
  savedToDownloads,

  /// Handed to the system print dialog, which offers "Save as PDF". Used
  /// where no Downloads folder is available (desktop).
  openedPrintDialog,

  /// The learner closed the save picker without saving.
  cancelled,
}

class PdfSaveResult {
  const PdfSaveResult(this.outcome, {this.savedName});

  final PdfSaveOutcome outcome;
  final String? savedName;
}

/// Saves and shares generated PDFs (certificates). Injectable so widget
/// tests never reach the platform.
class PdfExporter {
  const PdfExporter();

  static const _channel = MethodChannel('learnlite/files');

  /// Android: a real file in Downloads (MainActivity, no permission needed).
  /// Web: a browser download (see [webDownload]).
  /// Elsewhere: the print dialog, whose "Save as PDF" is the save path.
  Future<PdfSaveResult> save(Uint8List bytes, String filename) async {
    if (kIsWeb) {
      return await webDownload(bytes, filename)
          ? PdfSaveResult(PdfSaveOutcome.savedToDownloads, savedName: filename)
          : const PdfSaveResult(PdfSaveOutcome.cancelled);
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final savedName = await _channel.invokeMethod<String>('saveToDownloads', {
        'bytes': bytes,
        'filename': filename,
        'mimeType': 'application/pdf',
      });
      return savedName == null
          ? const PdfSaveResult(PdfSaveOutcome.cancelled)
          : PdfSaveResult(
              PdfSaveOutcome.savedToDownloads,
              savedName: savedName,
            );
    }
    await Printing.layoutPdf(name: filename, onLayout: (_) async => bytes);
    return const PdfSaveResult(PdfSaveOutcome.openedPrintDialog);
  }

  /// Web only: the browser downloads the PDF (a blob link). The print
  /// dialog route ([Printing.layoutPdf]) is not used on the web because it
  /// injects an inline script into the page, which the site's
  /// Content-Security-Policy (firebase.json) blocks. The downloaded file
  /// opens in the browser's PDF viewer, which can print it.
  static Future<bool> webDownload(Uint8List bytes, String filename) =>
      Printing.sharePdf(bytes: bytes, filename: filename);

  /// Opens the system share sheet with the PDF as a file. The printing
  /// plugin writes it to the app cache and shares it through its own
  /// FileProvider, so no storage permission is needed.
  Future<void> share(Uint8List bytes, String filename) async {
    final shared = await Printing.sharePdf(bytes: bytes, filename: filename);
    if (!shared) {
      throw StateError('The share sheet could not be opened.');
    }
  }
}

/// Helvetica (the PDF's built-in font) has no Unicode support: characters
/// outside Latin-1 are silently dropped, so "Module 1 – Greetings" printed
/// as "Module 1  Greetings". Common punctuation is swapped for its Latin-1
/// form; anything else outside Latin-1 becomes "?" so a gap is visible.
String pdfSafeText(String value) {
  const replacements = {
    '–': '-', // en dash
    '—': '-', // em dash
    '‘': "'",
    '’': "'",
    'ʼ': "'", // modifier apostrophe, used in some Subanen spellings
    '“': '"',
    '”': '"',
    '…': '...',
    ' ': ' ',
  };
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    final char = String.fromCharCode(rune);
    final replacement = replacements[char];
    if (replacement != null) {
      buffer.write(replacement);
    } else if (rune <= 0xFF) {
      buffer.write(char);
    } else {
      buffer.write('?');
    }
  }
  return buffer.toString();
}
