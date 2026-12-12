// Writes mobile/build/web/_headers for the Cloudflare Workers deployment.
//
//   node mobile/tool/cloudflare_headers.mjs [https://<host>[:<port>]]
//
// The headers come from firebase.json (hosting.headers, source "**"), so
// Cloudflare and Firebase Hosting send the same Content-Security-Policy and
// security headers and there is one list to keep up to date. The API
// placeholder __LEARNLITE_API_ORIGIN__ in the CSP is replaced with the given
// origin, or removed when there is none (an offline build calls no server).
//
// With an origin, the web build must have been made for it (the same check
// as predeploy_guard.mjs): the address the app calls must be the one the CSP
// allows.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ORIGIN_PATTERN = /^https:\/\/[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?(?::[0-9]{1,5})?$/;
const PLACEHOLDER = '__LEARNLITE_API_ORIGIN__';

function fail(message) {
  console.error(`LearnLite Cloudflare headers: ${message}`);
  process.exit(1);
}

const origin = (process.argv[2] ?? '').trim();
if (origin && !ORIGIN_PATTERN.test(origin)) {
  fail(`"${origin}" is not https://<host> or https://<host>:<port>.`);
}

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '..', '..');
const webDir = resolve(here, '..', 'build', 'web');
const mainJs = join(webDir, 'main.dart.js');
if (!existsSync(mainJs)) {
  fail(`no web build at ${webDir}.`);
}
if (origin && !readFileSync(mainJs, 'utf8').includes(`"${origin}"`)) {
  fail(`the web build in ${webDir} was not made for ${origin}.`);
}

const config = JSON.parse(readFileSync(join(root, 'firebase.json'), 'utf8'));
const all = (config.hosting?.headers ?? []).find((entry) => entry.source === '**');
if (!all || !Array.isArray(all.headers) || all.headers.length === 0) {
  fail('firebase.json has no hosting.headers entry for "**".');
}

const lines = ['/*'];
for (const { key, value } of all.headers) {
  if (!/^[A-Za-z0-9-]+$/.test(key) || /[\r\n]/.test(value)) {
    fail(`header "${key}" cannot be written to _headers.`);
  }
  let text = value;
  if (key.toLowerCase() === 'content-security-policy') {
    if (!text.includes(PLACEHOLDER)) {
      fail(`the Content-Security-Policy in firebase.json has no ${PLACEHOLDER}.`);
    }
    text = origin ? text.replaceAll(PLACEHOLDER, origin) : text.replaceAll(` ${PLACEHOLDER}`, '');
    if (text.includes(PLACEHOLDER)) {
      fail(`${PLACEHOLDER} is left in the Content-Security-Policy.`);
    }
  }
  lines.push(`  ${key}: ${text}`);
}

writeFileSync(join(webDir, '_headers'), `${lines.join('\n')}\n`);
console.log(`Wrote ${join(webDir, '_headers')} (${all.headers.length} headers, API: ${origin || 'none'}).`);
