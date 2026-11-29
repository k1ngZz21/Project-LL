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
}
