import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/entry/entry_route.dart';

void main() {
  test('only /admin opens the admin interface on the web', () {
    expect(isAdminPagePath('/admin'), isTrue);
    expect(isAdminPagePath('/admin/'), isTrue);
    expect(isAdminPagePath('/'), isFalse);
    expect(isAdminPagePath(''), isFalse);
    expect(isAdminPagePath('/administrator'), isFalse);
    expect(isAdminPagePath('/admin/session'), isFalse);
    expect(isAdminPagePath('/lessons'), isFalse);
  });

  test('LEARNLITE_INTERFACE=admin opens the admin at any address (local flutter run)', () {
    expect(opensAdminInterface('/', forced: 'admin'), isTrue);
    expect(opensAdminInterface('', forced: ' Admin '), isTrue);
    expect(opensAdminInterface('/lessons', forced: 'admin'), isTrue);
    // Without it, the address decides, as on the hosted site.
    expect(opensAdminInterface('/', forced: ''), isFalse);
    expect(opensAdminInterface('/admin', forced: ''), isTrue);
    expect(opensAdminInterface('/', forced: 'student'), isFalse);
    // This test run defines nothing, so the default is the address rule.
    expect(forcedInterface, isEmpty);
    expect(opensAdminInterface('/'), isFalse);
  });
}
