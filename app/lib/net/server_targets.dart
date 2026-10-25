/// 伺服器網址（固定，用戶唔使揀）。
///
/// App 用嘅網址 = 建置時 `--dart-define=SERVER_URL=https://…`，
/// 冇傳就用 [publicServerUrl]；兩樣都係空 = 只有本機模式（冇伺服器介面）。
/// Release 永遠用呢個網址；揀／自訂伺服器只喺 debug build 有（開發用）。
library;

/// Mac Mini 經 Cloudflare Tunnel 出嘅固定公開 HTTPS 網址（唔加 :8787）。
/// 有咗正式網址就填喺度，或者建置時用 `--dart-define=SERVER_URL=`。
const publicServerUrl = 'https://mahjong.tonyleung88889.com';

/// 建置時決定嘅內置網址。
const builtInServerUrl =
    String.fromEnvironment('SERVER_URL', defaultValue: publicServerUrl);

class ServerTarget {
  const ServerTarget({
    required this.id,
    required this.label,
    required this.url,
  });

  final String id;
  final String label;
  final String url;
}

/// Debug build 開發用嘅額外選項（內置網址由 `ServerConfig` 提供；release 唔會顯示）。
const devServerTargets = [
  ServerTarget(
    id: 'lan',
    label: '區網 Wi‑Fi',
    url: 'http://192.168.128.70:8787',
  ),
  ServerTarget(
    id: 'loopback',
    label: '呢部 Mac',
    url: 'http://127.0.0.1:8787',
  ),
];
