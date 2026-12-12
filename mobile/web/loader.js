// Start-up screen logic (index.html). Kept in its own file so the page has
// no inline script and a strict Content-Security-Policy can be applied.
(function () {
  var loader = document.getElementById('ll-loader');
  var hint = document.getElementById('ll-hint');
  var errorBox = document.getElementById('ll-error');
  var started = false;
  // Stack traces reveal internal file names and code paths, so they are
  // shown only to a developer running the app on this computer.
  var LOCAL = location.hostname === 'localhost' || location.hostname === '127.0.0.1';

  // The Flutter engine fires this when the app has drawn.
  window.addEventListener('flutter-first-frame', function () {
    started = true;
    loader.style.opacity = '0';
    setTimeout(function () { loader.remove(); }, 300);
  });

  function fail(message) {
    if (started) return;
    loader.classList.add('failed');
    hint.textContent = 'LearnLite could not start. Reload the page. If it keeps ' +
      'failing, check the browser console (F12).';
    errorBox.textContent = LOCAL
      ? String(message || 'Unknown error')
      : 'Technical details are hidden on this site.';
  }
  window.addEventListener('error', function (e) {
    fail(e.error && e.error.stack ? e.error.stack : e.message);
  });
  window.addEventListener('unhandledrejection', function (e) {
    var r = e.reason;
    fail(r && r.stack ? r.stack : r);
  });

  setTimeout(function () {
    if (!started && !loader.classList.contains('failed')) {
      hint.textContent = 'Still loading. Debug builds load many files, which takes ' +
        'longer in a OneDrive folder. If this does not finish, check whether the ' +
        'debugger is paused in VS Code or "flutter run" has stopped.';
    }
  }, 15000);
})();
