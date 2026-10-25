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

  Future<int> liveSeatCount(String sid, String uid) async => db.select(
      'SELECT 1 FROM live_seats WHERE session_id = ? AND user_id = ?',
      [sid, uid]).length;

  group('1.0.7 枱主', () {
    test('只有枱主改到（PUT 409 NOT_HOST / DELETE 403）', () async {
      final host = await register('host');
      final amy = await register('amy');
      await befriend(host, 'amy', amy);
      expect(
          (await call('PUT', '/sessions/G1',
                  body: upload([host.$2, amy.$2], live: true, game: game),
                  token: host.$1))
              .statusCode,
          200);
      final r = await call('PUT', '/sessions/G1',
          body: upload([host.$2, amy.$2], live: true, game: game),
          token: amy.$1);
      expect(r.statusCode, 409);
      expect((await json(r))['code'], 'NOT_HOST');
      expect((await call('DELETE', '/sessions/G1', token: amy.$1)).statusCode,
          403);
    });

    test('枱主唔使坐喺枱：照上傳、成員睇到、一人一場照計枱主', () async {
      final host = await register('host');
      final amy = await register('amy');
      final ben = await register('ben');
      await befriend(host, 'amy', amy);
      await befriend(host, 'ben', ben);
      final put = await call('PUT', '/sessions/G1',
          body: upload([amy.$2, ben.$2], live: true, game: game),
          token: host.$1);
      expect(put.statusCode, 200);
      final one = await call('GET', '/sessions/G1', token: host.$1);
      expect(one.statusCode, 200, reason: '枱主一定係成員');
      expect(await liveSeatCount('G1', host.$2), 1);
      // 枱主喺 G1，再開第二場（坐落枱）就撞
      final second = await call('PUT', '/sessions/G2',
          body: upload([host.$2], live: true), token: host.$1);
      expect(second.statusCode, 409);
      expect((await json(second))['code'], 'IN_LIVE_GAME');
    });

    test('轉讓：驗證、轉咗之後新枱主改到、舊枱主唔得、有紀錄', () async {
      final host = await register('host');
      final amy = await register('amy');
      final ben = await register('ben');
      final eve = await register('eve');
      await befriend(host, 'amy', amy);
      await befriend(host, 'ben', ben);
      await call('PUT', '/sessions/G1',
          body: upload([host.$2, amy.$2, ben.$2], live: true, game: game),
          token: host.$1);

      // 唔係枱主
      final notHost = await call('POST', '/sessions/G1/host',
          body: {'userId': ben.$2}, token: amy.$1);
      expect(notHost.statusCode, 403);
      expect((await json(notHost))['code'], 'NOT_HOST');
      // 唔係成員
      final stranger = await call('POST', '/sessions/G1/host',
          body: {'userId': eve.$2}, token: host.$1);
      expect(stranger.statusCode, 403);
      expect((await json(stranger))['code'], 'NOT_MEMBER');
      // 冇呢場
      expect(
          (await call('POST', '/sessions/NOPE/host',
                  body: {'userId': amy.$2}, token: host.$1))
              .statusCode,
          404);
      expect(
          (await call('POST', '/sessions/G1/host',
                  body: {'userId': 'x y'}, token: host.$1))
              .statusCode,
          400);

      final ok = await call('POST', '/sessions/G1/host',
          body: {'userId': amy.$2}, token: host.$1);
      expect(ok.statusCode, 200);
      expect((await json(ok))['ownerId'], amy.$2);

      final seen = await json(await call('GET', '/sessions/G1', token: ben.$1));
      expect(seen['ownerId'], amy.$2, reason: '其他人輪詢即刻見到新枱主');
      expect(seen['ownerName'], 'amy');

      // 舊枱主唔再改到；新枱主改到（ben 唔係 amy 嘅好友都得，因為本身喺呢場）
      final old = await call('PUT', '/sessions/G1',
          body: upload([host.$2, amy.$2, ben.$2], live: true, game: game),
          token: host.$1);
      expect(old.statusCode, 409);
      expect((await json(old))['code'], 'NOT_HOST');
      final mine = await call('PUT', '/sessions/G1',
          body: upload([host.$2, amy.$2, ben.$2], live: true, game: game),
          token: amy.$1);
      expect(mine.statusCode, 200);
      // 但係新加一個唔係 amy 好友嘅人就唔得
      final add = await call('PUT', '/sessions/G1',
          body:
              upload([host.$2, amy.$2, ben.$2, eve.$2], live: true, game: game),
          token: amy.$1);
      expect(add.statusCode, 403);

      final log = db.select(
          'SELECT from_id, to_id FROM session_host_log WHERE session_id = ?',
          ['G1']);
      expect(log, hasLength(1));
      expect(log.first['from_id'], host.$2);
      expect(log.first['to_id'], amy.$2);

      // 新枱主自己嘅清單：預設唔列（舊 App），includeOwn=1 先列
      final plain =
          await json(await call('GET', '/me/live-sessions', token: amy.$1));
      expect(plain['sessions'], isEmpty);
      final own = await json(
          await call('GET', '/me/live-sessions?includeOwn=1', token: amy.$1));
      expect((own['sessions'] as List).single['ownerId'], amy.$2);
    });

    test('轉俾換咗出嚟（冇坐）嘅成員：新枱主都算喺呢場；佢喺第二場就唔得', () async {
      final host = await register('host');
      final amy = await register('amy');
      final ben = await register('ben');
      await befriend(host, 'amy', amy);
      await befriend(host, 'ben', ben);
      await befriend(amy, 'ben', ben);
      final withSwap = upload([host.$2, amy.$2], live: true, game: game)
        ..['swaps'] = [
          {'afterHand': 0, 'seat': 1, 'out': 'p1', 'in': 'p2'},
        ];
      expect(
          (await call('PUT', '/sessions/G1', body: withSwap, token: host.$1))
              .statusCode,
          200);
      expect(await liveSeatCount('G1', amy.$2), 0, reason: 'amy 換咗出嚟');
      final r = await call('POST', '/sessions/G1/host',
          body: {'userId': amy.$2}, token: host.$1);
      expect(r.statusCode, 200);
      expect(await liveSeatCount('G1', amy.$2), 1, reason: '枱主冇坐都算');
      expect(await liveSeatCount('G1', host.$2), 1, reason: 'host 仲坐喺枱');
    });

    test('新枱主喺另一場進行中：唔轉得（IN_LIVE_GAME）', () async {
      final host = await register('host');
      final amy = await register('amy');
      await befriend(host, 'amy', amy);
      final withSwap = upload([host.$2, amy.$2], live: true, game: game)
        ..['swaps'] = [
          {'afterHand': 0, 'seat': 1, 'out': 'p1', 'in': 'p2'},
        ];
      await call('PUT', '/sessions/G1', body: withSwap, token: host.$1);
      // amy 換咗出嚟，去咗自己開第二場
      expect(
          (await call('PUT', '/sessions/G2',
                  body: upload([amy.$2], live: true), token: amy.$1))
              .statusCode,
          200);
      final r = await call('POST', '/sessions/G1/host',
          body: {'userId': amy.$2}, token: host.$1);
      expect(r.statusCode, 409);
      expect((await json(r))['code'], 'IN_LIVE_GAME');
      final owner =
          db.select('SELECT owner_id FROM game_sessions WHERE id = ?', ['G1']);
      expect(owner.first['owner_id'], host.$2, reason: '冇轉到');
    });

    test('完咗場唔轉得', () async {
      final host = await register('host');
      final amy = await register('amy');
      await befriend(host, 'amy', amy);
      await call('PUT', '/sessions/G1',
          body: upload([host.$2, amy.$2], game: game), token: host.$1);
      final r = await call('POST', '/sessions/G1/host',
          body: {'userId': amy.$2}, token: host.$1);
      expect(r.statusCode, 409);
      expect((await json(r))['code'], 'NOT_LIVE');
    });
  });
}
