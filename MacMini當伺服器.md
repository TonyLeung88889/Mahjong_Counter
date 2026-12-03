# Mac Mini 當麻雀伺服器（唔用 AWS、唔用雲）

兩件嘢唔好撈埋：

| 嘢 | 邊度做 | Server 死咗會點 |
| --- | --- | --- |
| 下載、安裝 App | TestFlight / Play 內部測試 / Android APK | 唔受影響。App 裝咗就喺部電話 |
| 開枱、記番、找數 | 電話本機（計分引擎 + SQLite） | 唔受影響。規格就係離線第一 |
| 登入、好友、群組帳、多機同步 | 屋企 Mac Mini 上嘅 API | 暫時同步唔到；本機牌局照記，返到再送 |

Server 只係通訊錄同雲端帳本。計數唔經佢。

---

## 1. 本機點樣保證 server down 都用到

App 啟動唔好等伺服器。預設係訪客。

- 開局、記一鋪、Undo、找數：只讀寫本機 SQLite。計分用 `packages/scoring`，唔打 API。
- 登入、加好友、上傳牌局：先 `GET /health`，失敗就收起同步功能，唔好彈死畫面。
- 有網先寫入 outbox，恢復再送。規格已經係 append-only log + 本機重放。
- 伺服器地址**建置時寫入 App**（`--dart-define=SERVER_URL=…`），用戶唔使揀、唔使填，開 App 就自動連。連唔到（`/health` 3 秒冇回應）就自動行本機，返嚟自動轉返網上。建置時冇網址 = 純本機版。

驗收：熄 Mini、開飛行模式，仍然可以四人記 8 鋪然後找數。

---

## 2. Mini 做伺服器（屋企，唔開端口）

香港家居寬頻多數動態 IP，有時仲係 CGNAT。唔好 router 轉發 8787 出街，亦唔好將 Mini 放 DMZ。

用 **Cloudflare Tunnel**：Mini 自己連出 Cloudflare，朋友用 `https://` 連入。唔使固定 IP、唔使開 port，iPhone 亦過到 ATS。朋友只需裝 App。

### 2.1 機唔好訓

系統設定 → 鎖定畫面 → 選項：接電時防止自動進入睡眠。  
或者：

```bash
sudo pmset -c sleep 0 disksleep 0 displaysleep 10
```

系統設定 → 用戶與群組 → 自動登入：揀你個帳戶。Docker Desktop 同 cloudflared（登入版）都要登入咗先起。  
系統設定 → 能源：開 **停電後自動開機**。斷電就當 server down，App 仍然本地可用。

### 2.2 開 API

專案 `docker-compose.yml` 有 `api`：`restart: unless-stopped`，資料掛 `./server/data:/data`。

```bash
cd ~/coding/mahjong_counter
mkdir -p server/data
docker compose up -d api
```

Docker Desktop → Settings → General：開 **Start Docker Desktop when you sign in**。咁樣重開機 `api` 會自己返嚟。

**設定檔（密鑰只放呢度）**：

```bash
cd ~/coding/mahjong_counter/server
cp .env.example .env
chmod 600 .env          # 只有你自己讀到
open -e .env            # 填 RESEND_API_KEY、GOOGLE_SERVICE_ACCOUNT_JSON 等（見 上架同訂閱設定.md 第〇節）
```

- Docker（`docker-compose.yml` 已經 `env_file: ./server/.env`）同 launchd plist（WorkingDirectory 係 `server/`）都會自動讀 `server/.env`。改完要重開：`docker compose up -d --force-recreate api`。
- `APP_ENV=production`：寄信、Play 驗證、RTDN 驗證未設好就**唔會啟動**（log 會寫缺咗邊個變數，唔會印值）。自己朋友圈唔收費可以設 `REQUIRE_PREMIUM=false`，咁就只要寄信。
- `.env` **唔好**放 Drive、唔好 send 俾人；換 key 就喺 Resend／Google 後台撤銷舊嗰條。

唔想用 Docker 就用 `macos-service/hk.mahjong.server.plist`：把 `HOME`、`DART` 換成真實路徑，放到 `~/Library/LaunchAgents/`，然後 `launchctl load ~/Library/LaunchAgents/hk.mahjong.server.plist`。兩樣揀一樣，唔好同時開，會撞 8787。

### 2.3 Health check

```bash
curl http://127.0.0.1:8787/health
# {"ok":true}
docker compose ps api        # STATUS 要係 Up
docker compose logs -f api   # 見到「麻雀伺服器 http://0.0.0.0:8787」
```

