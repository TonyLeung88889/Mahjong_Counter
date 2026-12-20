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
  // 全部測試共用：codeFor 攞最近嘅碼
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
        headers: {if (token != null) 'authorization': 'Bearer $token'},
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
    dir = Directory.systemTemp.createTempSync('mj_server_test');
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

  group('頭像', () {
    test('要登入', () async {
      expect((await call('POST', '/me/avatar', bytes: jpeg)).statusCode, 401);
      expect((await call('GET', '/users/x/avatar')).statusCode, 401);
    });

    test('上傳 JPEG，再攞返係 image/jpeg', () async {
      final (token, id) = await register('alice');
      final up = await call('POST', '/me/avatar', bytes: jpeg, token: token);
      expect(up.statusCode, 200);
      expect((await json(up))['avatarVersion'], isA<int>());
      expect(File('${dir.path}/avatars/$id.jpg').existsSync(), isTrue);

      final get = await call('GET', '/users/$id/avatar', token: token);
      expect(get.statusCode, 200);
      expect(get.headers['content-type'], 'image/jpeg');
      expect(get.headers['access-control-allow-origin'], '*');
      final got = await get.read().expand((c) => c).toList();
      expect(got, jpeg);

      final del = await call('DELETE', '/me/avatar', token: token);
      expect((await json(del))['avatarVersion'], isNull);
      expect(
        (await call('GET', '/users/$id/avatar', token: token)).statusCode,
        404,
      );
    });

    test('唔係圖片回 415，太大回 413', () async {
      final (token, _) = await register('bob');
      final bad = await call(
        'POST',
        '/me/avatar',
        bytes: utf8.encode('<svg/>'),
        token: token,
      );
      expect(bad.statusCode, 415);
      final big = await call(
        'POST',
        '/me/avatar',
        bytes: [...jpeg, ...List.filled(maxAvatarBytes, 0)],
        token: token,
      );
      expect(big.statusCode, 413);
    });

    test('奇怪 id 唔會掂到檔案系統', () async {
      final (token, _) = await register('carol');
      final r = await call('GET', '/users/..%2F..%2Fetc/avatar', token: token);
      expect(r.statusCode, anyOf(400, 404));
    });
  });

  group('牌局同步同對戰', () {
    Map<String, dynamic> session(String me, String friend) => {
          'title': '週五局',
          'groupName': '大學同學',
          'startedAt': DateTime(2026, 10, 2, 20).millisecondsSinceEpoch,
          'settledAt': DateTime(2026, 10, 2, 23).millisecondsSinceEpoch,
          'players': [
            {'key': 'p1', 'name': '我', 'userId': me, 'net': 120},
            {'key': 'p2', 'name': '阿明', 'userId': friend, 'net': -80},
            {'key': 'p3', 'name': '阿強', 'net': -40},
            {'key': 'p4', 'name': '阿美', 'net': 0},
          ],
          'transfers': [
            {'from': 'p2', 'to': 'p1', 'amount': 80},
            {'from': 'p3', 'to': 'p1', 'amount': 40},
          ],
        };

    test('進行中（live）自動備份：唔列出、唔計對戰；完場後重 PUT 先計', () async {
      final (t1, u1) = await register('live_a');
      final (t2, u2) = await register('live_b');
      await call('POST', '/friends/request',
          body: {'username': 'live_b'}, token: t1);
      await call('POST', '/friends/accept', body: {'userId': u1}, token: t2);
      final live = {...session(u1, u2), 'live': true};
      for (var i = 0; i < 2; i++) {
        // 重試同一個 id：覆蓋，唔會重複
        final r = await call('PUT', '/sessions/L1', body: live, token: t1);
        expect(r.statusCode, 200);
      }
      var mine = await json(await call('GET', '/me/sessions', token: t1));
      expect(mine['sessions'], isEmpty);
      var h2h = await json(
        await call('GET', '/users/$u2/head-to-head', token: t1),
      );
      expect((h2h['summary'] as Map)['games'], 0);

      await call('PUT', '/sessions/L1', body: session(u1, u2), token: t1);
      await call('PUT', '/sessions/L1', body: session(u1, u2), token: t1);
      mine = await json(await call('GET', '/me/sessions', token: t1));
      expect((mine['sessions'] as List).single['id'], 'L1');
      expect((mine['sessions'] as List).single.containsKey('live'), isFalse);
      h2h = await json(
        await call('GET', '/users/$u2/head-to-head', token: t1),
      );
      expect((h2h['summary'] as Map)['games'], 1);
    });

    test('好友先可以標記；對戰總數由轉帳計', () async {
      final (t1, u1) = await register('me_user');
      final (t2, u2) = await register('ming');

      // 未係好友：唔可以標記
      var r =
          await call('PUT', '/sessions/s1', body: session(u1, u2), token: t1);
      expect(r.statusCode, 403);

      await call('POST', '/friends/request',
          body: {'username': 'ming'}, token: t1);
      await call('POST', '/friends/accept', body: {'userId': u1}, token: t2);

      r = await call('PUT', '/sessions/s1', body: session(u1, u2), token: t1);
      expect(r.statusCode, 200);

      // 第二個人唔可以覆蓋
      r = await call('PUT', '/sessions/s1', body: session(u2, u1), token: t2);
      expect(r.statusCode, 409);

      final mine = await json(await call('GET', '/me/sessions', token: t1));
      expect((mine['sessions'] as List).length, 1);
      // 對方都睇到
      final theirs = await json(await call('GET', '/me/sessions', token: t2));
      expect((theirs['sessions'] as List).single['title'], '週五局');

      final h2h = await json(
        await call('GET', '/users/$u2/head-to-head', token: t1),
      );
      expect(h2h['summary'], {
        'games': 1,
        'net': 80,
        'myNet': 120,
        'theirNet': -80,
      });
      final back = await json(
        await call('GET', '/users/$u1/head-to-head', token: t2),
      );
      expect((back['summary'] as Map)['net'], -80);
    });

    test('唔係好友睇唔到對戰', () async {
      final (t1, _) = await register('solo');
      final (_, u2) = await register('stranger');
      final r = await call('GET', '/users/$u2/head-to-head', token: t1);
      expect(r.statusCode, 403);
    });

    test('淨額唔歸零就拒絕', () {
      final body = session('a', 'b');
      (body['players'] as List)[0]['net'] = 999;
      expect(parseSessionUpload(body).error, contains('等於 0'));
    });

    test('轉帳指去唔存在嘅玩家就拒絕', () {
      final body = session('a', 'b');
      (body['transfers'] as List).add({'from': 'p9', 'to': 'p1', 'amount': 1});
      expect(parseSessionUpload(body).error, isNotNull);
    });

    Map<String, dynamic> swapped(String me, String friend, String sub) => {
          ...session(me, friend),
          'players': [
            {'key': 'p1', 'name': '我', 'userId': me, 'net': 120},
            {'key': 'p2', 'name': '阿明', 'userId': friend, 'net': -50},
            {'key': 'p3', 'name': '阿強', 'net': -40},
            {'key': 'p4', 'name': '阿美', 'net': 0},
            {'key': 'p5', 'name': 'Tony', 'userId': sub, 'net': -30},
          ],
          'transfers': [
            {'from': 'p2', 'to': 'p1', 'amount': 50},
            {'from': 'p3', 'to': 'p1', 'amount': 40},
            {'from': 'p5', 'to': 'p1', 'amount': 30},
          ],
          'swaps': [
            {'afterHand': 6, 'seat': 1, 'out': 'p2', 'in': 'p5'},
          ],
        };

    test('換人：五個參與者都入紀錄，入替好友睇到', () async {
      final (t1, u1) = await register('host5');
      final (t2, u2) = await register('ming5');
      final (t3, u3) = await register('tony5');
      for (final (t, u, name) in [(t2, u1, 'ming5'), (t3, u1, 'tony5')]) {
        await call('POST', '/friends/request',
            body: {'username': name}, token: t1);
        await call('POST', '/friends/accept', body: {'userId': u}, token: t);
      }
      final r = await call('PUT', '/sessions/s5',
          body: swapped(u1, u2, u3), token: t1);
      expect(r.statusCode, 200);
      final tony = await json(await call('GET', '/me/sessions', token: t3));
      final s = (tony['sessions'] as List).single as Map;
      expect((s['players'] as List).length, 5);
      expect((s['swaps'] as List).single['in'], 'p5');
      final h2h =
          await json(await call('GET', '/users/$u3/head-to-head', token: t1));
      expect((h2h['summary'] as Map)['net'], 30);
    });

    test('換人：唔係好友嘅入替帳號唔可以標記', () async {
      final (t1, u1) = await register('host6');
      final (t2, u2) = await register('ming6');
      final (_, u3) = await register('stranger6');
      await call('POST', '/friends/request',
          body: {'username': 'ming6'}, token: t1);
      await call('POST', '/friends/accept', body: {'userId': u1}, token: t2);
      final r = await call('PUT', '/sessions/s6',
          body: swapped(u1, u2, u3), token: t1);
      expect(r.statusCode, 403);
    });

    test('換人：五人淨額唔歸零／冇換人紀錄就拒絕', () {
      final bad = swapped('a', 'b', 'c');
      (bad['players'] as List)[4]['net'] = -31;
      expect(parseSessionUpload(bad).error, contains('等於 0'));
      final noSwap = swapped('a', 'b', 'c')..remove('swaps');
      expect(parseSessionUpload(noSwap).error, contains('換人'));
      final ghost = swapped('a', 'b', 'c');
      (ghost['swaps'] as List)[0]['in'] = 'p9';
      expect(parseSessionUpload(ghost).error, isNotNull);
    });
  });

  group('長期登入', () {
    late DateTime now;
    late Handler h;
    Future<Response> req(String method, String path,
            {Object? body, String? token}) =>
        Future.value(h(Request(
          method,
          Uri.parse('http://localhost$path'),
          body: body == null ? null : jsonEncode(body),
          headers: {if (token != null) 'authorization': 'Bearer $token'},
        )));

    setUp(() {
      now = DateTime(2026, 1, 1);
      final db = openServerDb('${dir.path}/ttl.sqlite');
      h = Api(db,
              mailer: mail,
              limits: AbuseLimits.relaxed,
              passwordHasher: Argon2idHasher.fastForTests,
              avatarDir: '${dir.path}/av2',
              clock: () => now,
              requirePremium: false)
          .handler;
    });

    Future<String> reg() async {
      final r = await req('POST', '/register', body: {
        'username': 'ttl_user',
        'password': 'pass1234',
        'email': 'ttl_user@example.com',
        'displayName': 'T',
      });
      final j = await json(r);
      expect(j['ttlDays'], 90);
      return j['token'] as String;
    }

    test('有用就順延：每 80 日用一次，一年後仍然登入緊', () async {
      final t = await reg();
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(days: 80));
        expect((await req('GET', '/me', token: t)).statusCode, 200);
      }
    });

    test('超過 90 日冇用先過期（401），token 被刪', () async {
      final t = await reg();
      now = now.add(const Duration(days: 91));
      expect((await req('GET', '/me', token: t)).statusCode, 401);
      now = now.subtract(const Duration(days: 10));
      expect((await req('GET', '/me', token: t)).statusCode, 401);
    });

    test('refresh 換新 token，舊嗰條作廢', () async {
      final t = await reg();
      final r = await req('POST', '/auth/refresh', token: t);
      expect(r.statusCode, 200);
      final nt = (await json(r))['token'] as String;
      expect(nt, isNot(t));
      expect((await req('GET', '/me', token: nt)).statusCode, 200);
      expect((await req('GET', '/me', token: t)).statusCode, 401);
      expect((await req('POST', '/auth/refresh', token: t)).statusCode, 401);
    });

    test('logout 作廢 token', () async {
      final t = await reg();
      expect((await req('POST', '/logout', token: t)).statusCode, 200);
      expect((await req('GET', '/me', token: t)).statusCode, 401);
    });
  });

  group('加好友 + 你可能認識', () {
    late Map<String, (String, String)> u; // 名 → (token, id)

    Future<void> befriend(String x, String y) async {
      await call('POST', '/friends/request',
          body: {'username': y}, token: u[x]!.$1);
      await call('POST', '/friends/accept',
          body: {'userId': u[x]!.$2}, token: u[y]!.$1);
    }

    Map<String, dynamic> game(List<String> who, {bool live = false}) => {
          'title': '週五局',
          'groupName': '大學同學',
          'startedAt': DateTime.now()
              .subtract(const Duration(days: 3))
              .millisecondsSinceEpoch,
          if (live) 'live': true,
          'players': [
            for (final w in who)
              {'key': w, 'name': w, 'userId': u[w]!.$2, 'net': 0},
          ],
          'transfers': [],
        };

    Future<List<Map<String, dynamic>>> suggestions(String who) async {
      final r = await call('GET', '/friends/suggestions', token: u[who]!.$1);
      expect(r.statusCode, 200);
      return ((await json(r))['suggestions'] as List)
          .cast<Map<String, dynamic>>();
    }

    Future<List<Map<String, dynamic>>> search(String who, String q) async {
      final r = await call('GET', '/users?q=${Uri.encodeQueryComponent(q)}',
          token: u[who]!.$1);
      return ((await json(r))['users'] as List).cast<Map<String, dynamic>>();
    }

    setUp(() async {
      u = {};
      for (final n in [
        'meg',
        'amy',
        'ben',
        'cat',
        'dan',
        'eve',
        'fay',
        'gus',
        'hal',
        'xia',
        'stranger',
      ]) {
        u[n] = await register(n);
      }
      await befriend('meg', 'amy');
      await befriend('meg', 'ben');
      // cat：同 amy、ben 都係好友 → 2 位共同好友
      await befriend('amy', 'cat');
      await befriend('ben', 'cat');
      // dan：amy 嘅好友，amy 上傳咗兩場有 me + dan
      await befriend('amy', 'dan');
      await call('PUT', '/sessions/g1',
          body: game(['amy', 'meg', 'dan']), token: u['amy']!.$1);
      await call('PUT', '/sessions/g2',
          body: game(['amy', 'meg', 'dan']), token: u['amy']!.$1);
      // xia：amy 好友；只係喺進行中（live）嘅場一齊 → 唔計一齊打過
      await befriend('amy', 'xia');
      await call('PUT', '/sessions/g3',
          body: game(['amy', 'meg', 'xia'], live: true), token: u['amy']!.$1);
      // eve（之後撳 ✕）、fay（封鎖）、gus（我送咗申請）、hal（佢送咗申請俾我）
      for (final n in ['eve', 'fay', 'gus', 'hal']) {
        await befriend('amy', n);
      }
      await call('POST', '/friends/request',
          body: {'username': 'gus'}, token: u['meg']!.$1);
      await call('POST', '/friends/request',
          body: {'username': 'meg'}, token: u['hal']!.$1);
      await call('POST', '/users/${u['fay']!.$2}/block', token: u['meg']!.$1);
    });

    test('排序：一齊打過 + 最近 > 共同好友；排除好友／待確認／封鎖', () async {
      var list = await suggestions('meg');
      final names = [for (final s in list) s['username']];
      expect(names.take(2), ['dan', 'cat']);
      expect(names, containsAll(['eve', 'xia']));
      for (final bad in [
        'meg',
        'amy',
        'ben',
        'fay',
        'gus',
        'hal',
        'stranger'
      ]) {
        expect(names, isNot(contains(bad)), reason: bad);
      }
      final dan = list.first;
      expect(dan['coPlays'], 2);
      expect(dan['mutualFriends'], 1);
      expect(dan['groupName'], '大學同學');
      expect(list[1]['mutualFriends'], 2);
      final xia = list.firstWhere((s) => s['username'] == 'xia');
      expect(xia['coPlays'], 0, reason: '進行中嘅場唔計');
      // 非好友唔俾收款資料
      expect(dan.containsKey('payme'), isFalse);

      // ✕ 之後唔再出現
      final r = await call(
          'POST', '/friends/suggestions/${u['eve']!.$2}/dismiss',
          token: u['meg']!.$1);
      expect(r.statusCode, 200);
      list = await suggestions('meg');
      expect([for (final s in list) s['username']], isNot(contains('eve')));

      // 被封鎖嗰邊都見唔到我
      final fays = await suggestions('fay');
      expect([for (final s in fays) s['username']], isNot(contains('meg')));

      // limit
      expect(
        ((await json(await call('GET', '/friends/suggestions?limit=1',
                token: u['meg']!.$1)))['suggestions'] as List)
            .length,
        1,
      );
      expect((await call('GET', '/friends/suggestions')).statusCode, 401);
    });

    test('搜尋私隱：部分名只搵到有關係嘅人；完整用戶名先搵到陌生人', () async {
      // 少過 3 個字唔回任何用戶（防單字枚舉）
      expect(await search('meg', 'ca'), isEmpty);
      var found = await search('meg', 'cat');
      expect([for (final f in found) f['username']], ['cat']);
      expect(found.single['relation'], 'none');
      expect(await search('meg', 'strang'), isEmpty);
      found = await search('meg', 'Stranger');
      expect(found.single['username'], 'stranger');
      expect(found.single.containsKey('payme'), isFalse);
      // 封鎖咗：完整用戶名都搵唔到，亦唔可以申請
      expect(await search('meg', 'fay'), isEmpty);
      expect(await search('fay', 'meg'), isEmpty);
      final r = await call('POST', '/friends/request',
          body: {'username': 'meg'}, token: u['fay']!.$1);
      expect(r.statusCode, 404);
      // 關係狀態
      Future<String> rel(String q) async =>
          (await search('meg', q)).single['relation'] as String;
      expect(await rel('amy'), 'friend');
      expect(await rel('gus'), 'outgoing');
      expect(await rel('hal'), 'incoming');
      // 特殊字元唔會變萬用字元
      expect(await search('meg', '%'), isEmpty);
      expect(await search('meg', '_'), isEmpty);
    });

    test('對方已申請，我再申請 = 即刻成為好友；可以取消申請', () async {
      final r = await call('POST', '/friends/request',
          body: {'username': 'hal'}, token: u['meg']!.$1);
      expect((await json(r))['relation'], 'friend');
      final lists =
          await json(await call('GET', '/friends', token: u['meg']!.$1));
      expect([for (final f in lists['friends'] as List) f['username']],
          contains('hal'));
      expect(lists['incoming'], isEmpty);

      await call('POST', '/friends/cancel',
          body: {'userId': u['gus']!.$2}, token: u['meg']!.$1);
      expect((await search('meg', 'gus')).single['relation'], 'none');
      final gus =
          await json(await call('GET', '/friends', token: u['gus']!.$1));
      expect(gus['incoming'], isEmpty);
    });
  });

  group('玩法篩選 + 每人次數 + 進行中唯讀', () {
    var now = DateTime(2026, 10, 21, 20);
    late Map<String, (String, String)> u;

    Map<String, dynamic> game(List<String> who, String mode,
            {bool live = false, int hu = 1}) =>
        {
          'title': mode == 'paoma' ? '跑馬仔局' : '港麻局',
          'startedAt': now.millisecondsSinceEpoch,
          'mode': mode,
          if (live) 'live': true,
          'players': [
            for (final (i, w) in who.indexed)
              {
                'key': w,
                'name': w,
                'userId': u[w]!.$2,
                'net': i == 0 ? 30 : (i == 1 ? -30 : 0),
                'hu': i == 0 ? hu : 0,
                'zimo': 0,
                'chong': i == 1 ? 1 : 0,
              },
          ],
          'transfers': [],
        };

    setUp(() async {
      now = DateTime(2026, 10, 21, 20);
      final db = openServerDb('${dir.path}/mode.sqlite');
      handler = Api(db,
              mailer: mail,
              limits: AbuseLimits.relaxed,
              passwordHasher: Argon2idHasher.fastForTests,
              avatarDir: '${dir.path}/av',
              clock: () => now,
              requirePremium: false)
          .handler;
      u = {};
      for (final n in ['host', 'pal', 'other']) {
        u[n] = await register(n);
      }
      await call('POST', '/friends/request',
          body: {'username': 'pal'}, token: u['host']!.$1);
      await call('POST', '/friends/accept',
          body: {'userId': u['host']!.$2}, token: u['pal']!.$1);
    });

    test('?mode= 篩 /me/sessions 同 head-to-head；次數保留', () async {
      await call('PUT', '/sessions/hk1',
          body: game(['host', 'pal'], 'hongKong'), token: u['host']!.$1);
      await call('PUT', '/sessions/pm1',
          body: game(['host', 'pal'], 'paoma', hu: 3), token: u['host']!.$1);
      Future<List> list(String q) async =>
          (await json(await call('GET', '/me/sessions$q',
              token: u['pal']!.$1)))['sessions'] as List;
      expect((await list('')).length, 2);
      expect([for (final s in await list('?mode=paoma')) s['id']], ['pm1']);
      expect([for (final s in await list('?mode=hongKong')) s['id']], ['hk1']);
      expect((await list('?mode=bogus')).length, 2, reason: '唔識嘅值當全部');
      final pm = (await list('?mode=paoma')).single as Map;
      final hostRow = (pm['players'] as List).first as Map;
      expect([hostRow['hu'], hostRow['zimo'], hostRow['chong']], [3, 0, 0]);

      final h2h = await json(await call(
          'GET', '/users/${u['pal']!.$2}/head-to-head?mode=hongKong',
          token: u['host']!.$1));
      expect((h2h['summary'] as Map)['games'], 1);
    });

    test('次數唔啱格式就拒絕', () async {
      final bad = game(['host', 'pal'], 'hongKong');
      ((bad['players'] as List).first as Map)['hu'] = -1;
      final r =
          await call('PUT', '/sessions/bad', body: bad, token: u['host']!.$1);
      expect(r.statusCode, 400);
    });

    test('進行中：只有有份嘅參與者睇到（枱主自己同陌生人睇唔到），過時唔列', () async {
      await call('PUT', '/sessions/L1',
          body: game(['host', 'pal'], 'hongKong', live: true),
          token: u['host']!.$1);
      Future<List> live(String who) async =>
          (await json(await call('GET', '/me/live-sessions',
              token: u[who]!.$1)))['sessions'] as List;
      final pal = await live('pal');
      expect(pal.single['id'], 'L1');
      expect(pal.single['ownerName'], 'host');
      expect(await live('host'), isEmpty);
      expect(await live('other'), isEmpty);
      // 已完場嗰啲唔喺進行中列表；進行中嗰啲唔喺完場列表
      final done =
          (await json(await call('GET', '/me/sessions', token: u['pal']!.$1)))[
              'sessions'] as List;
      expect(done, isEmpty);
      now = now.add(liveSessionMaxAge + const Duration(minutes: 1));
      expect(await live('pal'), isEmpty);
      expect((await call('GET', '/me/live-sessions')).statusCode, 401);
    });
  });
}
