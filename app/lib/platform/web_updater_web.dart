import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// 檢查伺服器 `version.json` 同目前執行中嘅版本標籤是否一致。
/// 如發現有新版，回傳新版本字串（例如 `v1.0.60+72`），否則回傳 null。
Future<String?> checkWebUpdateAvailable(String currentVersionLabel) async {
  try {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final resp = await web.window
        .fetch(
          'version.json?t=$ts'.toJS,
          web.RequestInit(cache: 'no-store'),
        )
        .toDart;
    if (!resp.ok) return null;
    final text = (await resp.text().toDart).toDart;
    final map = jsonDecode(text);
    if (map is! Map) return null;
    final ver = (map['version'] ?? '').toString().trim();
    final build = (map['build_number'] ?? '').toString().trim();
    if (ver.isEmpty) return null;
    final remote = build.isEmpty ? 'v$ver' : 'v$ver+$build';
    if (remote != currentVersionLabel.trim()) {
      return remote;
    }
  } catch (_) {
    // 離線或讀唔到 version.json 時靜默忽略
  }
  return null;
}

/// 清除 Service Worker 同 CacheStorage（保留 localStorage / IndexedDB 登入同資料），
/// 並以帶 cache-busting 參數重新載入頁面。
Future<void> applyWebUpdate() async {
  try {
    final sw = web.window.navigator.serviceWorker;
    final regs = (await sw.getRegistrations().toDart).toDart;
    for (final r in regs) {
      try {
        await r.unregister().toDart;
      } catch (_) {}
    }
  } catch (_) {}
  try {
    final caches = web.window.caches;
    final keys = (await caches.keys().toDart).toDart;
    for (final k in keys) {
      try {
        await caches.delete(k.toDart).toDart;
      } catch (_) {}
    }
  } catch (_) {}
  final loc = web.window.location;
  final uri = Uri.tryParse(loc.href);
  final ts = DateTime.now().millisecondsSinceEpoch.toString();
  if (uri != null) {
    final params = Map<String, String>.from(uri.queryParameters);
    params['_upd'] = ts;
    final next = uri.replace(queryParameters: params).toString();
    loc.replace(next);
  } else {
    loc.reload();
  }
}
