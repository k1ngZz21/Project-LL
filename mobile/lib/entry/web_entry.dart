import 'package:flutter/widgets.dart';

import '../admin/admin_app.dart';
import '../admin/data/admin_store.dart';
import '../app/startup_app.dart';
import '../core/startup/startup_progress.dart';

/// Web: the admin interface. The student code (SQLite, PDF, audio) is not
/// part of the web bundle. Startup runs behind the startup screen.
Future<Widget> buildEntryApp() async => StartupApp<AdminStore>(
      title: 'LearnLite Admin',
      progress: StartupProgress.admin(),
      initialize: (progress) => createAdminStore(progress: progress),
      builder: (store, progress) => AdminApp(store: store, startup: progress),
    );
