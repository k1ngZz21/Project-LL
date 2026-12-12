import 'package:web/web.dart' as web;

import 'session_id_memo.dart';

SessionIdMemo platformSessionIdMemo() => _TabSessionIdMemo();

/// sessionStorage: kept across a reload of this tab, gone when the tab
/// closes, and not shared with other tabs.
class _TabSessionIdMemo implements SessionIdMemo {
  static const _key = 'learnlite.admin.previous_session_id';

  @override
  Future<String?> read() async => web.window.sessionStorage.getItem(_key);

  @override
  Future<void> write(String id) async =>
      web.window.sessionStorage.setItem(_key, id);

  @override
  Future<void> clear() async => web.window.sessionStorage.removeItem(_key);
}
