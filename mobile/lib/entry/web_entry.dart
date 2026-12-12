import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

import 'student_entry.dart';

/// Web: every address, `/admin` included, opens the one LearnLite sign-in.
/// After it the classroom server decides where the account goes: an
/// administrator to the admin dashboard, everyone else to the learner
/// dashboard (see RoleRouter). There is no separate admin sign-in.
///
/// The student's SQLite database runs in the browser
/// (sqflite_common_ffi_web: sqlite3.wasm + sqflite_sw.js, stored in the
/// browser), so each browser keeps its own local progress.
Future<Widget> buildEntryApp() async {
  databaseFactory = databaseFactoryFfiWeb;
  return buildStudentApp();
}
