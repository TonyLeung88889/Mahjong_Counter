#!/usr/bin/env bash
set -euo pipefail

PROD="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST="${PROD}_test"
DOCKER_CTX="orbstack"

echo "🚀 生產目錄：$PROD"
echo "📂 測試目錄：$TEST"

# ── 0. OrbStack 運行狀態與 Compose 版本檢查 ────────
if ! command -v orb >/dev/null 2>&1; then
  echo "❌ 找不到 orb 指令，請先安裝 OrbStack（brew install orbstack）。"
  exit 1
fi

if ! docker --context "$DOCKER_CTX" info >/dev/null 2>&1; then
  echo "⏳ OrbStack 未啟動，正在透過 orb start 啟動..."
  orb start
  ORB_READY=false
  for _ in $(seq 1 15); do
    if docker --context "$DOCKER_CTX" info >/dev/null 2>&1; then
      ORB_READY=true
      break
    fi
    sleep 1
  done
  if [ "$ORB_READY" = false ]; then
    echo "❌ OrbStack Docker 引擎在 15 秒內未能就緒，請檢查 OrbStack 狀態。"
    exit 1
  fi
fi

COMPOSE_VERSION=$(docker --context "$DOCKER_CTX" compose version --short 2>/dev/null || echo "0.0.0")
COMPOSE_VERSION="${COMPOSE_VERSION#v}"
REQUIRED_VER="2.24.0"
if ! printf '%s\n%s\n' "$REQUIRED_VER" "$COMPOSE_VERSION" | sort -V -C; then
  echo "❌ OrbStack Docker Compose 版本 ($COMPOSE_VERSION) 低於 2.24.0，不支援 !override 語法。"
  exit 1
fi
echo "✅ OrbStack 就緒（Compose 版本：${COMPOSE_VERSION}）"

# ── 0.5 檢查殘留測試容器 ─────────────────────────
if docker --context "$DOCKER_CTX" ps --format '{{.Names}}' | grep -q '^mahjong-api-test$'; then
  echo "⚠️ 測試容器正在 OrbStack 中運行，請先執行 $TEST/down.sh 停止容器再重新 setup"
  exit 1
fi

# ── 1. 前置檔案與 Port 檢查 ───────────────────────
[ -f "$PROD/docker-compose.yml" ]         || { echo "❌ 找不到 docker-compose.yml"; exit 1; }
[ -f "$PROD/server/.env" ]                || { echo "❌ 找不到 server/.env"; exit 1; }
[ -f "$PROD/server/data/server.sqlite" ]  || { echo "❌ 找不到 server/data/server.sqlite"; exit 1; }

if lsof -nP -iTCP:8788 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "❌ 端口 8788 已被其他服務監聽 (LISTEN)："
  lsof -nP -iTCP:8788 -sTCP:LISTEN
  exit 1
fi

# ── 2. 同步檔案 (含 --delete，保持舊檔乾淨) ─────────
mkdir -p "$TEST"
rsync -a --delete \
  --exclude '/server/.env' \
  --exclude '/server/data/' \
  --exclude '/.git' \
  --exclude 'setup_test_env.sh' \
  --exclude 'up.sh' --exclude 'down.sh' \
  --exclude 'docker-compose.test.yml' \
  "$PROD"/ "$TEST"/

# ── 3. 複製配置與停用敏感外部服務 ─────────────────
cp "$PROD/server/.env" "$TEST/server/.env"

# ⚠️ 請根據實際 .env 鍵值名稱取消下方註解：
# sed -i '' -e 's/^FCM_ENABLED=.*/FCM_ENABLED=false/' "$TEST/server/.env" 2>/dev/null || true
# sed -i '' -e 's/^SMTP_ENABLED=.*/SMTP_ENABLED=false/' "$TEST/server/.env" 2>/dev/null || true

mkdir -p "$TEST/server/data"
sqlite3 "$PROD/server/data/server.sqlite" ".backup '$TEST/server/data/server.sqlite'"

# ── 4. 生成 Override 檔 ──────────────────────────
cat > "$TEST/docker-compose.test.yml" << 'COMPOSE_EOF'
name: mahjong_test

services:
  api:
    container_name: mahjong-api-test
    ports: !override
      - "8788:8787"
    labels:
      - "dev.orbstack.http-port=8787"
    restart: "no"
COMPOSE_EOF

# ── 5. 生成捷徑啟動腳本 ───────────────────────────
cat > "$TEST/up.sh" << 'UP_EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

DOCKER_CTX="orbstack"

if ! docker --context "$DOCKER_CTX" info >/dev/null 2>&1; then
  echo "⏳ 正在啟動 OrbStack..."
  orb start
fi

echo "⚠️  提醒：測試環境共用 server/.env 之設定，請注意外部服務調用！"
echo "⏳ 正在透過 OrbStack 啟動測試容器..."
docker --context "$DOCKER_CTX" compose -p mahjong_test \
  -f docker-compose.yml -f docker-compose.test.yml \
  up -d --build api

echo ""
echo "🔍 驗證 Port 綁定狀態："
docker --context "$DOCKER_CTX" compose -p mahjong_test ps --format "table {{.Name}}\t{{.Ports}}\t{{.Status}}"

echo ""
echo "📋 最新 Log 輸出："
docker --context "$DOCKER_CTX" compose -p mahjong_test logs --tail=15 api

echo ""
echo "🌐 健康檢查 (最多等待 30 秒)..."
HEALTH_OK=false
for _ in $(seq 1 15); do
  if curl -sf http://127.0.0.1:8788/health >/dev/null 2>&1; then
    echo "✅ /health 回應正常！"
    HEALTH_OK=true
    break
  fi
  sleep 2
done

if [ "$HEALTH_OK" = false ]; then
  echo "⚠️ 30 秒內未偵測到 /health 正常回應，請執行 docker --context orbstack compose -p mahjong_test logs api 檢查"
fi

echo -n "🌐 /app/ 回應狀態: "
curl -sI http://127.0.0.1:8788/app/ | head -1 || true
echo "🌐 OrbStack 域名入口：https://mahjong-api-test.orb.local"
UP_EOF
chmod +x "$TEST/up.sh"

# ── 6. 生成捷徑停止腳本 ──────────────────────────
cat > "$TEST/down.sh" << 'DOWN_EOF'
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

echo "🛑 正在停止 OrbStack 測試容器..."
docker --context orbstack compose -p mahjong_test \
  -f docker-compose.yml -f docker-compose.test.yml down
DOWN_EOF
chmod +x "$TEST/down.sh"

echo ""
echo "✅ 測試環境建立完成（OrbStack）！"
echo "👉 啟動測試環境：$TEST/up.sh"
echo "👉 停止測試環境：$TEST/down.sh"
echo "🌐 測試 API 入口：http://127.0.0.1:8788（或 https://mahjong-api-test.orb.local）"