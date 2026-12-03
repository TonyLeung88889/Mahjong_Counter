import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

/// 1.0.13：房間碼入房；圈子預設玩法跟帳號同步。
void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late Handler handler;

  Future<Response> call(String method, String path,
          {Object? body, String? token}) =>
      Future.sync(() => handler(Request(
            method,
            Uri.parse('http://localhost$path'),
            body: body == null ? null : jsonEncode(body),
            headers: {if (token != null) 'authorization': 'Bearer $token'},
          )));

  Future<Map<String, dynamic>> json(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  Future<(String, String)> register(String name) async {
    final j = await json(await call('POST', '/register', body: {
      'username': name,
      'password': 'pass1234',
      'email': testEmail(name),
    }));
    final token = j['token'] as String;
    await call('POST', '/me/email/verify',
        body: {'code': mail.codeFor(testEmail(name))}, token: token);
    return (token, (j['user'] as Map)['id'] as String);
  }

  Map<String, dynamic> liveUpload(List<String?> userIds) => {
        'title': '房間碼局',
        'startedAt': DateTime.now().millisecondsSinceEpoch,
        'live': true,
        'mode': 'hongKong',
        'players': [
          for (var i = 0; i < 4; i++)
            {
              'key': 'p$i',
              'name': 'P$i',
              'userId': i < userIds.length ? userIds[i] : null,
              'net': 0,
              'hu': 0,
              'zimo': 0,
              'chong': 0,
            },
        ],
        'transfers': [],
      };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_r113');
    final db = openServerDb('${dir.path}/s.sqlite');
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/av',
            requirePremium: false)
        .handler;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('房間碼入房', () {
    test('進行中 PUT 會派 6 位房間碼；非好友可用碼入房旁觀；完場後碼失效入唔到',
        () async {
      final host = await register('host113');
      final guest = await register('guest113'); // 唔做好友

      final put = await call('PUT', '/sessions/S113',
          body: liveUpload([host.$2]), token: host.$1);
      expect(put.statusCode, 200);
      final putBody = await json(put);
      expect(putBody['joinCode'], isA<String>());
      final code = putBody['joinCode'] as String;
      expect(code.length, 6);
      expect(RegExp(r'^[A-Z0-9]{6}$').hasMatch(code), isTrue);

      // 陌生人未入房：GET 404
      final before = await call('GET', '/sessions/S113', token: guest.$1);
      expect(before.statusCode, 404);

      final join = await call('POST', '/sessions/join',
          body: {'code': code.toLowerCase()}, token: guest.$1);
      expect(join.statusCode, 200);
      final joinBody = await json(join);
      expect(joinBody['id'], 'S113');
      expect(joinBody['joinCode'], code);

      final after = await call('GET', '/sessions/S113', token: guest.$1);
      expect(after.statusCode, 200);
      expect((await json(after))['joinCode'], code);

      final live = await json(
          await call('GET', '/me/live-sessions?includeOwn=1', token: guest.$1));
      final ids = [
        for (final s in live['sessions'] as List) (s as Map)['id'],
      ];
      expect(ids, contains('S113'));

      // 完場：清 join_code
      final settledPayload = liveUpload([host.$2])..remove('live');
      settledPayload['settledAt'] = DateTime.now().millisecondsSinceEpoch;
      final settle = await call('PUT', '/sessions/S113',
          body: settledPayload, token: host.$1);
      expect(settle.statusCode, 200);
      final settleBody = await json(settle);
      expect(settleBody.containsKey('joinCode'), isFalse);

      final joinDead = await call('POST', '/sessions/join',
          body: {'code': code}, token: guest.$1);
      expect(joinDead.statusCode, anyOf(404, 410));
    });

    test('錯碼／無效格式', () async {
      final u = await register('solo113');
      final bad = await call('POST', '/sessions/join',
          body: {'code': '!!!'}, token: u.$1);
      expect(bad.statusCode, 400);
      final miss = await call('POST', '/sessions/join',
          body: {'code': 'ZZZZZZ'}, token: u.$1);
      expect(miss.statusCode, 404);
    });
  });

  group('圈子預設玩法', () {
    test('PUT／GET 帶 rulesJson；再開唔帶就保留舊預設', () async {
      final (token, uid) = await register('owner113');
      const gid = '22222222-2222-4222-8222-222222222222';
      final rules = jsonEncode({
        'name': '跑馬仔 \$10/\$20',
        'mode': 'paoma',
        'paoma': {'stake': 10, 'horses': 2},
      });
      final put = await call('PUT', '/me/groups/$gid', body: {
        'name': '週末局',
        'memberIds': <String>[],
        'updatedAt': 2000,
        'rulesJson': rules,
      }, token: token);
      expect(put.statusCode, 200);
      final g = await json(put);
      expect(g['memberIds'], contains(uid));
      expect(g['rulesJson'], rules);

      final put2 = await call('PUT', '/me/groups/$gid', body: {
        'name': '週末局改名',
        'memberIds': <String>[],
        'updatedAt': 3000,
        // 唔傳 rulesJson → 保留
      }, token: token);
      expect(put2.statusCode, 200);
      final g2 = await json(put2);
      expect(g2['name'], '週末局改名');
      expect(g2['rulesJson'], rules);

      final list = await json(await call('GET', '/me/groups', token: token));
      final row = (list['groups'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((x) => x['id'] == gid);
      expect(row['rulesJson'], rules);
    });
  });
}
