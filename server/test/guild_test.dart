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
    dir = Directory.systemTemp.createTempSync('mj_guild_test');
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

  const gid = '22222222-2222-4222-8222-222222222222';
  const pid = '33333333-3333-4333-8333-333333333333';
  final jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9];

  var _n = 0;
  Future<(String, String, String, String)> guildFriends() async {
    _n += 1;
    final (to, oid) = await register('gowner$_n');
    final (tb, bid) = await register('gbuddy$_n');
    final fr = await call('POST', '/friends/request',
        body: {'username': 'gbuddy$_n'}, token: to);
    expect(fr.statusCode, 200, reason: await fr.readAsString());
    final fa = await call('POST', '/friends/accept',
        body: {'userId': oid}, token: tb);
    expect(fa.statusCode, 200, reason: await fa.readAsString());
    await call('PUT', '/me/groups/$gid', body: {
      'name': '牌友公會',
      'memberIds': [bid],
      'updatedAt': 1000,
    }, token: to);
    return (to, oid, tb, bid);
  }

  group('guild 互見／我的圈子', () {
    test('成員 list 見到圈子同 roster；外人唔見', () async {
      final (to, oid, tb, bid) = await guildFriends();
      final (tx, _) = await register('stranger${_n}');

      final ownerList = await json(await call('GET', '/me/groups', token: to));
      expect((ownerList['groups'] as List).length, 1);
      final og = (ownerList['groups'] as List).first as Map;
      expect(og['iAmOwner'], isTrue);
      expect((og['memberIds'] as List), containsAll([oid, bid]));
      expect((og['members'] as List).length, 2);

      final buddyList = await json(await call('GET', '/me/groups', token: tb));
      expect((buddyList['groups'] as List).length, 1);
      final bg = (buddyList['groups'] as List).first as Map;
      expect(bg['iAmOwner'], isFalse);
      expect(bg['name'], '牌友公會');
      expect((bg['memberIds'] as List), containsAll([oid, bid]));

      final outList = await json(await call('GET', '/me/groups', token: tx));
      expect(outList['groups'], isEmpty);

      // 成員可睇圖示
      expect(
          (await call('POST', '/me/groups/$gid/icon', bytes: jpeg, token: to))
              .statusCode,
          200);
      expect(
          (await call('GET', '/me/groups/$gid/icon', token: tb)).statusCode,
          200);
      expect(
          (await call('GET', '/me/groups/$gid/icon', token: tx)).statusCode,
          403);
    });
  });

  group('guild 聊天室', () {
    test('只有成員可讀寫', () async {
      final (to, oid, tb, bid) = await guildFriends();
      final (tx, _) = await register('chatoutx');

      expect(
          (await call('POST', '/me/groups/$gid/messages',
                  body: {'body': '今晚開枱'}, token: tb))
              .statusCode,
          200);
      final list = await json(
          await call('GET', '/me/groups/$gid/messages', token: to));
      expect((list['messages'] as List).length, 1);
      expect((list['messages'] as List).first['body'], '今晚開枱');

      expect(
          (await call('GET', '/me/groups/$gid/messages', token: tx)).statusCode,
          403);
      expect(
          (await call('POST', '/me/groups/$gid/messages',
                  body: {'body': 'hack'}, token: tx))
              .statusCode,
          403);
    });
  });

  group('guild 共享快捷玩法', () {
    test('成員可加／睇；外人唔得', () async {
      final (to, oid, tb, bid) = await guildFriends();
      final (tx, _) = await register('presetoutx');
      final rules = jsonEncode({
        'name': '公會跑馬',
        'mode': 'paoma',
      });
      final put = await call('PUT', '/me/groups/$gid/presets/$pid', body: {
        'name': '公會20',
        'rulesJson': rules,
        'updatedAt': 2000,
      }, token: tb);
      expect(put.statusCode, 200);

      final buddy = await json(
          await call('GET', '/me/groups/$gid/presets', token: tb));
      expect((buddy['presets'] as List).length, 1);
      expect((buddy['presets'] as List).first['name'], '公會20');

      final owner = await json(
          await call('GET', '/me/groups/$gid/presets', token: to));
      expect((owner['presets'] as List).length, 1);

      expect(
          (await call('GET', '/me/groups/$gid/presets', token: tx)).statusCode,
          403);
    });
  });

  group('guild 統計', () {
    test('總場數同成員輸贏；外人 403', () async {
      final (to, oid, tb, bid) = await guildFriends();
      final (tx, _) = await register('statsoutx');

      final sid = '44444444-4444-4444-8444-444444444444';
      final put = await call('PUT', '/sessions/$sid', body: {
        'title': '公會局',
        'groupName': '牌友公會',
        'groupId': gid,
        'startedAt': 1000,
        'settledAt': 2000,
        'players': [
          {'key': 'a', 'name': 'Owner', 'userId': oid, 'net': 30},
          {'key': 'b', 'name': 'Buddy', 'userId': bid, 'net': -10},
          {'key': 'c', 'name': 'X', 'net': -10},
          {'key': 'd', 'name': 'Y', 'net': -10},
        ],
        'transfers': [
          {'from': 'b', 'to': 'a', 'amount': 10},
          {'from': 'c', 'to': 'a', 'amount': 10},
          {'from': 'd', 'to': 'a', 'amount': 10},
        ],
      }, token: to);
      expect(put.statusCode, 200, reason: await put.readAsString());

      final stats =
          await json(await call('GET', '/me/groups/$gid/stats', token: tb));
      expect(stats['games'], 1);
      final members = (stats['members'] as List).cast<Map>();
      final ownerRow = members.firstWhere((m) => m['id'] == oid);
      final buddyRow = members.firstWhere((m) => m['id'] == bid);
      expect(ownerRow['net'], 30);
      expect(ownerRow['games'], 1);
      expect(buddyRow['net'], -10);

      expect(
          (await call('GET', '/me/groups/$gid/stats', token: tx)).statusCode,
          403);
    });

    test('按年及按月（每年每月）正確分組累計', () async {
      final (to, oid, tb, bid) = await guildFriends();

      Future<void> putGame(
        String sid,
        DateTime hktTime,
        int ownerNet,
        int buddyNet,
      ) async {
        // hktTime 當作 UTC+8 本地時間轉回 UTC 毫秒
        final ms = hktTime
            .subtract(const Duration(hours: 8))
            .millisecondsSinceEpoch;
        final put = await call('PUT', '/sessions/$sid', body: {
          'title': '公會局-$sid',
          'groupName': '牌友公會',
          'groupId': gid,
          'startedAt': ms,
          'settledAt': ms + 3600000,
          'players': [
            {'key': 'a', 'name': 'Owner', 'userId': oid, 'net': ownerNet},
            {'key': 'b', 'name': 'Buddy', 'userId': bid, 'net': buddyNet},
            {
              'key': 'c',
              'name': 'X',
              'net': -(ownerNet + buddyNet),
            },
            {'key': 'd', 'name': 'Y', 'net': 0},
          ],
          'transfers': const [],
        }, token: to);
        expect(put.statusCode, 200, reason: await put.readAsString());
      }

      // 2025-11（1 場）
      await putGame(
        '44444444-4444-4444-8444-444444444401',
        DateTime.utc(2025, 11, 20, 21, 0),
        100,
        -40,
      );
      // 2026-01（2 場）
      await putGame(
        '44444444-4444-4444-8444-444444444402',
        DateTime.utc(2026, 1, 5, 22, 0),
        -50,
        80,
      );
      await putGame(
        '44444444-4444-4444-8444-444444444403',
        DateTime.utc(2026, 1, 18, 20, 0),
        30,
        -10,
      );
      // 2026-03（1 場）
      await putGame(
        '44444444-4444-4444-8444-444444444404',
        DateTime.utc(2026, 3, 1, 0, 30), // HKT 3月1日凌晨（UTC 仲係 2月28日）
        20,
        -20,
      );

      final stats = await json(
        await call('GET', '/me/groups/$gid/stats?tzOffset=480', token: tb),
      );
      expect(stats['games'], 4);

      final byYear = (stats['byYear'] as List).cast<Map>();
      expect(byYear.map((y) => y['year']), [2026, 2025]);
      expect(byYear[0]['games'], 3);
      final y2026Members = (byYear[0]['members'] as List).cast<Map>();
      expect(
        y2026Members.firstWhere((m) => m['id'] == oid)['net'],
        0, // -50 + 30 + 20
      );
      expect(
        y2026Members.firstWhere((m) => m['id'] == bid)['net'],
        50, // 80 - 10 - 20
      );
      expect(byYear[1]['games'], 1);
      final y2025Members = (byYear[1]['members'] as List).cast<Map>();
      expect(y2025Members.firstWhere((m) => m['id'] == oid)['net'], 100);

      final byMonth = (stats['byMonth'] as List).cast<Map>();
      expect(byMonth.map((m) => m['key']), ['2026-03', '2026-01', '2025-11']);
      expect(byMonth[0]['games'], 1);
      expect(byMonth[1]['games'], 2);
      final janMembers = (byMonth[1]['members'] as List).cast<Map>();
      expect(janMembers.firstWhere((m) => m['id'] == oid)['net'], -20);
      expect(janMembers.firstWhere((m) => m['id'] == bid)['net'], 70);

      // 驗證未連結本機玩家（X、Y）亦包含喺統計內，令總和保持零和
      int sumNets(List<Map> rows) =>
          rows.fold<int>(0, (acc, r) => acc + (r['net'] as num).toInt());
      final allMembers = (stats['members'] as List).cast<Map>();
      final localX = allMembers.firstWhere((m) => m['displayName'] == 'X');
      expect(localX['isLocal'], isTrue);
      expect(sumNets(allMembers), 0);
      for (final y in byYear) {
        expect(sumNets((y['members'] as List).cast<Map>()), 0);
      }
      for (final m in byMonth) {
        expect(sumNets((m['members'] as List).cast<Map>()), 0);
      }
    });
  });
}
