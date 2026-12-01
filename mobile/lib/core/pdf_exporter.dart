import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

/// What happened when the learner asked to keep a PDF.
enum PdfSaveOutcome {
  /// Written to the phone's Downloads (see [PdfSaveResult.savedName]).
  savedToDownloads,

  /// Handed to the system print dialog, which offers "Save as PDF". Used
  /// where no Downloads folder is available (web, desktop).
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
  /// Elsewhere: the print dialog, whose "Save as PDF" is the save path.
  Future<PdfSaveResult> save(Uint8List bytes, String filename) async {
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