### 2.4 快速試：trycloudflare（唔使 domain、唔使帳號）

```bash
brew install cloudflared
cloudflared tunnel --url http://127.0.0.1:8787
```

終端機會印一條 `https://xxxx-xxxx.trycloudflare.com`。用另一部電話（關 Wi‑Fi 用 4G/5G）：

```bash
curl https://xxxx-xxxx.trycloudflare.com/health
```

用呢條網址試 App（兩個方法揀一個）：

- **Debug build**（開發機／模擬器 `flutter run`）：帳號頁有「揀伺服器」，可以填呢條網址 → 試連接。
- **建一個測試版**：`flutter run --release --dart-define=SERVER_URL=https://xxxx-xxxx.trycloudflare.com`。

Release 版**冇**揀伺服器／自訂地址（用戶淨係見到登入），舊版存低嘅自訂地址會自動清走。

注意：只係試。關咗終端機就斷，每次重開網址都唔同，冇保證在線。**正式版一定要用 2.5 嘅固定網址**，因為網址係寫死喺 App 入面，網址一變就要重新出 App。

### 2.5 正式：Cloudflare Tunnel（固定網址）

1. 免費 Cloudflare 帳號，加自己嘅 domain `tonyleung88889.com`（DNS 要交俾 Cloudflare 管）。App 用嘅網址係 `https://mahjong.tonyleung88889.com`。
2. 建 tunnel：

```bash
cloudflared tunnel login            # 開瀏覽器揀你個 domain
cloudflared tunnel create mahjong   # 會印 Tunnel ID，同埋生成 ~/.cloudflared/<TUNNEL_ID>.json
```

3. 寫 `~/.cloudflared/config.yml`：

```yaml
tunnel: <TUNNEL_ID>
credentials-file: /Users/<你的用戶名>/.cloudflared/<TUNNEL_ID>.json

ingress:
  - hostname: mahjong.tonyleung88889.com
    service: http://127.0.0.1:8787
  - service: http_status:404
```

4. DNS：

```bash
cloudflared tunnel route dns mahjong mahjong.tonyleung88889.com
```

5. 前台試行：

```bash
cloudflared tunnel run mahjong
curl https://mahjong.tonyleung88889.com/health
# {"ok":true}
```

6. 裝成常駐服務（揀一樣）：

```bash
# 登入就起（用 ~/.cloudflared/config.yml）。配合 2.1 自動登入，建議用呢個。
cloudflared service install
```

```bash
# 開機就起（launch daemon，讀 /etc/cloudflared，唔讀 ~/.cloudflared）
sudo mkdir -p /etc/cloudflared
sudo cp ~/.cloudflared/config.yml ~/.cloudflared/<TUNNEL_ID>.json /etc/cloudflared/
# 再改 /etc/cloudflared/config.yml 嘅 credentials-file 做 /etc/cloudflared/<TUNNEL_ID>.json
sudo cloudflared service install
```

Docker Desktop 本身要登入先起，所以開機版 tunnel 喺未登入前都只會回 502。

改咗 config 要重啟：

```bash
sudo launchctl stop com.cloudflare.cloudflared
sudo launchctl start com.cloudflare.cloudflared
```

### 2.5b 寄驗證碼（註冊、改電郵、忘記密碼都要）

免費版：每月 3,000 封、每日 100 封（UTC 日），3 個 domain，唔使信用卡。驗證碼一個人一次一封，朋友圈用綽綽有餘。

1. 去 <https://resend.com> 開帳號 → **Domains → Add Domain** → 填 `tonyleung88889.com` → Region 揀近香港嘅（例如 Tokyo `ap-northeast-1`）。
   - 想穩陣啲可以改用子網域（例如 `mail.tonyleung88889.com`，寄件人就係 `no-reply@mail.tonyleung88889.com`）；Resend 建議子網域，兩樣都得。
2. Resend 嘅 **Records** 分頁會列出要加嘅 DNS（**一定要照抄 Resend 顯示嘅值**，下面只係樣）：

   | Cloudflare 類型 | 名稱 (Name) | 內容 | 其他 |
   |---|---|---|---|
   | MX | `send` | `feedback-smtp.<region>.amazonses.com` | Priority `10` |
   | TXT | `send` | `v=spf1 include:amazonses.com ~all` | |
   | TXT | `resend._domainkey` | `p=MIGfMA0…`（DKIM 公鑰，好長，照抄） | |
   | TXT | `_dmarc` | `v=DMARC1; p=none;` | 驗證完先加（建議） |

   - 2026 年 8 月之後新加嘅 domain，Resend 可能改為俾 **CNAME**（代替 MX＋TXT）；照 Records 分頁加就得。
   - Cloudflare → `tonyleung88889.com` → **DNS → Records → Add record**；Name 只填 `send`／`resend._domainkey`（唔使加 domain 尾）；Proxy 一定要 **DNS only（灰雲）**。
   - `send` 嗰條 MX 只係收退信，**唔會影響**你主域名收信（例如 Cloudflare Email Routing）。
