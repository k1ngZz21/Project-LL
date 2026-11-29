#!/usr/bin/env bash
# Cloudflare Pages build for the LearnLite web app (student at /, admin at
# /admin). Cloudflare's build image has no Flutter, so this installs the
# pinned Flutter version, then builds mobile/ to mobile/build/web.
#
# Cloudflare Pages settings (repository k1ngZz21/Project-LL):
#   Root directory:          (empty, repository root)
#   Build command:           bash mobile/tool/cloudflare_build.sh
#   Build output directory:  mobile/build/web
#   Environment variable:    LEARNLITE_API_BASE_URL=https://<backend host>
#                            (the FastAPI server; its CORS_ORIGINS must list
#                            this site's exact https://<project>.pages.dev)
set -euo pipefail

FLUTTER_VERSION="${FLUTTER_VERSION:-3.47.1}"
: "${LEARNLITE_API_BASE_URL:?Set LEARNLITE_API_BASE_URL in the Cloudflare Pages environment variables to the https address of the LearnLite server}"
case "$LEARNLITE_API_BASE_URL" in
  https://*) ;;
  *) echo "LEARNLITE_API_BASE_URL must start with https://" >&2; exit 1 ;;
esac

FLUTTER_HOME="${HOME}/flutter-${FLUTTER_VERSION}"
if [ ! -x "${FLUTTER_HOME}/bin/flutter" ]; then
  git clone --depth 1 --branch "${FLUTTER_VERSION}" https://github.com/flutter/flutter.git "${FLUTTER_HOME}"
fi
export PATH="${FLUTTER_HOME}/bin:${PATH}"
flutter --disable-analytics >/dev/null 2>&1 || true
flutter --version

cd "$(dirname "$0")/.."
flutter pub get
flutter build web --release --dart-define=LEARNLITE_API_BASE_URL="${LEARNLITE_API_BASE_URL}"
echo "Built mobile/build/web for ${LEARNLITE_API_BASE_URL}"
