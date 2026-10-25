import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

void main() {
  // 全部測試共用：codeFor 攞最近嘅碼
  final mail = CapturingMailer();
  late Directory dir;
  late Handler handler;
  late Database db;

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

  Future<void> befriend(
      (String, String) a, String bName, (String, String) b) async {
    await call('POST', '/friends/request',
        body: {'username': bName}, token: a.$1);
    await call('POST', '/friends/accept', body: {'userId': a.$2}, token: b.$1);
  }

  Map<String, dynamic> upload(List<String?> userIds,
          {bool live = false, Object? game}) =>
      {
        'title': '週五局',
        'startedAt': DateTime.now().millisecondsSinceEpoch,
        if (!live) 'settledAt': DateTime.now().millisecondsSinceEpoch,
        if (live) 'live': true,
        'mode': 'hongKong',
        'players': [
          for (var i = 0; i < 4; i++)
            {
              'key': 'p$i',
              'name': ['阿明', '阿強', '阿美', '阿芬'][i],
              'userId': i < userIds.length ? userIds[i] : null,
              'net': [30, -10, -10, -10][i],
              'hu': i == 0 ? 1 : 0,
              'zimo': 0,
              'chong': i == 1 ? 1 : 0,
            },
        ],
        'transfers': [],
        if (game != null) 'game': game,
      };

  final game = {
    'v': 1,
    'id': 'G1',
    'title': '週五局',
    'rules': {},
    'status': 'playing',
    'startedAt': 0,
    'players': [],
    'hands': [
      {
        'i': 1,
        't': 'discard',
        'w': ['p0'],
        'd': 'p1',
        'f': 3,
        'x': []
      },
    ],
    'swaps': [],
    'extras': [],
  };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_live_test');
    db = openServerDb('${dir.path}/s.sqlite');
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/av',
            requirePremium: false)
        .handler;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('參與者即時睇', () {
    test('只有有份嘅人睇到逐鋪；陌生人 404；完場後唔再係 live、清單只有一次', () async {
      final host = await register('host');
      final amy = await register('amy');
      final eve = await register('eve');
      await befriend(host, 'amy', amy);

      final put = await call('PUT', '/sessions/G1',
          body: upload([host.$2, amy.$2], live: true, game: game),
          token: host.$1);
      expect(put.statusCode, 200);

      final list =
          await json(await call('GET', '/me/live-sessions', token: amy.$1));
      expect((list['sessions'] as List).single['id'], 'G1');
      expect((list['sessions'] as List).single.containsKey('game'), isFalse,
          reason: '清單唔帶逐鋪');

      final one = await json(await call('GET', '/sessions/G1', token: amy.$1));
      expect(one['live'], isTrue);
      expect(one['ownerName'], 'host');
      expect((one['game'] as Map)['hands'], hasLength(1));

      expect(
          (await call('GET', '/sessions/G1', token: eve.$1)).statusCode, 404);
      expect((await call('GET', '/sessions/G1')).statusCode, 401);

      // 完場：同一個 id 重 PUT（冪等）
      await call('PUT', '/sessions/G1',
          body: upload([host.$2, amy.$2], game: game), token: host.$1);
      final after =
          await json(await call('GET', '/me/live-sessions', token: amy.$1));
      expect(after['sessions'], isEmpty);
      final hist = await json(await call('GET', '/me/sessions', token: amy.$1));
      expect((hist['sessions'] as List).where((s) => s['id'] == 'G1'),
          hasLength(1));
      final settled =
          await json(await call('GET', '/sessions/G1', token: amy.$1));
      expect(settled['live'], isFalse);
    });

    test('逐鋪資料格式唔啱就拒絕', () async {
      final host = await register('host');
      final r = await call('PUT', '/sessions/G2',
          body: upload([host.$2], game: {'v': 9}), token: host.$1);
      expect(r.statusCode, 400);
    });

    test('要 Premium', () async {
      handler = Api(db,
              mailer: mail,
              limits: AbuseLimits.relaxed,
              passwordHasher: Argon2idHasher.fastForTests,
              avatarDir: '${dir.path}/av')
          .handler;
      final amy = await register('amy2');
      final r = await call('GET', '/sessions/G1', token: amy.$1);
      expect(r.statusCode, 402);
    });
  });

  group('刪除帳號', () {
    test('刪登入、連結、好友、推介、封鎖、權益；共同牌局變返普通名', () async {
      final alice = await register('alice');
      final bob = await register('bobby');
      final carl = await register('carl');
      await befriend(alice, 'bobby', bob);
      await call('POST', '/friends/request',
          body: {'username': 'carl'}, token: alice.$1); // 未回覆嘅邀請
      await call('POST', '/friends/suggestions/${carl.$2}/dismiss',
          token: bob.$1);
      await call('POST', '/users/${carl.$2}/block', token: alice.$1);
      db.execute(
        'INSERT INTO identities (provider, provider_sub, user_id, email, linked_at) '
        "VALUES ('google', 'g-alice', ?, 'a@x.com', 0)",
        [alice.$2],
      );
      db.execute(
        'INSERT INTO entitlements (user_id, platform, product_id, '
        'original_transaction_id, expires_at, status, created_at, updated_at) '
        "VALUES (?, 'google', 'premium_monthly', 'tok', ?, 'active', 0, 0)",
        [
          alice.$2,
          DateTime.now().add(const Duration(days: 9)).millisecondsSinceEpoch
        ],
      );
      // 共同牌局（alice 開）+ alice 自己一個人嘅牌局
      await call('PUT', '/sessions/S1',
          body: upload([alice.$2, bob.$2], game: game), token: alice.$1);
      await call('PUT', '/sessions/S2',
          body: upload([alice.$2]), token: alice.$1);
      // bob 開、有 alice
      await call('PUT', '/sessions/S3',
          body: upload([bob.$2, alice.$2]), token: bob.$1);

      final del = await call('DELETE', '/me', token: alice.$1);
      expect(del.statusCode, 200);
      expect((await json(del))['manageSubscriptionInStore'], isTrue);

      expect((await call('GET', '/me', token: alice.$1)).statusCode, 401);
      final login = await call('POST', '/login',
          body: {'username': 'alice', 'password': 'pass1234'});
      expect(login.statusCode, 401);
      final gone = db.select(
          'SELECT deleted_at, display_name, email FROM users WHERE id = ?',
          [alice.$2]).single;
      expect(gone['deleted_at'], isNotNull);
      expect(gone['display_name'], '已刪除用戶');
      expect(gone['email'], isNull);
      for (final t in ['tokens', 'identities', 'entitlements']) {
        expect(db.select('SELECT 1 FROM $t WHERE user_id = ?', [alice.$2]),
            isEmpty,
            reason: t);
      }
      expect(
          db.select(
              "SELECT 1 FROM friends WHERE (user_id = ?1 OR friend_id = ?1) "
              "AND status = 'accepted'",
              [alice.$2]),
          isEmpty);
      expect(
          db.select('SELECT 1 FROM user_blocks WHERE user_id = ?', [alice.$2]),
          isEmpty);
      final f = await json(await call('GET', '/friends', token: bob.$1));
      expect(f['friends'], isEmpty);

      final hist = await json(await call('GET', '/me/sessions', token: bob.$1));
      final ids = [for (final s in hist['sessions'] as List) s['id']];
      expect(ids, unorderedEquals(['S1', 'S3']));
      for (final s in hist['sessions'] as List) {
        final p0 = (s['players'] as List)
            .firstWhere((p) => p['name'] == (s['id'] == 'S1' ? '阿明' : '阿強'));
        expect(p0['userId'], isNull, reason: '變返普通名');
      }
      expect(db.select("SELECT 1 FROM game_sessions WHERE id = 'S2'"), isEmpty,
          reason: '冇其他參與者嘅牌局刪埋');
      final s1 = await json(await call('GET', '/sessions/S1', token: bob.$1));
      expect(s1['ownerName'], anyOf('已刪除用戶', '已刪除帳號'));
      // 用戶名可以再用
      expect(
          (await call('POST', '/register', body: {
            'username': 'alice',
            'password': 'pass1234',
            'email': 'alice2@example.com'
          }))
              .statusCode,
          200);
    });
  });
}
