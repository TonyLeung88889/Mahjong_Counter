// 網頁版冇訪客模式；伺服器亦一樣：除咗登入／註冊／忘記密碼／商店通知，
// 所有 API 冇登入一律 401（管理後台 404，唔透露存在）。
import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/web/web_session.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

const protected = [
  ('POST', '/auth/refresh'),
  ('GET', '/me'),
  ('PATCH', '/me'),
  ('DELETE', '/me'),
  ('POST', '/me/email'),
  ('POST', '/me/email/resend'),
  ('POST', '/me/email/verify'),
  ('GET', '/me/identities'),
  ('POST', '/me/identities/google'),
  ('DELETE', '/me/identities/google'),
  ('POST', '/billing/verify'),
  ('GET', '/users'),
  ('GET', '/friends'),
  ('POST', '/friends/request'),
  ('POST', '/friends/accept'),
  ('POST', '/friends/reject'),
  ('POST', '/friends/cancel'),
  ('GET', '/friends/suggestions'),
  ('POST', '/friends/suggestions/x/dismiss'),
  ('POST', '/users/x/block'),
  ('DELETE', '/users/x/block'),
  ('POST', '/me/avatar'),
  ('DELETE', '/me/avatar'),
  ('GET', '/users/x/avatar'),
  ('PUT', '/sessions/x'),
  ('GET', '/me/sessions'),
  ('GET', '/me/live-sessions'),
  ('GET', '/sessions/x'),
  ('DELETE', '/sessions/x'),
  ('GET', '/users/x/head-to-head'),
  ('POST', '/users/live-status'),
];

void main() {
  late Directory dir;
  late Handler handler;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_auth_req');
    handler = Api(openServerDb('${dir.path}/s.sqlite'),
            mailer: CapturingMailer(),
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/av',
            requirePremium: false)
        .handler;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Response> call(String m, String path, Map<String, String> h) async =>
      handler(Request(m, Uri.parse('http://localhost$path'),
          body: m == 'GET' || m == 'DELETE' ? null : jsonEncode({}),
          headers: h));

  final variants = {
    '冇 token': <String, String>{},
    '亂 token': {'authorization': 'Bearer nope'},
    '網頁記號冇 cookie': {
      webClientHeader: '1',
      'authorization': 'Bearer $webCookieToken',
    },
    '網頁假 cookie': {
      webClientHeader: '1',
      'cookie': '$webSessionCookie=forged',
    },
  };

  for (final MapEntry(key: name, value: h) in variants.entries) {
    test('$name：每條要登入嘅 API 都 401', () async {
      for (final (m, path) in protected) {
        final r = await call(m, path, h);
        expect(r.statusCode, 401, reason: '$m $path');
      }
    });
  }

  test('管理後台冇登入 = 404', () async {
    for (final path in [
      '/admin/overview',
      '/admin/users',
      '/admin/db/tables'
    ]) {
      expect((await call('GET', path, {})).statusCode, 404, reason: path);
    }
  });
}
