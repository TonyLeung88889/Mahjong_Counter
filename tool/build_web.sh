#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="${FLUTTER:-/home/box/flutter/bin}:$PATH"
cd app
# --no-web-resources-cdn: local canvaskit (required by our CSP)
# --no-wasm-dry-run: keep JS/CanvasKit build without dry-run warning
# Installability: app/web/pwa_sw.js via splash_boot.js (flutter_bootstrap.js omits Flutter SW)
# --no-tree-shake-icons: keep full MaterialIcons glyph set so cached/updated web clients never show □ tofu boxes
flutter build web --release --base-href /app/ \
  --no-web-resources-cdn \
  --no-wasm-dry-run \
  --no-tree-shake-icons
cd ..
rm -rf server/web
cp -a app/build/web server/web
rm -f server/web/flutter_service_worker.js
# Sanity
grep -q '1.0.' server/web/version.json
grep -q 'useLocalCanvasKit' server/web/flutter_bootstrap.js || grep -q 'onEntrypointLoaded' server/web/flutter_bootstrap.js
test -f server/web/pwa_sw.js || { echo "missing pwa_sw.js"; exit 1; }
grep -q 'pwa_sw.js' server/web/splash_boot.js
echo "web → server/web OK ($(cat server/web/version.json))"
