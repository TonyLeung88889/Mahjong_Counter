/// 純 Dart 輸入消毒工具（前端與計分核心共用，零 Flutter/IO 依賴）。
library;

/// ASCII 控制字元（不含 \n \r \t）、DEL、C1 控制字元、零寬字元與 Unicode BiDi 覆寫字元。
final RegExp _controlAndBidi = RegExp(
  r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]',
);

/// 單行文字消毒：移除換行、控制字元、零寬及 BiDi 欺騙字元，壓縮連續空白並限長。
String sanitizeSingleLine(String input, {int maxLength = 60}) {
  final stripped = input
      .replaceAll(_controlAndBidi, '')
      .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .trim();
  if (stripped.length <= maxLength) return stripped;
  return stripped.substring(0, maxLength).trimRight();
}

/// 多行文字消毒（備註、說明）：移除控制字元及 BiDi 覆寫字元，保留換行並限長。
String sanitizeMultiline(String input, {int maxLength = 500}) {
  final stripped = input
      .replaceAll(_controlAndBidi, '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trim();
  if (stripped.length <= maxLength) return stripped;
  return stripped.substring(0, maxLength).trimRight();
}

/// 判斷是否為純數字（含負號與小數點），避免把正常負數金額（如 -50）誤加引號。
final RegExp _numericPattern = RegExp(r'^-?\d+(\.\d+)?$');

/// CSV / Excel 公式注入防禦（CWE-1236）：
/// 對以 `=`, `+`, `-`, `@`, `\t`, `\r` 開頭的非數字字串加前導單引號中和。
String sanitizeCsvCell(String raw) {
  final cleaned = raw.replaceAll(_controlAndBidi, '');
  if (cleaned.isEmpty) return '';
  final first = cleaned[0];
  final isFormulaTrigger = first == '=' ||
      first == '+' ||
      first == '-' ||
      first == '@' ||
      first == '\t' ||
      first == '\r';
  if (isFormulaTrigger && !_numericPattern.hasMatch(cleaned.trim())) {
    return "'$cleaned";
  }
  return cleaned;
}

/// 消毒玩家名稱。
String sanitizePlayerName(String name) =>
    sanitizeSingleLine(name, maxLength: 32);

/// 消毒牌局／全日局標題。
String sanitizeTitle(String title) =>
    sanitizeSingleLine(title, maxLength: 60);

/// 消毒單鋪備註。
String sanitizeNote(String note) =>
    sanitizeMultiline(note, maxLength: 300);
