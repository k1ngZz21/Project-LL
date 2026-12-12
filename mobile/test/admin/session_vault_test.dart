import 'package:flutter_test/flutter_test.dart';
import 'package:learnlite/admin/data/session_vault.dart';

void main() {
  test('outside the browser the admin session uses app-private storage', () {
    // The web build uses TabSessionVault (sessionStorage) instead, so a
    // session secret is not left in localStorage on a shared computer.
    expect(defaultSessionVault(), isA<PrefsSessionVault>());
  });
}
