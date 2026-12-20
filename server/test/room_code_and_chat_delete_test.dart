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
  }) async {
    return handler(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        body: body == null ? null : jsonEncode(body),
        headers: {
          if (token != null) 'authorization': 'Bearer $token',
          if (body != null) 'content-type': 'application/json',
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
    dir = Directory.systemTemp.createTempSync('mj_room_chat_test');
    final db = openServerDb('${dir.path}/server.sqlite');
    handler = Api(
      db,
      mailer: mail,
      limits: AbuseLimits.relaxed,
      passwordHasher: Argon2idHasher.fastForTests,
      avatarDir: '${dir.path}/avatars',
      requirePremium: false,
    ).handler;
  });

  tearDown(() => dir.deleteSync(recursive: true));

  group('房間碼撤銷同重設', () {
    test('枱主撤銷房間碼後舊碼失效，續傳牌局唔會自動生返，重設先有新碼；非枱主 403', () async {
      final (hostToken, hostId) = await register('host1');
      final (otherToken, _) = await register('guest1');

      final payload = {
        'title': '測試局',
        'startedAt': DateTime.now().millisecondsSinceEpoch,
        'live': true,
        'mode': 'hongKong',
        'players': [
          {'key': 'p1', 'name': 'host1', 'userId': hostId, 'net': 0},
          {'key': 'p2', 'name': 'B', 'net': 0},
          {'key': 'p3', 'name': 'C', 'net': 0},
          {'key': 'p4', 'name': 'D', 'net': 0},
        ],
        'transfers': <Object>[],
      };

      final put1 = await call('PUT', '/sessions/s-revoke-1',
          body: payload, token: hostToken);
      expect(put1.statusCode, 200);
      final code1 = (await json(put1))['joinCode'] as String?;
      expect(code1, isNotNull);

      // 非枱主撤銷 → 403
      final badRevoke =
          await call('DELETE', '/sessions/s-revoke-1/room-code', token: otherToken);
      expect(badRevoke.statusCode, 403);

      // 枱主撤銷 → 200
      final revoke =
          await call('DELETE', '/sessions/s-revoke-1/room-code', token: hostToken);
      expect(revoke.statusCode, 200);
      expect((await json(revoke))['joinCode'], isNull);

      // 舊碼唔可以入房
      final joinOld = await call('POST', '/sessions/join',
          body: {'code': code1}, token: otherToken);
      expect(joinOld.statusCode, 404);

      // 之後再 PUT 更新進行中牌局，唔應該偷生返房間碼
      final put2 = await call('PUT', '/sessions/s-revoke-1',
          body: payload, token: hostToken);
      expect(put2.statusCode, 200);
      expect((await json(put2))['joinCode'], isNull);

      // 枱主主動重設 → 有新碼且入到房
      final regen = await call('POST', '/sessions/s-revoke-1/room-code/regenerate',
          token: hostToken);
      expect(regen.statusCode, 200);
      final code2 = (await json(regen))['joinCode'] as String?;
      expect(code2, isNotNull);
      expect(code2, isNot(code1));

      final joinNew = await call('POST', '/sessions/join',
          body: {'code': code2}, token: otherToken);
      expect(joinNew.statusCode, 200);
    });
  });

  group('圈子聊天室刪除訊息', () {
    test('發送者可刪自己訊息、其他成員刪唔到（403）、圈主可刪任何成員訊息', () async {
      final (ownerToken, _) = await register('owner1');
      final (m1Token, m1Id) = await register('member1');
      final (m2Token, m2Id) = await register('member2');

      const gid = 'g-chat-del-1';
      final putG = await call('PUT', '/me/groups/$gid',
          body: {
            'name': '測試圈',
            'memberIds': [m1Id, m2Id],
          },
          token: ownerToken);
      expect(putG.statusCode, 200);

      // member1 發兩條訊息
      final post1 = await call('POST', '/me/groups/$gid/messages',
          body: {'body': '第一條'}, token: m1Token);
      expect(post1.statusCode, 200);
      final msg1 = (await json(post1))['id'] as String;

      final post2 = await call('POST', '/me/groups/$gid/messages',
          body: {'body': '第二條'}, token: m1Token);
      expect(post2.statusCode, 200);
      final msg2 = (await json(post2))['id'] as String;

      // member2 嘗試刪 member1 嘅訊息 → 403
      final badDel = await call('DELETE', '/me/groups/$gid/messages/$msg1',
          token: m2Token);
      expect(badDel.statusCode, 403);

      // member1 刪自己嘅第一條 → 200
      final selfDel = await call('DELETE', '/me/groups/$gid/messages/$msg1',
          token: m1Token);
      expect(selfDel.statusCode, 200);

      // 圈主刪 member1 嘅第二條 → 200
      final ownerDel = await call('DELETE', '/me/groups/$gid/messages/$msg2',
          token: ownerToken);
      expect(ownerDel.statusCode, 200);

      // 清單變空
      final list =
          await call('GET', '/me/groups/$gid/messages', token: ownerToken);
      expect(list.statusCode, 200);
      expect((await json(list))['messages'], isEmpty);
    });
  });
}
