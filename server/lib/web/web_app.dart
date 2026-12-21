import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';

/// 網頁版（Flutter web build）喺 `/app/` 底下。API 冇任何路以 `/app` 開頭，
/// 所以唔會遮住 API 或者 `/admin/*`；只係 `/app` 同 `/app/...` 先嚟呢度。
const webAppPrefix = '/app';

bool isWebAppPath(String path) =>
    path == webAppPrefix || path.startsWith('$webAppPrefix/');

const _mime = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.ico': 'image/x-icon',
  '.svg': 'image/svg+xml',
  '.css': 'text/css; charset=utf-8',
  '.otf': 'font/otf',
  '.ttf': 'font/ttf',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2',
  '.txt': 'text/plain; charset=utf-8',
  '.map': 'application/json; charset=utf-8',
};

/// 網頁版嘅安全 header。CSP：只准自己個網域嘅 script（加 wasm），
/// 中文字型 Flutter 會由 fonts.gstatic.com 攞。
const webSecurityHeaders = {
  'content-security-policy': "default-src 'self'; "
      "script-src 'self' 'wasm-unsafe-eval'; "
      "style-src 'self' 'unsafe-inline'; "
      "img-src 'self' data: blob:; "
      "font-src 'self' data: https://fonts.gstatic.com; "
      "connect-src 'self' https://fonts.gstatic.com; "
      "worker-src 'self' blob:; "
      "manifest-src 'self'; "
      "object-src 'none'; base-uri 'self'; form-action 'self'; "
      "frame-ancestors 'none'",
  'strict-transport-security': 'max-age=31536000; includeSubDomains',
  'x-content-type-options': 'nosniff',
  'referrer-policy': 'same-origin',
  'x-frame-options': 'DENY',
};

/// 由 [root]（`flutter build web --base-href /app/` 嘅輸出）派檔。
/// 冇呢個檔、又唔似檔案（冇副檔名）＝ App 內頁 → index.html。
/// 一律 `no-cache` + Last-Modified（304），出新版即刻生效。
Handler webAppHandler(Directory root) {
  final base = p.normalize(root.absolute.path);
  return (Request request) async {
    if (request.method != 'GET' && request.method != 'HEAD') {
      return Response(405, headers: webSecurityHeaders);
    }
    final path = request.requestedUri.path;
    if (path == webAppPrefix) {
      return Response.movedPermanently('$webAppPrefix/');
    }
    String rel;
    try {
      rel = Uri.decodeComponent(path.substring(webAppPrefix.length + 1));
    } on ArgumentError {
      return Response(400, body: '路徑編碼無效', headers: webSecurityHeaders);
    }
    if (rel.contains('\x00')) {
      return Response(400, body: '路徑無效', headers: webSecurityHeaders);
    }
    var file =
        File(p.normalize(p.join(base, rel.isEmpty ? 'index.html' : rel)));
    if (!p.isWithin(base, file.path) && file.path != base) {
      return Response.notFound('搵唔到', headers: webSecurityHeaders);
    }
    if (!file.existsSync()) {
      if (p.extension(rel).isNotEmpty) {
        return Response.notFound('搵唔到', headers: webSecurityHeaders);
      }
      file = File(p.join(base, 'index.html'));
      if (!file.existsSync()) {
        return Response.notFound('網頁版未裝（冇 server/web）',
            headers: webSecurityHeaders);
      }
    }
    final stat = file.statSync();
    final ext = p.extension(file.path).toLowerCase();
    final noStore = !rel.startsWith('canvaskit/') &&
        const {'.html', '.js', '.mjs', '.json'}.contains(ext);
    final modified = HttpDate.format(stat.modified.toUtc());
    final headers = {
      ...webSecurityHeaders,
      'content-type': _mime[ext] ?? 'application/octet-stream',
      if (noStore) ...{
        'cache-control': 'no-store, no-cache, must-revalidate, max-age=0',
        'pragma': 'no-cache',
        'expires': '0',
      } else ...{
        'cache-control': 'no-cache',
        'last-modified': modified,
      },
    };
    if (!noStore) {
      final since = request.headers['if-modified-since'];
      if (since != null) {
        try {
          final t = HttpDate.parse(since);
          if (!stat.modified
              .toUtc()
              .isAfter(t.add(const Duration(seconds: 1)))) {
            return Response.notModified(headers: headers);
          }
        } on FormatException {
          // 唔識讀就當冇
        } on HttpException {
          // 同上
        }
      }
    }
    headers['content-length'] = '${stat.size}';
    return Response.ok(request.method == 'HEAD' ? null : file.openRead(),
        headers: headers);
  };
}
