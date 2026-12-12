// Loads the Firebase JS SDK, then starts the Flutter app (index.html).
//
// The FlutterFire web plugins otherwise inject an inline <script> to import
// the SDK, which the site's Content-Security-Policy (firebase.json,
// script-src without 'unsafe-inline') blocks. When window.firebase_core is
// already set, firebase_core_web skips that injection and uses these
// modules instead.
//
// VERSION must equal supportedFirebaseJsSdkVersion of the firebase_core_web
// package in pubspec.lock, and the folder in firebase.json's script-src
// (https://www.gstatic.com/firebasejs/<VERSION>/) must match it;
// test/web_csp_test.dart fails when they differ (after `flutter pub
// upgrade`, update both).
const VERSION = '13.3.0';
const base = `https://www.gstatic.com/firebasejs/${VERSION}/`;

try {
  // firebase-app first: the other bundles import it, and loading them all
  // at once trips a WebKit module bug (flutterfire issue 18436).
  const core = await import(base + 'firebase-app.js');
  const [auth, firestore] = await Promise.all([
    import(base + 'firebase-auth.js'),
    // The bundle cloud_firestore_web expects (standard queries included).
    import(base + 'firebase-firestore-pipelines.js'),
  ]);
  // Set together, so the plugin never sees a half-loaded SDK.
  window.firebase_core = core;
  window.firebase_auth = auth;
  window.firebase_firestore = firestore;
} catch (error) {
  // Offline or blocked: the app still starts; sign-in reports the problem.
  console.warn('LearnLite: the Firebase SDK could not be loaded.', error);
} finally {
  const bootstrap = document.createElement('script');
  bootstrap.src = 'flutter_bootstrap.js';
  bootstrap.async = true;
  document.body.appendChild(bootstrap);
}
