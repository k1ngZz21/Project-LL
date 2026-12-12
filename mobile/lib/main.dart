import 'package:flutter/widgets.dart';

import 'entry/native_entry.dart'
    if (dart.library.js_interop) 'entry/web_entry.dart';

/// One LearnLite app with one sign-in on Firebase Authentication, on Android
/// and on the web (`app/learnlite_app.dart`). After the sign-in the
/// LearnLite server decides whether the account opens the learner dashboard
/// or the admin dashboard (FIREBASE_ADMIN_UIDS and its admin registry,
/// asked by `features/auth/role_router.dart`), never this app.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(await buildEntryApp());
}
