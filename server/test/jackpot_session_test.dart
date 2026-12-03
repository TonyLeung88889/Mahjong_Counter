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

/// G-P1-03 Jackpot：rules 持久／零和含獎池／非清章拒／中途改開關 SESSION_LOCKED。
void main() {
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

  Map<String, dynamic> hkGame({
    required bool jackpot,
    List<Map<String, dynamic>> hands = const [],
    int? ante,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return {
      'v': 1,
      'id': 'HK1',
      'title': '清章',
      'rules': {
        'mode': 'hongKong',
        'chongMode': 'full',
        'jackpotEnabled': jackpot,
        if (ante != null) 'jackpotAntePerHand': ante,
      },
      'status': 'playing',
      'startedAt': now - 60000,
      'players': [
        for (final id in ['p1', 'p2', 'p3', 'p4'])
          {'id': id, 'name': id},
      ],
      'hands': hands,
      'swaps': [],
      'extras': [],
    };
  }

  Map<String, dynamic> sessionBody({
    required String me,
    required String friend,
    required bool jackpot,
    bool live = true,
    int? settledAt,
    List<Map<String, dynamic>> hands = const [],
    List<int>? nets,
    int? jackpotPool,
    int? ante,
    String mode = 'hongKong',
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final n = nets ?? [0, 0, 0, 0];
    final game = mode == 'hongKong'
        ? hkGame(jackpot: jackpot, hands: hands, ante: ante)
        : {
            'v': 1,
            'id': 'X1',
            'title': mode,
            'rules': {
              'mode': mode,
              if (jackpot) 'jackpotEnabled': true,
              if (mode == 'poker')
                'poker': {'mode': 'no_chips', 'big_blind': 2, 'small_blind': 1},
            },
            'status': 'playing',
            'startedAt': now - 60000,
            'players': [
              for (final id in ['p1', 'p2', 'p3', 'p4'])
                {'id': id, 'name': id},
            ],
            'hands': hands,
            'swaps': [],
            'extras': [],
          };
    return {
      'title': 'G-P1-03',
      'startedAt': now - 60000,
      if (settledAt != null) 'settledAt': settledAt,
      if (live && settledAt == null) 'live': true,
      'mode': mode,
      'players': [
        {'key': 'p1', 'name': '東', 'userId': me, 'net': n[0]},
        {'key': 'p2', 'name': '南', 'userId': friend, 'net': n[1]},
        {'key': 'p3', 'name': '西', 'net': n[2]},
        {'key': 'p4', 'name': '北', 'net': n[3]},
      ],
      'transfers': [],
      'game': game,
      if (jackpotPool != null) 'jackpotPool': jackpotPool,
    };
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_jackpot');
    db = openServerDb('${dir.path}/t.sqlite');
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/av',
            requirePremium: false)
        .handler;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('G-P1-03 jackpot session', () {
    test('parse：舊場缺欄／關＝零和照舊；含獎池 nets+pool=0', () {
      final off = sessionBody(me: 'a', friend: 'b', jackpot: false);
      expect(parseSessionUpload(off).error, isNull);

      final withPool = sessionBody(
        me: 'a',
        friend: 'b',
        jackpot: true,
        nets: [-1, -1, -1, -1],
        jackpotPool: 4,
        hands: [
          {
            'i': 1,
            't': 'draw',
            'w': <String>[],
            'f': 0,
            'ji': 4,
            'ja': 0,
            'jp': 4,
            'x': [
              ['p1', -1, 0, 0, 0],
              ['p2', -1, 0, 0, 0],
              ['p3', -1, 0, 0, 0],
              ['p4', -1, 0, 0, 0],
            ],
          },
        ],
      );
      final ok = parseSessionUpload(withPool);
      expect(ok.error, isNull);
      expect(ok.payload['jackpotPool'], 4);

      final derived = Map<String, dynamic>.from(withPool)..remove('jackpotPool');
      expect(parseSessionUpload(derived).error, isNull);
      expect(parseSessionUpload(derived).payload['jackpotPool'], 4);

      final bad = sessionBody(
        me: 'a',
        friend: 'b',
        jackpot: true,
        nets: [-1, -1, -1, -1],
        jackpotPool: 0,
      );
      expect(parseSessionUpload(bad).error, contains('獎池'));
    });

    test('parse：已找數仍有獎池 → 拒；跑馬／德州 jackpot → 拒', () {
      final settled = sessionBody(
        me: 'a',
        friend: 'b',
        jackpot: true,
        live: false,
        settledAt: DateTime.now().millisecondsSinceEpoch,
        nets: [-1, -1, -1, -1],
        jackpotPool: 4,
      );
      expect(parseSessionUpload(settled).error, contains('結清'));

      for (final mode in ['paoma', 'poker']) {
        final body = sessionBody(
          me: 'a',
          friend: 'b',
          jackpot: true,
          mode: mode,
        );
        expect(parseSessionUpload(body).error, contains('Jackpot'),
            reason: mode);
      }
    });

    test('PUT：開枱前可改 jackpot；有鋪後改 → SESSION_LOCKED', () async {
      final host = await register('jp_host');
      final amy = await register('jp_amy');
      await call('POST', '/friends/request',
          body: {'username': 'jp_amy'}, token: host.$1);
      await call('POST', '/friends/accept',
          body: {'userId': host.$2}, token: amy.$1);

      const sid = 'jp-sess-1';
      // 開枱：Jackpot 關、0 鋪
      var r = await call(
        'PUT',
        '/sessions/$sid',
        body: sessionBody(me: host.$2, friend: amy.$2, jackpot: false),
        token: host.$1,
      );
      expect(r.statusCode, 200);

      // 開枱前改開 Jackpot —— 允許
      r = await call(
        'PUT',
        '/sessions/$sid',
        body: sessionBody(me: host.$2, friend: amy.$2, jackpot: true),
        token: host.$1,
      );
      expect(r.statusCode, 200);

      // 記一鋪（流局注入，nets+pool 零和）
      final hand = {
        'i': 1,
        't': 'draw',
        'w': <String>[],
        'f': 0,
        'ji': 4,
        'ja': 0,
        'jp': 4,
        'x': [
          ['p1', -1, 0, 0, 0],
          ['p2', -1, 0, 0, 0],
          ['p3', -1, 0, 0, 0],
          ['p4', -1, 0, 0, 0],
        ],
      };
      r = await call(
        'PUT',
        '/sessions/$sid',
        body: sessionBody(
          me: host.$2,
          friend: amy.$2,
          jackpot: true,
          hands: [hand],
          nets: [-1, -1, -1, -1],
          jackpotPool: 4,
        ),
        token: host.$1,
      );
      expect(r.statusCode, 200);

      // 中途關 Jackpot —— SESSION_LOCKED
      r = await call(
        'PUT',
        '/sessions/$sid',
        body: sessionBody(
          me: host.$2,
          friend: amy.$2,
          jackpot: false,
          hands: [hand],
          nets: [-1, -1, -1, -1],
          jackpotPool: 4,
        ),
        token: host.$1,
      );
      expect(r.statusCode, 409);
      final err = await json(r);
      expect(err['code'], 'SESSION_LOCKED');
      expect(err['error'], contains('Jackpot'));

      // 中途改 ante —— 同樣鎖
      r = await call(
        'PUT',
        '/sessions/$sid',
        body: sessionBody(
          me: host.$2,
          friend: amy.$2,
          jackpot: true,
          ante: 9,
          hands: [hand],
          nets: [-1, -1, -1, -1],
          jackpotPool: 4,
        ),
        token: host.$1,
      );
      expect(r.statusCode, 409);
      expect((await json(r))['code'], 'SESSION_LOCKED');
    });

    test('helpers：derive／mid-session／mode', () {
      expect(deriveJackpotPoolFromGame(null), 0);
      expect(
        deriveJackpotPoolFromGame({
          'hands': [
            {'jp': 8},
          ],
          'extras': [
            {
              'kind': 'jackpotRefund',
              'afterHand': 1,
              'deltas': [
                {'playerId': 'p1', 'amount': 2},
                {'playerId': 'p2', 'amount': 2},
                {'playerId': 'p3', 'amount': 2},
                {'playerId': 'p4', 'amount': 2},
              ],
            },
          ],
        }),
        0,
      );
      expect(
        jackpotRulesMidSessionChange(
          {
            'game': {
              'hands': [
                {'i': 1},
              ],
              'rules': {'jackpotEnabled': true},
            },
          },
          {
            'game': {
              'hands': [
                {'i': 1},
              ],
              'rules': {'jackpotEnabled': false},
            },
          },
        ),
        contains('Jackpot'),
      );
      expect(
        jackpotModeViolation('poker', {'jackpotEnabled': true}),
        contains('Jackpot'),
      );
      expect(jackpotModeViolation('hongKong', {'jackpotEnabled': true}), isNull);
    });
  });
}
