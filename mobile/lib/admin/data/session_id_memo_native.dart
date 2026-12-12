import 'package:shared_preferences/shared_preferences.dart';

import 'session_id_memo.dart';

SessionIdMemo platformSessionIdMemo() => _PrefsSessionIdMemo();

class _PrefsSessionIdMemo implements SessionIdMemo {
  static const _key = 'learnlite.admin.previous_session_id';

  @override
  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(_key);

  @override
  Future<void> write(String id) async =>
      (await SharedPreferences.getInstance()).setString(_key, id);

  @override
  Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(_key);
}
