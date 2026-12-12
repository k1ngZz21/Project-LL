import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

import '../admin/admin_app.dart';
import '../admin/data/admin_store.dart';
import '../app/startup_app.dart';
import '../core/startup/startup_progress.dart';
import 'entry_route.dart';
import 'student_entry.dart';

/// Web: `/admin` opens the admin interface; every other address opens the
/// student interface. The student's SQLite database runs in the browser
/// (sqflite_common_ffi_web: sqlite3.wasm + sqflite_sw.js, stored in the
/// browser), so each browser keeps its own local progress.
Future<Widget> buildEntryApp() async {
  if (opensAdminInterface(Uri.base.path)) {
    return StartupApp<AdminStore>(
      title: 'LearnLite Admin',
      progress: StartupProgress.admin(),
      initialize: (progress) => createAdminStore(progress: progress),
      builder: (store, progress) => AdminApp(store: store, startup: progress),
    );
  }
  databaseFactory = databaseFactoryFfiWeb;
  return buildStudentApp();
}
