/// 伺服器端輸入消毒、SQL LIKE 跳脫、Apple 回調防護與 HTTP 安全標頭工具。
library;

/// 一般 JSON API 請求體上限（64 KB），防記憶體耗盡 DoS。
const int maxJsonBodyBytes = 64 * 1024;

/// Apple 網頁登入回調表單上限（16 KB）。
const int maxAppleCallbackBytes = 16 * 1024;

/// ASCII 控制字元（不含 \n \r \t）、DEL、C1 控制字元、零寬字元與 Unicode BiDi 覆寫字元。
final RegExp _controlAndBidi = RegExp(
  r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
);

/// API 預設安全回應標頭。
const Map<String, String> apiSecurityHeaders = {
  'strict-transport-security': 'max-age=31536000; includeSubDomains',
  'x-content-type-options': 'nosniff',
  'x-frame-options': 'DENY',
  'referrer-policy': 'no-referrer',
  'cache-control': 'no-store',
};

/// 單行輸入消毒（顯示名、群組名、牌局標題）。
String sanitizeSingleLine(String input, {int maxLength = 60}) {
  final stripped = input
      .replaceAll(_controlAndBidi, '')
      .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .trim();
  if (stripped.length <= maxLength) return stripped;
  return stripped.substring(0, maxLength).trimRight();
}

/// 多行輸入消毒（聊天訊息、備註）。
String sanitizeMultiline(String input, {int maxLength = 500}) {
  final stripped = input
      .replaceAll(_controlAndBidi, '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trim();
  if (stripped.length <= maxLength) return stripped;
  return stripped.substring(0, maxLength).trimRight();
}

/// 電郵標頭（收件人／主旨）消毒：強制去除 CR/LF 防 SMTP Header Injection。
String sanitizeEmailHeader(String input, {int maxLength = 200}) =>
    sanitizeSingleLine(input, maxLength: maxLength);

/// SQL LIKE 通配符跳脫（搭配 `ESCAPE '\'` 使用）。
String escapeSqlLike(String input) => input
    .replaceAll(r'\', r'\\')
    .replaceAll('%', r'\%')
    .replaceAll('_', r'\_');

/// 驗證 Android Package Name 格式，防止 Intent URI 注入。
final RegExp _androidPackagePattern =
    RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$');

bool isValidAndroidPackage(String pkg) =>
    pkg.length <= 128 && _androidPackagePattern.hasMatch(pkg);

/// Apple Sign-In form_post 回調白名單欄位與重新 URL 編碼，
/// 防止注入 `#Intent` 片段或 `\r\n` CRLF 標頭。
const Set<String> _appleCallbackAllowedKeys = {
  'code',
  'id_token',
  'state',
  'user',
  'error',
};

String sanitizeAppleCallbackQuery(String rawForm) {
  final params = Uri.splitQueryString(rawForm);
  final filtered = <String, String>{};
  for (final entry in params.entries) {
    if (!_appleCallbackAllowedKeys.contains(entry.key)) continue;
    final cleanVal = entry.value.replaceAll(RegExp(r'[\r\n\x00]'), '');
    if (cleanVal.isEmpty) continue;
    filtered[entry.key] = cleanVal;
  }
  return Uri(queryParameters: filtered).query;
}
