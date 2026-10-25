/// 讀 `.env`（KEY=VALUE，一行一個；# 係註解；值可以用 '…' 或 "…" 包住）。
/// 真正嘅環境變數優先（唔會被 .env 蓋過）。
library;

Map<String, String> parseEnvFile(String content) {
  final out = <String, String>{};
  for (final raw in content.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final body = line.startsWith('export ') ? line.substring(7) : line;
    final eq = body.indexOf('=');
    if (eq <= 0) continue;
    final key = body.substring(0, eq).trim();
    var value = body.substring(eq + 1).trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    out[key] = value;
  }
  return out;
}

/// [fileEnv] 補 [processEnv] 冇嘅值。
Map<String, String> mergeEnv(
        Map<String, String> processEnv, Map<String, String> fileEnv) =>
    {...fileEnv, ...processEnv};
