import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The Firebase JS SDK keeps the signed-in user in this IndexedDB database
/// (default persistence), with a localStorage fallback.
const _authDatabase = 'firebaseLocalStorageDb';
const _authKeyPrefix = 'firebase:authUser:';

Future<void> forgetKeptSignInForEmulator() async {
  final storage = web.window.localStorage;
  for (var i = storage.length - 1; i >= 0; i--) {
    final key = storage.key(i);
    if (key != null && key.startsWith(_authKeyPrefix)) storage.removeItem(key);
  }
  final done = Completer<void>();
  void finish(web.Event _) {
    if (!done.isCompleted) done.complete();
  }

  final request = web.window.indexedDB.deleteDatabase(_authDatabase);
  request.onsuccess = finish.toJS;
  request.onerror = finish.toJS;
  // Nothing has opened the database yet at startup; if something did, the
  // deletion finishes when it closes. Startup does not wait for that.
  request.onblocked = finish.toJS;
  await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
}
