import 'package:flutter/foundation.dart';

import 'server_targets.dart';

/// 去尾 `/`、去空格。
String normalizeServerUrl(String url) {
  var u = url.trim();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

/// App 連邊部伺服器（單一真相）。
///
/// [allowCustom] false（release）：永遠用 [builtInUrl]，舊版存低嘅自訂地址會清走；
/// true（debug）：可以喺介面揀／自訂（開發用），存低嘅優先。
class ServerConfig {
  const ServerConfig({required this.builtInUrl, required this.allowCustom});

  static const _native =
      ServerConfig(builtInUrl: builtInServerUrl, allowCustom: kDebugMode);

  /// 網頁版：永遠用自己個網址（同源，`/app` 同 API 同一部伺服器，冇 CORS）。
  static final _web =
      ServerConfig(builtInUrl: Uri.base.origin, allowCustom: false);

  static ServerConfig get standard => kIsWeb ? _web : _native;

  final String builtInUrl;
  final bool allowCustom;

  String get defaultUrl => normalizeServerUrl(builtInUrl);

  /// [saved]：存低嘅自訂地址（空字串 = debug 揀咗本機模式）。
  String resolve(String? saved) =>
      allowCustom && saved != null ? normalizeServerUrl(saved) : defaultUrl;
}
