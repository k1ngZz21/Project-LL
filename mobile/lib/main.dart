import 'package:flutter/widgets.dart';

import 'entry/native_entry.dart'
    if (dart.library.js_interop) 'entry/web_entry.dart';

/// One LearnLite app, two interfaces on one Firebase Authentication:
/// - Android (and other native builds): the student interface
///   (`app/learnlite_app.dart`).
/// - Web: the admin interface (`admin/admin_app.dart`). Who is an
///   administrator is decided by the LearnLite server (FIREBASE_ADMIN_UIDS
///   and its admin registry), never by this app.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(await buildEntryApp());
}
