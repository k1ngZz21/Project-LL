import 'session_id_memo_native.dart'
    if (dart.library.js_interop) 'session_id_memo_web.dart'
    as platform;

/// Remembers the id of the admin session this page (web) or app (Android)
/// started last, never its secret. The next session start sends it as
/// `replaces`, so a reload or an app restart ends the previous session on
/// the server instead of leaving it open until its idle limit. The server
/// ends it only when it belongs to the same account: the id alone grants
/// nothing.
abstract class SessionIdMemo {
  Future<String?> read();
  Future<void> write(String id);
  Future<void> clear();
}

/// The tab's sessionStorage on the web (a new tab starts empty), the app's
/// private preferences on Android.
SessionIdMemo defaultSessionIdMemo() => platform.platformSessionIdMemo();

/// Kept in memory only; for tests.
class MemorySessionIdMemo implements SessionIdMemo {
  MemorySessionIdMemo([this.value]);
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String id) async => value = id;

  @override
  Future<void> clear() async => value = null;
}
