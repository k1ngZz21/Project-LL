#!/usr/bin/env bash
# Cloudflare Workers build of the LearnLite web app. wrangler.jsonc runs it
# (build.command) before `wrangler deploy` and `wrangler versions upload`.
#
# It builds mobile/ into mobile/build/web, the folder wrangler.jsonc serves,
# and writes mobile/build/web/_headers from firebase.json
# (tool/cloudflare_headers.mjs), so Cloudflare sends the same
# Content-Security-Policy and security headers as Firebase Hosting.
#
# Build variables (Cloudflare dashboard: Workers > project-ll > Settings >
# Build > Variables and secrets):
#   LEARNLITE_API_BASE_URL  optional. https://<host> or https://<host>:<port>
#                           of the classroom server. Unset: the app runs
#                           offline; the Tutor, content sync and the admin
#                           dashboard say the server is not configured. When
#                           set, the server's CORS_ORIGINS must list this
#                           site's https address.
#   FLUTTER_VERSION         optional, default below (same as local builds).
#
# Cloudflare's build image has no Flutter, so this clones the pinned version.
# When `flutter` is already on PATH (a local run), that one is used.
set -euo pipefail

FLUTTER_VERSION="${FLUTTER_VERSION:-3.47.1}"
API_BASE_URL="${LEARNLITE_API_BASE_URL:-}"

# Same rule as firebase_deploy.ps1, predeploy_guard.mjs and csp_check.py: the
# value goes into the Content-Security-Policy, where a space, quote or ';'
# would add directives.
if [ -n "$API_BASE_URL" ] &&
   ! printf '%s' "$API_BASE_URL" | grep -Eq '^https://[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?(:[0-9]{1,5})?$'; then
  echo "LEARNLITE_API_BASE_URL must be https://<host> or https://<host>:<port> with no path, got '$API_BASE_URL'." >&2
  exit 1
fi

if ! command -v flutter >/dev/null 2>&1; then
  FLUTTER_HOME="${HOME}/flutter-${FLUTTER_VERSION}"
  if [ ! -x "${FLUTTER_HOME}/bin/flutter" ]; then
    git clone --quiet --depth 1 --branch "${FLUTTER_VERSION}" \
      https://github.com/flutter/flutter.git "${FLUTTER_HOME}"
  fi
  export PATH="${FLUTTER_HOME}/bin:${PATH}"
fi
flutter --disable-analytics >/dev/null 2>&1 || true
flutter --version

mobile="$(cd "$(dirname "$0")/.." && pwd)"
cd "$mobile"
flutter pub get
build_args=(build web --release --no-web-resources-cdn)
if [ -n "$API_BASE_URL" ]; then
  build_args+=("--dart-define=LEARNLITE_API_BASE_URL=${API_BASE_URL}")
fi
flutter "${build_args[@]}"

node tool/cloudflare_headers.mjs "$API_BASE_URL"
echo "Built mobile/build/web for Cloudflare (API: ${API_BASE_URL:-none, offline})."
