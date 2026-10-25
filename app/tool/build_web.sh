#!/usr/bin/env bash
# 整網頁版（PWA）放入 server/web；伺服器喺 /app/ 派，同 API 同源。
# 用法：cd app && tool/build_web.sh
set -euo pipefail
cd "$(dirname "$0")/.."
flutter build web --release --base-href /app/ --no-web-resources-cdn --pwa-strategy=none
rm -rf ../server/web
cp -R build/web ../server/web
echo "已更新 server/web（$(du -sh ../server/web | cut -f1)）"
