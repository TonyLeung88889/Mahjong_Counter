import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late Handler handler;

  Future<Response> call(
    String method,
    String path, {
    Object? body,
    String? token,
    List<int>? bytes,
  }) async {
    return handler(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        body: bytes ?? (body == null ? null : jsonEncode(body)),
        headers: {
          if (token != null) 'authorization': 'Bearer $token',
          if (bytes != null) 'content-type': 'image/jpeg',
        },
      ),
    );
  }

  Future<Map<String, dynamic>> json(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  Future<(String, String)> register(String name) async {
    final r = await call('POST', '/register', body: {
      'username': name,
      'password': 'pass1234',
      'displayName': name,
      'email': testEmail(name),
    });
    final j = await json(r);
    final token = j['token'] as String;
    await call('POST', '/me/email/verify',
        body: {'code': mail.codeFor(testEmail(name))}, token: token);
    return (token, (j['user'] as Map)['id'] as String);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_groups_test');
    final db = openServerDb('${dir.path}/server.sqlite');
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/avatars',
            requirePremium: false)
        .handler;
  });

  tearDown(() => dir.deleteSync(recursive: true));

  final jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9];

  group('好友分類同步', () {
    test('建立時擁有者自動係成員；圖示可上傳下載', () async {
      final (token, uid) = await register('owner1');
      final (tb, bid) = await register('buddy1');
      await call('POST', '/friends/request',
          body: {'userId': bid}, token: token);
      await call('POST', '/friends/accept',
          body: {'userId': uid}, token: tb);

      const gid = '11111111-1111-4111-8111-111111111111';
      final rules = jsonEncode({
        'name': '香港麻雀 · 全銃',
        'mode': 'hongKong',
        'chongMode': 'full',
      });
      final put = await call('PUT', '/me/groups/$gid', body: {
        'name': '大學同學',
        'memberIds': [bid], // 唔傳自己都應該自動加
        'updatedAt': 1000,
        'rulesJson': rules,
      }, token: token);
      expect(put.statusCode, 200);
      final g = await json(put);
      expect(g['name'], '大學同學');
      expect(g['rulesJson'], rules);
      final members = (g['memberIds'] as List).cast<String>();
      expect(members, contains(uid));
      expect(members, contains(bid));

      final up = await call('POST', '/me/groups/$gid/icon',
          bytes: jpeg, token: token);
      expect(up.statusCode, 200);
      expect((await json(up))['iconVersion'], isA<int>());
      expect(
          File('${dir.path}/avatars/groups/$gid.jpg').existsSync(), isTrue);

      final get = await call('GET', '/me/groups/$gid/icon', token: token);
      expect(get.statusCode, 200);
      expect(get.headers['content-type'], 'image/jpeg');

      // 成員（buddy）可以睇圖示（guild）
      expect(
          (await call('GET', '/me/groups/$gid/icon', token: tb)).statusCode,
          200);

      final list = await json(await call('GET', '/me/groups', token: token));
      expect((list['groups'] as List).length, 1);

      // 刪除 tombstone
      expect(
          (await call('DELETE', '/me/groups/$gid', token: token)).statusCode,
          200);
      final after =
          await json(await call('GET', '/me/groups', token: token));
      expect((after['groups'] as List).single['deletedAt'], isNotNull);
    });
  });
}
