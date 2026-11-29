import 'package:flutter/widgets.dart';

import 'student_entry.dart';

/// Android (and other native builds): the student interface, with SQLite,
/// offline content and the AI Tutor.
Future<Widget> buildEntryApp() async => buildStudentApp();
