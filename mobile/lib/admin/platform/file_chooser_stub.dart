import 'file_chooser.dart';

/// The admin interface runs on the web; other builds have no file dialog.
Future<ChosenFile?> chooseFile(List<String> extensions) async =>
    throw UnsupportedError('Choosing files is only available in the web admin.');
