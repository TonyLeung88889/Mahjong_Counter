# 用 Mac Mini 做麻雀伺服器（開發／區網快速版）

登入、註冊、個人檔、加好友都經呢個 API。記分仍然先寫本機 SQLite，伺服器熄咗都照記。

俾朋友喺屋企以外連（Cloudflare Tunnel、常駐、備份）：睇 `MacMini當伺服器.md`。

## 1. 開伺服器

用 Docker（建議，`restart: unless-stopped`，資料喺 `server/data/`）：

```bash
cd ~/coding/mahjong_counter
mkdir -p server/data
docker compose up -d api
docker compose logs -f api
```

唔用 Docker：

```bash
cd ~/coding/mahjong_counter
mkdir -p server/data
cd server
dart pub get
dart run bin/server.dart
```

見到 `麻雀伺服器 http://0.0.0.0:8787` 就得。呢個終端機唔好關。兩樣揀一樣，唔好同時開。

## 2. 試連接

```bash
curl http://127.0.0.1:8787/health
```

應回 `{"ok":true}`。

## 3. App 填伺服器

App 入「個人檔 → 登入」伺服器填：

- 朋友／屋企以外：`https://mahjong.tonyleung88889.com`（Cloudflare Tunnel，唔加 `:8787`）
- 同一個 Mac 跑 App：`http://127.0.0.1:8787`
- 同一 Wi‑Fi 嘅 iPhone／另一部機：`http://<Mini 區網 IP>:8787`

查 Mini 區網 IP：

```bash
ipconfig getifaddr en0
```

例如 `192.168.1.23`。

## 4. 區網先要理：防火牆

系統設定 → 網絡 → 防火牆：允許 `dart` 或 Docker 入站 8787。  
只用 Cloudflare Tunnel 就唔使，cloudflared 係由 Mini 自己連出去。

## 5. iOS 用區網 HTTP（開發先要）

Cloudflare Tunnel 係 HTTPS，正式用唔使改。區網 `http://` 測試先要喺 `ios/Runner/Info.plist` 加：

```xml
<key>NSAppTransportSecurity</key>
<dict>
  <key>NSAllowsLocalNetworking</key>
  <true/>
</dict>
```

macOS App 喺 `macos/Runner/DebugProfile.entitlements` 同 `Release.entitlements` 確認有：

```xml
<key>com.apple.security.network.client</key>
<true/>
```
