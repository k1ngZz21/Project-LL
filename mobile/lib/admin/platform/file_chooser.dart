import 'dart:typed_data';

import 'file_chooser_stub.dart'
    if (dart.library.js_interop) 'file_chooser_web.dart' as impl;

/// A file the admin chose to upload.
class ChosenFile {
  const ChosenFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// Opens the browser's file dialog for files with one of [extensions]
/// (without dots, for example `mp3`). Null when the admin cancels.
typedef FileChooser = Future<ChosenFile?> Function(List<String> extensions);

/// The chooser the admin screens use. Tests replace it.
FileChooser chooseFile = impl.chooseFile;