3. 返 Resend 撳 **Verify DNS Records**，通常 15 分鐘內變 Verified（最長可以 72 小時）。
4. **API Keys → Create API Key** → Permission 揀 **Sending access**、Domain 揀 `tonyleung88889.com` → 複製（只顯示一次）。
5. 放入 Mac mini 嘅 `server/.env`（**只放伺服器，唔好放入 App 或者 Drive**）：
   ```
   MAIL_PROVIDER=resend
   RESEND_API_KEY=<剛才複製嗰條>
   MAIL_FROM=麻雀發燒友 <no-reply@tonyleung88889.com>
   ```
6. 重開伺服器 → App 註冊一個新帳號，應該一分鐘內收到 6 位數驗證碼（睇埋垃圾郵件）。Resend → Emails 頁可以睇送達狀態。

**後備：SMTP**（例如 Gmail：要開兩步驗證 → 「應用程式密碼」，每日約 500 封；或者 Brevo 免費每日 300 封）：
```
MAIL_PROVIDER=smtp
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
SMTP_SECURE=starttls      # 用 465 就填 ssl
SMTP_USER=你個gmail
SMTP_PASSWORD=<應用程式密碼>
MAIL_FROM=麻雀發燒友 <你個gmail>
```

**冇設定寄信會點**：伺服器唔會假裝寄咗——註冊回 503「暫時寄唔到驗證碼」、唔會開帳號；`APP_ENV=production` 仲會直接唔啟動。本機記分照用。開發測試可以用 `MAIL_PROVIDER=log`（驗證碼印喺伺服器 log；正式環境唔准用）。

### 2.6 將伺服器網址寫入 App（用戶唔使揀）

App 唔會再問用戶連邊部伺服器：網址喺**建置時**寫入，開 App 就自動連。

```text
https://mahjong.tonyleung88889.com
```

唔加 `:8787`。Cloudflare 對外係 443，入到 Mini 先轉 8787。

兩個方法（揀一個）：

1. 建置時傳（建議，唔使改 code）：

```bash
cd ~/coding/mahjong_counter/app
# Android 側載 APK（arm64）
flutter build apk --release --split-per-abi --target-platform android-arm64 \
  --dart-define=SERVER_URL=https://mahjong.tonyleung88889.com
# Google Play（AAB）
flutter build appbundle --release \
  --dart-define=SERVER_URL=https://mahjong.tonyleung88889.com
# iPhone（其他 dart-define 見 上架同訂閱設定.md）
flutter build ipa --release \
  --dart-define=SERVER_URL=https://mahjong.tonyleung88889.com
```

2. 寫死喺 code：`app/lib/net/server_targets.dart` 嘅 `publicServerUrl`（**而家已經係 `https://mahjong.tonyleung88889.com`**），build 唔傳 `SERVER_URL` 都會用佢。1.0.3 起嘅版本已經內置呢個網址。

規則：

| | Release 版 | Debug 版（開發） |
| --- | --- | --- |
| 用邊個網址 | 永遠用寫入嘅網址 | 預設寫入嘅網址；帳號頁可以揀區網／本機／自訂 |
| 揀伺服器／自訂地址 | 冇 | 有 |
| 舊版存低嘅自訂地址 | 開 App 自動清走 | 保留 |
| 冇寫網址（`SERVER_URL` 同 `publicServerUrl` 都空） | 純本機版：冇登入、冇帳號入口 | 本機模式，可以手動揀 |
| 伺服器 down | 自動行本機（狀態「離線（本機）」），返嚟自動轉返 | 一樣 |

網址一變（例如換 domain）就要重新 build 同派新版，所以一定要用 2.5 嘅固定網址，唔好用 trycloudflare。

---

### 2.7 管理員（App 入面嘅「管理後台」）

管理員角色**只可以喺伺服器設定**，App 改唔到。管理員要有已驗證電郵；敏感操作（改 Premium、刪用戶／牌局、改資料庫、下載備份）要喺 App 再輸入密碼。

