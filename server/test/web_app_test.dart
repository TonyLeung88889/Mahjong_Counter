// 網頁版：/app 派 Flutter web 檔（SPA、唔遮 API／admin、防 ../）、
// 網頁登入用 HttpOnly cookie（JavaScript 攞唔到 token）。
import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/web/web_session.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late Database db;
  late Handler handler;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_web_test');
    final web = Directory('${dir.path}/web')..createSync();
    File('${web.path}/index.html').writeAsStringSync('<html>麻雀發燒友</html>');
    File('${web.path}/main.dart.js').writeAsStringSync('console.log(1)');
    File('${web.path}/sqlite3.wasm').writeAsBytesSync([0, 97, 115, 109]);
    Directory('${web.path}/icons').createSync();
    File('${web.path}/icons/Icon-192.png').writeAsBytesSync([137, 80]);
    File('${dir.path}/secret.txt').writeAsStringSync('top secret');
    db = openServerDb('${dir.path}/s.sqlite');
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/av',
            webDir: web)
        .handler;
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<Response> get(String path, {Map<String, String>? headers}) async =>
      handler(
          Request('GET', Uri.parse('http://localhost$path'), headers: headers));
  Future<Response> send(String method, String path,
          {Object? body, Map<String, String>? headers}) async =>
      handler(Request(method, Uri.parse('http://localhost$path'),
          body: body == null ? null : jsonEncode(body), headers: headers));

  group('/app 靜態檔', () {
    test('/ → /app/；/app → /app/；/app/ = index.html（有 CSP）', () async {
      expect((await get('/')).headers['location'], '/app/');
      final r0 = await get('/app');
      expect(r0.statusCode, 301);
      expect(r0.headers['location'], '/app/');
      final r = await get('/app/');
      expect(r.statusCode, 200);
      expect(r.headers['content-type'], startsWith('text/html'));
      expect(await r.readAsString(), contains('麻雀發燒友'));
      expect(
          r.headers['content-security-policy'], contains("script-src 'self'"));
      expect(r.headers['x-frame-options'], 'DENY');
      expect(r.headers['cache-control'],
          'no-store, no-cache, must-revalidate, max-age=0');
      expect(r.headers['pragma'], 'no-cache');
    });

    test('content-type：js、wasm（application/wasm）、png', () async {
      expect((await get('/app/main.dart.js')).headers['content-type'],
          startsWith('text/javascript'));
      expect((await get('/app/sqlite3.wasm')).headers['content-type'],
          'application/wasm');
      expect((await get('/app/icons/Icon-192.png')).headers['content-type'],
          'image/png');
    });

    test('App 內頁（冇副檔名）→ index.html；唔存在嘅檔 → 404', () async {
      final r = await get('/app/friends/abc');
      expect(r.statusCode, 200);
      expect(await r.readAsString(), contains('麻雀發燒友'));
      expect((await get('/app/nope.js')).statusCode, 404);
    });

    test('../ 走唔出 web 資料夾', () async {
      for (final p in [
        '/app/../secret.txt',
        '/app/%2e%2e/secret.txt',
        '/app/icons/..%2f..%2fsecret.txt'
      ]) {
        final r = await get(p);
        expect(await r.readAsString(), isNot(contains('top secret')),
            reason: p);
      }
    });

    test('304：非核心資產用 Last-Modified；main.dart.js 用 no-store', () async {
      final js = await get('/app/main.dart.js');
      expect(js.headers['cache-control'], contains('no-store'));
      expect(js.headers['last-modified'], isNull);

      final r = await get('/app/sqlite3.wasm');
      final r2 = await get('/app/sqlite3.wasm',
          headers: {'if-modified-since': r.headers['last-modified']!});
      expect(r2.statusCode, 304);
    });

    test('/app 唔遮 API：/health、/admin/*（非管理員 404 JSON）、/apple…', () async {
      expect(await (await get('/health')).readAsString(), contains('ok'));
      final a = await get('/admin/users');
      expect(a.statusCode, 404);
      expect(a.headers['content-type'], startsWith('application/json'));
      expect(await a.readAsString(), isNot(contains('麻雀發燒友</html>')));
      // 「/apple…」唔當係 /app
      final b = await send('POST', '/billing/apple/notifications', body: {});
      expect(b.headers['content-type'], startsWith('application/json'));
      expect((await get('/appx')).statusCode, 404);
    });
  });

  group('網頁登入 cookie', () {
    const web = {webClientHeader: '1'};

    Future<(String cookie, Map<String, dynamic> body)> signUp() async {
      final r = await send('POST', '/register',
          body: {
            'username': 'ming',
            'password': 'pass1234',
            'email': testEmail('ming'),
          },
          headers: web);
      expect(r.statusCode, 200);
      final set = r.headers['set-cookie']!;
      final body = jsonDecode(await r.readAsString()) as Map<String, dynamic>;
      return (set, body);
    }

    String cookieValue(String setCookie) =>
        setCookie.split(';').first.split('=').sublist(1).join('=');

    test('註冊：token 放 HttpOnly Secure SameSite=Strict cookie，body 冇真 token',
        () async {
      final (set, body) = await signUp();
      expect(set, startsWith('$webSessionCookie='));
      expect(set, contains('HttpOnly'));
      expect(set, contains('Secure'));
      expect(set, contains('SameSite=Strict'));
      expect(set, contains('Path=/'));
      expect(body['token'], webCookieToken);
      expect(cookieValue(set), isNot(webCookieToken));
    });

    test('有 header + cookie = 登入咗；冇 header（跨站）cookie 唔算', () async {
      final (set, _) = await signUp();
      final cookie = '$webSessionCookie=${cookieValue(set)}';
      final ok = await get('/me', headers: {
        ...web,
        'cookie': cookie,
        'authorization': 'Bearer $webCookieToken',
      });
      expect(ok.statusCode, 200);
      expect(await ok.readAsString(), contains('ming'));
      final csrf = await get('/me', headers: {'cookie': cookie});
      expect(csrf.statusCode, 401);
      final noCookie = await get('/me',
          headers: {...web, 'authorization': 'Bearer $webCookieToken'});
      expect(noCookie.statusCode, 401);
    });

    test('登出清 cookie，舊 cookie 之後無效', () async {
      final (set, _) = await signUp();
      final cookie = '$webSessionCookie=${cookieValue(set)}';
      final h = {...web, 'cookie': cookie};
      final out = await send('POST', '/logout', headers: h);
      expect(out.statusCode, 200);
      expect(out.headers['set-cookie'], contains('Max-Age=0'));
      expect((await get('/me', headers: h)).statusCode, 401);
    });

    test('手機 App（冇 header）照舊：body 有 token、冇 cookie', () async {
      final r = await send('POST', '/register', body: {
        'username': 'amy',
        'password': 'pass1234',
        'email': testEmail('amy'),
      });
      expect(r.headers['set-cookie'], isNull);
      final body = jsonDecode(await r.readAsString()) as Map<String, dynamic>;
      expect(body['token'], isNot(webCookieToken));
      final me = await get('/me',
          headers: {'authorization': 'Bearer ${body['token']}'});
      expect(me.statusCode, 200);
    });
  });
}
