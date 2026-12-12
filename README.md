# 麻雀發燒友（mahjong_counter）

離線優先（Offline-First）的跨平台麻雀與牌局計分 App，採用 Flutter + 本機 SQLite，搭配自架 Dart API 伺服器（Mac mini + Docker + Cloudflare Tunnel）。支援 **港式清章**、**跑馬仔**、**德州撲克** 與 **全日局（Day Session）**，提供逐鋪流水、智能找數、好友圈子對帳、個人風格與技術分析（含稱號系統），以及多裝置雲端同步。

---

## 目錄

- [核心特色](#核心特色)
- [專案結構](#專案結構)
- [支援玩法與計分規則](#支援玩法與計分規則)
- [全日局（Day Session）](#全日局day-session)
- [好友、圈子、快捷玩法與雲端同步](#好友圈子快捷玩法與雲端同步)
- [個人檔、技術分析與稱號](#個人檔技術分析與稱號)
- [快速開始與本機開發](#快速開始與本機開發)
- [網頁版建置與 Mac mini 伺服器部署](#網頁版建置與-mac-mini-伺服器部署)
- [測試](#測試)

---

## 核心特色

- **離線優先記分**：所有牌局與逐鋪流水皆優先寫入本機 SQLite（`mahjong_counter.sqlite`），無網路時照常開枱、記鋪、換人與找數；恢復連線後自動背景同步。
- **多種牌局模式**：完整涵蓋 **港式清章（含 Jackpot 獎池）**、**跑馬仔（1:2 固定規則、自摸先有馬）** 及 **德州撲克**。
- **全日局（Day Session）**：將同一天連續打的多場不同玩法整合在同一個全日局下，各自設定玩法與注碼，統一計算全日總結算與最少轉帳路線。
- **中途換人與精準流水**：一場可容納超過四位玩家（雲端同步上限 12 人），各人僅計算自己實際上桌的鋪數，支援逐步 Undo（含還原換人與槓／追豬事件）。
- **技術分析與個人稱號**：統計食糊率、自摸率、出銃率、平均番數／中馬數等指標，自動歸納打法風格與頒發專屬稱號徽章，並內建於個人檔與全日局每一局。
- **窄機與大字友善**：所有頁面皆通過 `320px` 寬度（iPhone SE）與 `1.3×` 系統字體無爆版（overflow）自動化測試，並採用高對比色塊與清晰框線設計以提升按鈕辨識度。

---

## 專案結構

```text
mahjong_counter/
├── app/                # Flutter 前端（iOS / Android / Web / macOS）
│   ├── lib/
│   │   ├── data/       # SQLite schema、GameRepository、DaySessionRepository
│   │   ├── net/        # ApiClient、登入憑證加密存放、伺服器位址設定
│   │   ├── roster/     # 候選人排序與同圈推薦演算法
│   │   ├── screens/    # 開枱、牌枱、全日局、流水、找數、個人檔、好友、登入等畫面
│   │   ├── stats/      # 戰績與好友對帳計算
│   │   ├── sync/       # 雲端同步排程與衝突處理
│   │   └── widgets/    # 共用元件（技術分析、風格卡、玩家選擇器、快捷玩法等）
│   └── test/           # Widget 與整合測試（340+ 測試）
├── packages/scoring/   # 純 Dart 計分引擎（清章、跑馬仔、德州撲克、找數、技術分析）
├── server/             # 自架 Dart + SQLite API 伺服器與靜態 Web 託管
├── tool/               # 建置腳本（如 build_web.sh）
├── docker-compose.yml  # API 伺服器與測試容器編排
├── MacMini當伺服器.md   # Mac mini 正式部署、Cloudflare Tunnel 與備份指南
└── 啟動伺服器-MacMini.md # Mac mini 區網／開發快速啟動指南
```

---

## 支援玩法與計分規則

### 1. 港式清章（香港麻雀）

- **注碼與番數封頂**：開枱即可設定「起糊番」、「封頂番數」（預設 8／10／13，或自訂 3–20 番）與「封頂金額」（$128／$256／$512／$1024 或自訂）。其餘番數依番數曲線等比推算（14–20 番依半辣節奏 `×1.5`、`×2` 交替），開枱頁即時顯示完整番數表。
- **固定自摸與詐糊規則**：自摸總收固定為出銃 `×1.5`（三家均分）；炸糊／詐糊金額比照自摸每家；支援一炮多響、包自摸與 **Jackpot 獎池**（選用，預設關閉）。
- **規則快照**：每場開枱皆把規則寫入該局 `rules_json`，後續調整預設設定不會影響歷史牌局。

### 2. 跑馬仔

- **1:2 固定注碼**：提供 `$5/$10`、`$10/$20`、`$20/$40`、`$50/$100` 或自訂底數，大數固定為 `2 × 底`。
- **自摸先有馬，出銃不計馬**：
  - **出銃**：出銃者固定支付 **大數（2 × 底）**，不計馬。
  - **自摸**：三家各付 **大數（2 × 底）**；**每中一隻馬，三家各加付一個大數**。
  - 範例（`$10/$20`）：出銃固定收 `$20`；自摸 0 馬每家付 `$20`；自摸中 2 馬每家付 `$20 + $20×2 = $60`。
- **即場槓／追豬事件**（獨立記於流水，不算一鋪）：

| 項目 | 計法 | 範例（$10/$20） |
| --- | --- | --- |
| 放槓（大明槓） | 出牌者付 `3 × 底` | $30 |
| 明槓（加槓） | 三家各付 `1 × 底` | 每家 $10 |
| 暗槓 | 三家各付 `2 × 底` | 每家 $20 |
| 追豬 | 被追者付其餘三家各 `1 × 底` | 各 $10 |

### 3. 德州撲克

- 支援籌碼買入（Buy-in）表、記分結算與無籌碼手牌流程（開手、Fold、選贏家、All-in 標示），並整合至好友對帳與全日局。

---

## 全日局（Day Session）

針對同一天連續開多局（例如下午打清章、晚上打跑馬仔再加一場德州撲克）的使用情境：

- **分模式規則設定**：開立全日局時可同時勾選並分別設定 **清章**、**跑馬仔**、**德州撲克** 規則，亦支援直接套用已儲存的 **快捷玩法** 或綁定 **好友圈子預設玩法**。
- **隨時增減與編輯各局**：在全日局頁面可隨時開新一局、調整各模式的規則預設，並即時檢視當日各局狀態。
- **全日總結算**：自動彙總整天所有已結算牌局的淨額，計算最少筆數轉帳路線。
- **全日與單局技術分析**：全日局頁面提供整日總覽的個人打法風格卡片，並可在每一局點開「分析」切換玩家，查看該局的個人風格與技術分析。

---

## 好友、圈子、快捷玩法與雲端同步

- **好友圈子（分類）**：於「好友」頁新增、改名、刪除圈子並自訂圈子圖示；建立者自動成為成員。開枱與換人時若過半數在座玩家屬於同一圈子，系統會優先推薦該圈未落場成員。
- **快捷玩法與圈子預設**：可將常用規則存成快捷玩法或指定為圈子預設，於一般開枱與全日局皆可一鍵套用。
- **登入體驗與密碼管理器**：預設勾選「記住我」，支援以 Email 或用戶名登入，整合 `AutofillGroup` 與系統密碼管理器（Apple／Google Password Manager）自動填入與儲存。
- **穩定雲端同步**：
  - 採用離線 outbox 機制，上傳時自動將**已找數牌局排在進行中牌局之前**，避免換局時觸發 `409 IN_LIVE_GAME` 衝突。
  - 首頁與同步狀態列清楚顯示待同步筆數與同步進度，點擊即可手動立即同步。

---

## 個人檔、技術分析與稱號

- **戰績總覽**：以「已找數牌局」為準，統計場數、勝／負／和、勝率、單場最高贏輸、每場／每月／每年淨額，並依各鋪實際金流推算與每位好友的對戰淨額。
- **頭像**：選圖後自動置中裁切為 `256×256` JPEG，優先存本機並於有連線時同步至伺服器；未設定頭像時顯示姓名縮寫。
- **技術分析與稱號**：計算食糊率、自摸比例、出銃率、平均番數、平均中馬等指標，依表現頒發多款趣味風格標籤與稱號徽章（如自摸專精、鐵壁防守、大牌專家等）。

---

## 快速開始與本機開發

### 前置需求

- Flutter SDK（Dart `>=3.3.0 <4.0.0`）
- Docker（執行自架 API 伺服器或容器測試時使用）

### 啟動 Flutter App

```bash
cd app
flutter pub get
flutter run
```

> 若為全新 clone 且需補齊各平台專案檔：
> ```bash
> cd app
> flutter create . --project-name mahjong_counter --org hk.mahjong --platforms ios,android,web,macos
> flutter pub get
> ```

### 權限設定備忘

- **iOS（`app/ios/Runner/Info.plist`）**：使用頭像選相／拍照需宣告 `NSPhotoLibraryUsageDescription` 與 `NSCameraUsageDescription`。
- **Android 13+**：使用系統相簿選擇器，不需額外儲存權限。
- **macOS**：於 entitlements 加入 `com.apple.security.files.user-selected.read-only`。

---

## 網頁版建置與 Mac mini 伺服器部署

API 伺服器與編譯後的 Flutter Web 皆透過 Docker 容器統一提供服務（建議搭配 Cloudflare Tunnel 提供 HTTPS 對外連線，無需開放路由器連接埠）。

### 建置網頁版並重啟 API 容器

```bash
./tool/build_web.sh
docker compose up -d --build api
curl http://127.0.0.1:8787/health
```

- 網頁版使用本地 CanvasKit（`--no-web-resources-cdn`，符合嚴格 CSP）與自訂 `app/web/pwa_sw.js`，編譯產物會自動複製到 `server/web/` 並由 API 容器提供服務。
- 伺服器資料存放在 `server/data/server.sqlite` 與 `server/data/avatars/`（已列入 `.gitignore`，請定期備份）。
- 詳細部署與備份流程請參閱：
  - 正式環境（不休眠、Cloudflare Tunnel、常駐、備份）：[`MacMini當伺服器.md`](MacMini當伺服器.md)
  - 開發／區網快速版：[`啟動伺服器-MacMini.md`](啟動伺服器-MacMini.md)
  - App 公開網址設定：`app/lib/net/server_targets.dart`（`publicServerUrl`）

### 主要 API 端點

除 `/health`、`/register`、`/login`、`/auth/password/*` 外，其餘端點皆須攜帶 `Authorization: Bearer <token>`（Web 端支援 HttpOnly Cookie）。

| 方法 | 路徑 | 說明 |
| --- | --- | --- |
| `GET` | `/health` | 健康檢查（回傳 `{"ok":true}`） |
| `POST` | `/register` / `/login` | 註冊（需電郵驗證）與登入 |
| `GET` | `/me` | 取得目前登入帳號資訊 |
| `POST` / `DELETE` | `/me/avatar` | 上傳（JPEG／PNG ≤ 512 KB）或移除頭像 |
| `GET` | `/users/:id/avatar` | 取得指定用戶頭像 |
| `PUT` / `GET` / `DELETE` | `/sessions/:id` | 上傳、讀取或刪除牌局（淨額須歸零，最多 12 人） |
| `GET` | `/me/sessions` | 取得參與過的牌局清單 |
| `GET` | `/users/:id/head-to-head` | 取得與指定好友的對戰統計 |
| `GET` / `PUT` / `DELETE` | `/me/groups` | 好友圈子與圈子預設玩法同步 |
| `GET` / `PUT` / `DELETE` | `/me/rules-presets` | 個人快捷玩法雲端同步 |

---

## 測試

```bash
cd packages/scoring && dart test
cd server && dart test
cd app && flutter test
```

亦可使用 Docker 執行計分核心測試：

```bash
docker compose --profile test run --rm test
```