**揀一：將你自己現有嘅帳號變管理員（最簡單）**

```bash
cd ~/coding/mahjong_counter
docker compose exec api dart run bin/admin.dart grant <你嘅用戶名>
docker compose exec api dart run bin/admin.dart list     # 睇邊個係管理員
```

之後重開 App（或者登出再登入），「我」頁就見到「管理後台」。收返：`... bin/admin.dart revoke <用戶名>`。

**揀二：喺 `server/.env` 設一個管理員帳號**（伺服器每次啟動都確保佢存在、密碼係呢個）

```bash
cd ~/coding/mahjong_counter
docker compose exec api dart run bin/admin.dart hash-password
# 輸入密碼兩次（唔會顯示），佢會印一行 ADMIN_PASSWORD_HASH='$argon2id$...'
open -e server/.env
```

喺 `server/.env` 加（**整行照貼，要有單引號**；唔好 send 俾人、唔好放 Drive）：

```text
ADMIN_USERNAME=<管理員用戶名>
ADMIN_PASSWORD_HASH='<上面印出嚟嗰個>'
ADMIN_EMAIL=<你嘅電郵>
```

```bash
docker compose up -d --force-recreate api
docker compose logs --tail=20 api     # 會見到「已開管理員帳號 …」；唔會印密碼
```

- 如果 `ADMIN_USERNAME` 係一個已經有嘅帳號，佢嘅密碼會變成 `.env` 嗰個（其他裝置要重新登入）。
- 都可以用 `ADMIN_PASSWORD=` 填明文（啟動時 hash，唔會入 log／資料庫），但正式環境最少 12 字，建議用 hash。
- `ADMIN_USERNAMES=a,b`：額外俾現有用戶管理員角色（每次啟動都會再俾；想收返要喺度剷走再 `revoke`）。
- 寫入 SQL 之前會自動備份去 `server/data/backups/`；「管理後台 → 資料庫 → 備份」可以即刻備份同下載。

## 3. 點樣俾人下載就用

Server 唔負責發 App。

| 平台 | 俾朋友裝 | 費用 |
| --- | --- | --- |
| iPhone | Apple Developer + TestFlight 外部測試 | US$99／年。最多約 1 萬個測試員 |
| iPhone 自己幾部 | Xcode 直裝，免費帳號 7 日過期 | $0，唔適合派俾人 |
| Android | `flutter build apk` 丟檔，或者 Play 內部測試 | 側載 $0；Play 一次 US$25 |

```bash
cd ~/coding/mahjong_counter/app
flutter build ipa          # 再上傳 TestFlight
flutter build apk --release
```

TestFlight 連結即係「下載咗就可以用」。build 時記得加 `--dart-define=SERVER_URL=https://mahjong.tonyleung88889.com`（見 2.6）。未登入都開到記分桌。

---

## 4. 備份同掛咗點算

帳號庫係 `server/data/server.sqlite`，頭像喺 `server/data/avatars/`。每日備份去第二隻碟。只得一份就等於冇備份。

用 SQLite 自己嘅 `.backup`，伺服器開住都抄得乾淨（唔好喺寫入中途直接 `cp`）：

```bash
mkdir -p /Volumes/Backup/mahjong
sqlite3 ~/coding/mahjong_counter/server/data/server.sqlite \
  ".backup '/Volumes/Backup/mahjong/server-$(date +%F).sqlite'"
```

頭像直接抄成個資料夾：

```bash
rsync -a ~/coding/mahjong_counter/server/data/avatars/ /Volumes/Backup/mahjong/avatars/
```

想每日自動：`crontab -e` 加

```text
0 4 * * * /usr/bin/sqlite3 /Users/<你的用戶名>/coding/mahjong_counter/server/data/server.sqlite ".backup '/Volumes/Backup/mahjong/server-$(date +\%F).sqlite'"
```

還原：`docker compose stop api`，將備份抄返做 `server/data/server.sqlite`（同 `avatars/`），再 `docker compose start api`。

- Mini 斷網、斷電、你出門關機：好友列表同帳同步暫停。每部電話已下載嘅牌局、進行中嘅本地局不受影響。
- 返電之後 Docker / cloudflared 自己起，outbox 再送。唔使叫朋友重裝。

唔做：router 開公開端口、App 經手錢、將計分邏輯只放伺服器。

## 5. 更新伺服器（例如 1.0.18，包括網頁版）

