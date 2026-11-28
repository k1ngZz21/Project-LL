import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'file_chooser.dart';

/// Browser file dialog through a hidden `<input type="file">`.
Future<ChosenFile?> chooseFile(List<String> extensions) {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = extensions.map((e) => '.$e').join(',');
  final result = Completer<ChosenFile?>();

  input.onchange = (web.Event _) {
    final file = input.files?.item(0);
    if (file == null) {
      result.complete(null);
      return;
    }
    file.arrayBuffer().toDart.then(
      (buffer) => result.complete(
        ChosenFile(name: file.name, bytes: Uint8List.view(buffer.toDart)),
      ),
      onError: (Object e) => result.completeError(e),
    );
  }.toJS;
  // Fired when the dialog closes without a choice (current browsers).
  input.addEventListener(
    'cancel',
    (web.Event _) {
      if (!result.isCompleted) result.complete(null);
    }.toJS,
  );
  input.click();
  return result.future;
}
