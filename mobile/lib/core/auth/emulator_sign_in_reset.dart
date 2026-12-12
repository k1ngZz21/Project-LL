import 'emulator_sign_in_reset_native.dart'
    if (dart.library.js_interop) 'emulator_sign_in_reset_web.dart'
    as platform;

/// Web test builds pointed at the Auth emulator only: forgets the sign-in
/// the Firebase JS SDK kept in this browser, before Firebase starts.
///
/// With a kept sign-in, the SDK restores the user against the real
/// identitytoolkit.googleapis.com as soon as Firebase starts, before the app
/// can connect the emulator; the emulator is then refused ("too late") and
/// every later sign-in in that tab goes to the real project. The plugin
/// re-applies the emulator by itself only in debug builds, and the test
/// builds are profile builds. So these builds start signed out on every page
/// load. Does nothing on Android and in release builds.
Future<void> forgetKeptSignInForEmulator() =>
    platform.forgetKeptSignInForEmulator();