伺服器資料夾係 `~/coding/mahjong_counter`（`docker-compose.yml` 喺呢度；`server/.env` 同 `server/data/` 淨係喺呢度有）。
**唔好成個資料夾換走**：只係用 `rsync` 將新 code 抄入去，跳過 `.env` 同 `data`，亦唔刪任何嘢（冇 `--delete`）。
新 zip 入面冇 `.env`、冇 `data`、冇簽名 key。zip 入面頂層係 `mahjong_counter/`。

下載咗之後，`~/Downloads` 可能係 `mahjong_counter.zip`（Chrome），亦可能已經俾 Safari 自動解壓咗做資料夾 `mahjong_counter`（或者 `mahjong_counter 2`）。
下面會自己搵：邊個係 1.0.9 就用邊個；搵唔到就停，乜都唔改。

```bash
(
set -e
cd ~/coding/mahjong_counter
test -f docker-compose.yml && test -f server/.env || { echo "唔係伺服器資料夾，停"; exit 1; }
# 1. 搵新版（zip 或者 Safari 解壓咗嘅資料夾），要係 1.0.18
WANT='version: 1.0.25+37'
SRC=""
rm -rf /tmp/mj-new && mkdir -p /tmp/mj-new
# zsh：冇匹配時唔好當字面量（NULL_GLOB）；bash 忽略 setopt
setopt NULL_GLOB 2>/dev/null || true
for z in ~/Downloads/mahjong_counter*.zip; do
  [ -f "$z" ] || continue
  rm -rf /tmp/mj-new/* && unzip -q "$z" -d /tmp/mj-new
  if grep -qF "$WANT" /tmp/mj-new/mahjong_counter/app/pubspec.yaml 2>/dev/null; then SRC=/tmp/mj-new/mahjong_counter; break; fi
done
if [ -z "$SRC" ]; then
  for d in ~/Downloads/mahjong_counter*/; do
    [ -d "$d" ] || continue
    if grep -qF "$WANT" "${d}app/pubspec.yaml" 2>/dev/null; then SRC="${d%/}"; break; fi
  done
fi
[ -n "$SRC" ] && test -f "$SRC/docker-compose.yml" && test -f "$SRC/server/web/index.html" || { echo "~/Downloads 搵唔到 1.0.18（zip 或者資料夾），停"; exit 1; }
echo "用緊：$SRC"
# 2. 備份資料庫同 .env
mkdir -p ~/mahjong-backup
sqlite3 server/data/server.sqlite ".backup '$HOME/mahjong-backup/server-$(date +%F-%H%M).sqlite'"
cp server/.env ~/mahjong-backup/env-$(date +%F-%H%M)
# 2b. 網上功能要 Premium（管理員手動開；冇 Google Play 設定都照開機）
grep -q '^REQUIRE_PREMIUM=' server/.env && sed -i '' 's/^REQUIRE_PREMIUM=.*/REQUIRE_PREMIUM=true/' server/.env || echo 'REQUIRE_PREMIUM=true' >> server/.env
# 3. 抄新 code（唔掂 .env／data，唔刪嘢）
rsync -a --exclude '/server/.env' --exclude '/server/data/' "$SRC"/ ./
# 4. 重建同檢查
docker compose up -d --build api
sleep 5
docker compose logs --tail=30 api
curl -s http://127.0.0.1:8787/health
curl -sI http://127.0.0.1:8787/app/ | head -1
)
```

網頁版喺 Docker image 入面（`server/web`，已經預先整好），唔使另外裝。更新完：`https://mahjong.tonyleung88889.com/app/`（打 `https://mahjong.tonyleung88889.com/` 都會自動轉去）。
Cloudflare Tunnel 唔使改：成個網域本身已經去 8787。

### 開／收 Premium（REQUIRE_PREMIUM=true）
- App 或者網頁登入管理員帳號 →「我」→「管理後台」→「用戶」→ 揀人 →「設定 Premium」（或者喺用戶列表長按）→ 免費／1 個月／3 個月／1 年／永久／揀到期日。要再輸入一次密碼，會記入「紀錄」。
- Premium 跟帳號：Android App 同網頁版一樣；對方喺網頁撳「重新檢查 Premium」或者重開就解鎖。
- 未設定 Google Play（`GOOGLE_SERVICE_ACCOUNT_JSON`）都照開機，只係 App 撳訂閱會話「網上訂閱暫時未開放，請搵管理員開通 Premium」（log 有記錄）。

資料庫結構會自動升級（開機時 `CREATE TABLE IF NOT EXISTS`／加欄），唔使手動改。
