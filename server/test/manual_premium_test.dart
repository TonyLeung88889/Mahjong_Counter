// REQUIRE_PREMIUM=true、冇 Google Play 設定：伺服器照開；購買驗證話「未開放」；
// 管理員手動開／收 Premium（可設到期日）即刻生效，手機 App（Bearer）同網頁（cookie）一樣。
import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/admin/admin_accounts.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/web/web_session.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

const hasher = Argon2idHasher.fastForTests;
const bossPass = 'boss-password-1234';

void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late Database db;
  late Handler handler;
  late DateTime now;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_manual_premium');
    db = openServerDb('${dir.path}/s.sqlite');
    now = DateTime.now();
    // 冇 playStore（預設 UnconfiguredPlayStore）
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: hasher,
            avatarDir: '${dir.path}/av',
            clock: () => now,
            requirePremium: true)
        .handler;
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<Response> call(String m, String path,
          {Object? body, Map<String, String> headers = const {}}) async =>
      handler(Request(m, Uri.parse('http://localhost$path'),
          body: body == null ? null : jsonEncode(body), headers: headers));
  Future<Map<String, dynamic>> j(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  /// 註冊 + 驗證；[web] = 用網頁 cookie。回 (headers, userId)。
  Future<(Map<String, String>, String)> signUp(String name,
      {String password = 'pass1234', bool web = false}) async {
    final r = await call('POST', '/register',
        body: {
          'username': name,
          'password': password,
          'email': testEmail(name)
        },
        headers: web ? {webClientHeader: '1'} : {});
    final body = await j(r);
    final Map<String, String> h = web
        ? {
            webClientHeader: '1',
            'cookie': r.headers['set-cookie']!.split(';').first,
          }
        : {'authorization': 'Bearer ${body['token']}'};
    await call('POST', '/me/email/verify',
        body: {'code': mail.codeFor(testEmail(name))}, headers: h);
    return (h, (body['user'] as Map)['id'] as String);
  }

  Future<Map<String, String>> boss() async {
    final (h, _) = await signUp('boss', password: bossPass);
    AdminAccounts(db, hasher).grant('boss');
    expect(
        (await call('POST', '/admin/reauth',
                body: {'password': bossPass}, headers: h))
            .statusCode,
        200);
    return h;
  }

  Future<int> friends(Map<String, String> h) async =>
      (await call('GET', '/friends', headers: h)).statusCode;

  test('購買驗證：冇 Play 設定 → 503 BILLING_NOT_CONFIGURED（清楚講未開放）', () async {
    final (h, _) = await signUp('ming');
    final r = await call('POST', '/billing/verify',
        body: {
          'platform': 'google',
          'productId': 'premium_monthly',
          'purchaseToken': 'tok',
        },
        headers: h);
    expect(r.statusCode, 503);
    final body = await j(r);
    expect(body['code'], 'BILLING_NOT_CONFIGURED');
    expect(body['error'], billingNotConfiguredMessage);
  });

  for (final web in [false, true]) {
    final who = web ? '網頁' : 'App';
    test('$who：免費 402 → 管理員開永久 → 用得 → 收返 → 402', () async {
      final admin = await boss();
      final (h, id) = await signUp('ming', web: web);
      expect(await friends(h), 402);
      final st0 = await j(await call('GET', '/billing/status', headers: h));
      expect(st0['premium'], isFalse);
      expect(st0['required'], isTrue);

      final g = await call('POST', '/admin/users/$id/premium',
          body: {'grant': true}, headers: admin);
      expect(g.statusCode, 200);
      expect((await j(g))['premium'], isTrue);
      expect(await friends(h), 200);
      final st = await j(await call('GET', '/billing/status', headers: h));
      expect(st['premium'], isTrue);

      final rv = await call('POST', '/admin/users/$id/premium',
          body: {'grant': false}, headers: admin);
      expect(rv.statusCode, 200);
      expect(await friends(h), 402);
    });
  }

  test('有到期日：到期前用得，過咗就 402', () async {
    final admin = await boss();
    final (h, id) = await signUp('ming');
    final exp = now.add(const Duration(days: 30));
    await call('POST', '/admin/users/$id/premium',
        body: {'grant': true, 'expiresAt': exp.millisecondsSinceEpoch},
        headers: admin);
    expect(await friends(h), 200);
    now = exp.add(const Duration(days: 4)); // 過埋寬限期
    expect(await friends(h), 402);
  });

  test('開 Premium 要再輸入密碼（5 分鐘內），冇就 REAUTH_REQUIRED', () async {
    final (h, _) = await signUp('boss', password: bossPass);
    AdminAccounts(db, hasher).grant('boss');
    final (_, id) = await signUp('ming');
    final r = await call('POST', '/admin/users/$id/premium',
        body: {'grant': true}, headers: h);
    expect(r.statusCode, 403);
    expect((await j(r))['code'], 'REAUTH_REQUIRED');
  });
}
