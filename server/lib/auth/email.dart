/// 電郵處理：顯示用（normalizeEmail）同防重複用（emailKey）分開。
library;

/// 電郵最長幾多字（RFC 5321）。
const maxEmailLength = 254;

final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// Gmail 嘅域名（`googlemail.com` 同 `gmail.com` 係同一個信箱）。
const _gmailDomains = {'gmail.com', 'googlemail.com'};

/// 去頭尾空格 + 細楷。儲存同寄信用呢個。
String normalizeEmail(String raw) => raw.trim().toLowerCase();

bool isValidEmail(String raw) {
  final e = normalizeEmail(raw);
  return e.length <= maxEmailLength && _emailPattern.hasMatch(e);
}

/// 判斷「係咪同一個信箱」嘅 key（UNIQUE）：
/// - 所有域名：去掉 `+標籤`（a+x@b.com = a@b.com）；
/// - Gmail：再去掉 local part 嘅 `.`，googlemail.com 當 gmail.com。
/// Apple 私人轉發地址（privaterelay.appleid.com）照計做一個電郵。
String emailKey(String raw) {
  final e = normalizeEmail(raw);
  final at = e.lastIndexOf('@');
  if (at <= 0) return e;
  var local = e.substring(0, at);
  var domain = e.substring(at + 1);
  final plus = local.indexOf('+');
  if (plus > 0) local = local.substring(0, plus);
  if (_gmailDomains.contains(domain)) {
    local = local.replaceAll('.', '');
    domain = 'gmail.com';
  }
  return '$local@$domain';
}
