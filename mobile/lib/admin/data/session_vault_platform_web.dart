import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

import 'session_vault.dart';

/// Web: the browser tab's sessionStorage.
SessionVault platformSessionVault() => TabSessionVault();

/// Keeps the admin session record in sessionStorage instead of
/// localStorage. It survives a reload of the same tab, but not closing the
/// tab or the browser, and other tabs cannot read it, so a session secret
/// is not left behind on a shared classroom computer. A record that an
/// older version kept in localStorage is deleted the first time this vault
/// is used.
class TabSessionVault implements SessionVault {
  static const _key = 'learnlite_admin_session';

  bool _legacyRemoved = false;

  Future<void> _removeLegacyCopy() async {
    if (_legacyRemoved) return;
    _legacyRemoved = true;
    try {
      await (await SharedPreferences.getInstance()).remove(_key);
    } catch (_) {
      // Storage unavailable (for example blocked by the browser): nothing to remove.
    }
  }

  @override
  Future<StoredAdminSession?> read() async {
    await _removeLegacyCopy();
    try {
      return StoredAdminSession.decode(web.window.sessionStorage.getItem(_key));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(StoredAdminSession session) async {
    await _removeLegacyCopy();
    try {
      web.window.sessionStorage.setItem(_key, session.encode());
    } catch (_) {
      // Storage blocked: the session works until the page is reloaded.
    }
  }

  @override
  Future<void> clear() async {
    await _removeLegacyCopy();
    try {
      web.window.sessionStorage.removeItem(_key);
    } catch (_) {}
  }
}
