// Hosting predeploy guard (firebase.json "hosting.predeploy").
//
//   node mobile/tool/predeploy_guard.mjs <api-host>
//
// <api-host> is the API server's host[:port], without "https://": the
// Firebase CLI runs hooks through cross-env, which on Windows normalizes the
// whole command as a path and would turn "https://x" into "https:\x".
//
// firebase.json passes the placeholder __LEARNLITE_API_HOST__.
// mobile/tool/firebase_deploy.ps1 deploys a copy of firebase.json with it
// (and __LEARNLITE_API_ORIGIN__ in the CSP) filled in, so:
//
// * `firebase deploy` run by hand with the base firebase.json fails here,
//   before anything is uploaded (its CSP would block the API);
// * the deploy also fails when the web build in the public folder was made
//   for another API address (for example a local test build), because the
//   address the build calls must be the one the CSP allows.
//
// Exit 0 = deploy may go on. Node is already needed by the Firebase CLI.
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

// Same rule as firebase_deploy.ps1 and csp_check.py: a host name or IPv4
// address and an optional port; no path, spaces, quotes or semicolons that
// could change the Content-Security-Policy.
const HOST_PATTERN = /^[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?(?::[0-9]{1,5})?$/;

function fail(message) {
  console.error(`LearnLite predeploy check failed: ${message}`);
  console.error('Deploy with: powershell -File mobile\\tool\\firebase_deploy.ps1 -ApiBaseUrl https://<server>');
  process.exit(1);
}

const apiHost = process.argv[2] ?? '';
if (apiHost.includes('__LEARNLITE_API_HOST__')) {
  fail('firebase.json still has the API address placeholders. They are filled in only by firebase_deploy.ps1.');
}
if (!HOST_PATTERN.test(apiHost)) {
  fail(`"${apiHost}" is not a <host> or <host>:<port> address.`);
}
const origin = `https://${apiHost}`;

const here = dirname(fileURLToPath(import.meta.url));
const publicDir = process.env.RESOURCE_DIR || resolve(here, '..', 'build', 'web');
const mainJs = join(publicDir, 'main.dart.js');
if (!existsSync(mainJs)) {
  fail(`no web build at ${publicDir}.`);
}
// The API address is compiled into main.dart.js as a string
// (--dart-define=LEARNLITE_API_BASE_URL). It must appear as a whole string:
// "https://a.org" must not match a build made for "https://a.org.evil.example".
if (!readFileSync(mainJs, 'utf8').includes(`"${origin}"`)) {
  fail(`the web build in ${publicDir} was not made for ${origin}. Rebuild it with firebase_deploy.ps1.`);
}
console.log(`LearnLite predeploy check passed: build and CSP both use ${origin}.`);
