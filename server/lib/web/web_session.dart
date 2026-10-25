import 'dart:convert';

import 'package:shelf/shelf.dart';

/// 網頁版登入：真 token 放 HttpOnly cookie（JavaScript 讀唔到，XSS 偷唔走），
/// 瀏覽器只記住記號 [webCookieToken]。
///
/// 只有帶住 `x-mahjong-web: 1` 嘅請求先用 cookie：自訂 header 跨站送唔到
/// （要 CORS preflight，而 cookie 又係 SameSite=Strict），所以順便擋咗 CSRF。
/// 手機 App 照舊用 Authorization: Bearer，唔受影響。
const webClientHeader = 'x-mahjong-web';
const webCookieToken = 'web-cookie';
const webSessionCookie = '__Host-mj_session';

bool isWebClient(Request r) => r.headers[webClientHeader] == '1';

String? _cookie(Request r, String name) {
  final raw = r.headers['cookie'];
  if (raw == null) return null;
  for (final part in raw.split(';')) {
    final i = part.indexOf('=');
    if (i <= 0) continue;
    if (part.substring(0, i).trim() == name) {
      final v = part.substring(i + 1).trim();
      return v.isEmpty ? null : v;
    }
  }
  return null;
}

String _setCookie(String value, Duration maxAge) =>
    '$webSessionCookie=$value; Path=/; Max-Age=${maxAge.inSeconds}; '
    'HttpOnly; Secure; SameSite=Strict';

String get _clearCookie => _setCookie('', Duration.zero);

Middleware webSession({required Duration ttl}) => (inner) => (request) async {
      if (!isWebClient(request)) return inner(request);
      final auth = request.headers['authorization'];
      final cookie = _cookie(request, webSessionCookie);
      final usesCookie =
          cookie != null && (auth == null || auth == 'Bearer $webCookieToken');
      var req = request;
      if (usesCookie) {
        req = request.change(headers: {'authorization': 'Bearer $cookie'});
      } else if (auth == 'Bearer $webCookieToken') {
        // 有記號冇 cookie（例如清咗 cookie）：當冇登入
        req = request.change(headers: {'authorization': ''});
      }
      final res = await inner(req);
      final path = request.requestedUri.path;
      final signedOut = res.statusCode < 400 &&
          (path == '/logout' || (path == '/me' && request.method == 'DELETE'));
      if (signedOut || (res.statusCode == 401 && usesCookie)) {
        return res.change(headers: {'set-cookie': _clearCookie});
      }
      final type = res.headers['content-type'] ?? '';
      if (res.statusCode >= 400 || !type.startsWith('application/json')) {
        return res;
      }
      final body = await res.readAsString();
      Object? json;
      try {
        json = body.contains('"token"') ? jsonDecode(body) : null;
      } on FormatException {
        json = null;
      }
      if (json is Map<String, dynamic> &&
          json['token'] is String &&
          json['token'] != webCookieToken) {
        final token = json['token'] as String;
        json['token'] = webCookieToken;
        final out = jsonEncode(json);
        return res.change(body: out, headers: {
          'set-cookie': _setCookie(token, ttl),
          'content-length': '${utf8.encode(out).length}',
        });
      }
      return res.change(body: body);
    };
