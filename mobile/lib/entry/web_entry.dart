import 'package:flutter/widgets.dart';

import '../admin/admin_app.dart';

/// Web: the admin interface. The student code (SQLite, PDF, audio) is not
/// part of the web bundle.
Future<Widget> buildEntryApp() async => AdminApp(store: await createAdminStore());
