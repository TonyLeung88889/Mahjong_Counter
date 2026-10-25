/// 管理後台睇資料庫時要遮住嘅嘢：密碼 hash、登入 token hash、驗證碼 hash 等。
/// 雙重把關：按欄名遮 + 按值嘅樣遮（防 `UNION`／改名繞過）。
library;

/// 一律遮住嘅欄名（任何表）。
const redactedColumns = {
  'password_hash',
  'salt',
  'token',
  'code_hash',
  'purchase_token',
  'billing_token',
};

/// 遮住之後顯示嘅值。
const redactedValue = '［已遮］';

final _argon2 = RegExp(r'^\$argon2');
// sha256 hex（token／驗證碼／舊密碼 hash）
final _hex = RegExp(r'^[0-9a-f]{64}$');

bool _looksSecret(Object? v) =>
    v is String && (_argon2.hasMatch(v) || _hex.hasMatch(v));

/// 遮一個欄位值。
Object? redact(String column, Object? value) {
  if (value == null) return null;
  if (redactedColumns.contains(column.toLowerCase())) return redactedValue;
  if (_looksSecret(value)) return redactedValue;
  if (value is List<int>) return '［${value.length} bytes］';
  return value;
}

/// 遮成行。
Map<String, Object?> redactRow(Map<String, Object?> row) => {
      for (final e in row.entries) e.key: redact(e.key, e.value),
    };
