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

/// G-P1-06：Poker 無籌碼 live — NOT_YOUR_ACTION／NOT_HOST／dedup／seq／chips 拒街注。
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

  Future<void> befriend(
      (String, String) a, String bName, (String, String) b) async {
    await call('POST', '/friends/request',
        body: {'username': bName}, token: a.$1);
    await call('POST', '/friends/accept', body: {'userId': a.$2}, token: b.$1);
  }

  Map<String, dynamic> pokerLiveUpload(
    List<String?> userIds, {
    String pokerMode = 'no_chips',
    bool settled = false,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final n = userIds.length.clamp(2, 9);
    final seats = [
      for (var i = 0; i < n; i++)
        {
          'id': 'p$i',
          'key': 'p$i',
          'name': 'P$i',
          'userId': i < userIds.length ? userIds[i] : null,
          'accountId': i < userIds.length ? userIds[i] : null,
        },
    ];
    return {
      'title': '德州 live',
      'startedAt': now - 60000,
      if (settled) 'settledAt': now,
      if (!settled) 'live': true,
      'mode': 'poker',
      'players': [
        for (var i = 0; i < n; i++)
          {
            'key': 'p$i',
            'name': 'P$i',
            'userId': i < userIds.length ? userIds[i] : null,
            'net': 0,
          },
      ],
      'transfers': [],
      'game': {
        'v': 1,
        'id': 'PK1',
        'title': '德州 live',
        'rules': {
          'mode': 'poker',
          'poker': {'mode': pokerMode, 'big_blind': 2, 'small_blind': 1},
        },
        'status': 'playing',
        'startedAt': now - 60000,
        'players': seats,
        'hands': [],
        'swaps': [],
        'extras': [],
      },
    };
  }

  Map<String, dynamic> actionBody({
    required String clientId,
    required String playerId,
    required String type,
    Map<String, dynamic> extra = const {},
  }) =>
      {
        'clientId': clientId,
        'playerId': playerId,
        'seq': 0,
        'type': type,
        'action': {
          'type': type,
          'player_id': playerId,
          'client_id': clientId,
          ...extra,
        },
      };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_poker_live');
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

  group('G-P1-06 poker live', () {
    test('代操作他人 → 403 NOT_YOUR_ACTION', () async {
      final host = await register('hostpk');
      final amy = await register('amypk');
      await befriend(host, 'amypk', amy);
      final sid = 'PK-OWN';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2]), token: host.$1))
              .statusCode,
          200);
      // n=2 Heads-Up: btn=1 → sb=p1, bb=p0, acting=p1
      final start = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'c-start',
          playerId: 'p0',
          type: 'start_hand',
          extra: {'button_index': 1, 'big_blind': 2, 'current_bet': 2},
        ),
        token: host.$1,
      );
      expect(start.statusCode, 200);
      // amy 係 p1（行動者）— host 用 p1 代操作應拒
      final r = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'c-forge', playerId: 'p1', type: 'fold'),
        token: host.$1,
      );
      expect(r.statusCode, 403);
      final j = await json(r);
      expect(j['code'], 'NOT_YOUR_ACTION');
    });

    test('非行動者（自己座位但未輪到）→ NOT_YOUR_ACTION', () async {
      final host = await register('hostturn');
      final amy = await register('amyturn');
      await befriend(host, 'amyturn', amy);
      final bob = await register('bobturn');
      await befriend(host, 'bobturn', bob);
      await befriend(amy, 'bobturn', bob);
      final sid = 'PK-TURN';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2, bob.$2]),
                  token: host.$1))
              .statusCode,
          200);
      // 3 seats: btn=0 → sb=1 bb=2 acting=next(2)=0 → p0 先行動
      expect(
          (await call(
            'POST',
            '/sessions/$sid/poker/actions',
            body: actionBody(
              clientId: 'c-sh',
              playerId: 'p0',
              type: 'start_hand',
              extra: {'button_index': 0, 'big_blind': 2, 'current_bet': 2},
            ),
            token: host.$1,
          ))
              .statusCode,
          200);
      // amy=p1 未輪到
      final r = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'c-early', playerId: 'p1', type: 'fold'),
        token: amy.$1,
      );
      expect(r.statusCode, 403);
      expect((await json(r))['code'], 'NOT_YOUR_ACTION');
      // host=p0 可以 fold
      final ok = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'c-ok', playerId: 'p0', type: 'fold'),
        token: host.$1,
      );
      expect(ok.statusCode, 200);
      expect((await json(ok))['deduped'], false);
    });

    test('非枱主 start_hand／settle／pick_winners → NOT_HOST', () async {
      final host = await register('hosth');
      final amy = await register('amyh');
      await befriend(host, 'amyh', amy);
      final sid = 'PK-HOST';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2]), token: host.$1))
              .statusCode,
          200);
      for (final type in ['start_hand', 'settle', 'pick_winners', 'set_winners']) {
        final r = await call(
          'POST',
          '/sessions/$sid/poker/actions',
          body: actionBody(
            clientId: 'c-$type',
            playerId: 'p1',
            type: type,
            extra: type == 'start_hand'
                ? {'button_index': 0, 'big_blind': 2}
                : {'winner_ids': ['p0']},
          ),
          token: amy.$1,
        );
        expect(r.statusCode, 403, reason: type);
        expect((await json(r))['code'], 'NOT_HOST', reason: type);
      }
    });

    test('同 clientId 重送 → deduped:true；seq 不變；弱網唔雙扣', () async {
      final host = await register('hostd');
      final amy = await register('amyd');
      await befriend(host, 'amyd', amy);
      final sid = 'PK-DEDUP';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2]), token: host.$1))
              .statusCode,
          200);
      // 2p Heads-Up: btn=1 → acting after start = p1
      expect(
          (await call(
            'POST',
            '/sessions/$sid/poker/actions',
            body: actionBody(
              clientId: 'c-sh2',
              playerId: 'p0',
              type: 'start_hand',
              extra: {'button_index': 1, 'big_blind': 2, 'current_bet': 2},
            ),
            token: host.$1,
          ))
              .statusCode,
          200);
      final first = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'same-cid', playerId: 'p1', type: 'fold'),
        token: amy.$1,
      );
      expect(first.statusCode, 200);
      final j1 = await json(first);
      expect(j1['deduped'], false);
      final seq1 = j1['seq'];
      // 輪次已過；重送必須 early-dedup（唔好 NOT_YOUR_ACTION）
      final second = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'same-cid', playerId: 'p1', type: 'fold'),
        token: amy.$1,
      );
      expect(second.statusCode, 200);
      final j2 = await json(second);
      expect(j2['deduped'], true);
      expect(j2['seq'], seq1);
      final rows = db.select(
        'SELECT COUNT(*) AS c FROM poker_actions WHERE session_id = ? AND client_id = ?',
        [sid, 'same-cid'],
      );
      expect(rows.first['c'], 1);
    });

    test('GET after 序一致；latestSeq 單調', () async {
      final host = await register('hostg');
      final amy = await register('amyg');
      await befriend(host, 'amyg', amy);
      final sid = 'PK-GET';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2]), token: host.$1))
              .statusCode,
          200);
      await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'g-sh',
          playerId: 'p0',
          type: 'start_hand',
          extra: {'button_index': 1, 'big_blind': 2, 'current_bet': 2},
        ),
        token: host.$1,
      );
      await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'g-f1', playerId: 'p1', type: 'check'),
        token: amy.$1,
      );
      final all = await json(await call(
        'GET',
        '/sessions/$sid/poker/actions?after=0',
        token: amy.$1,
      ));
      expect(all['latestSeq'], greaterThanOrEqualTo(2));
      final actions = (all['actions'] as List).cast<Map<String, dynamic>>();
      expect(actions.length, greaterThanOrEqualTo(2));
      for (var i = 1; i < actions.length; i++) {
        expect((actions[i]['seq'] as num).toInt(),
            greaterThan((actions[i - 1]['seq'] as num).toInt()));
      }
      final after1 = await json(await call(
        'GET',
        '/sessions/$sid/poker/actions?after=1',
        token: host.$1,
      ));
      for (final a in (after1['actions'] as List)) {
        expect((a as Map)['seq'], greaterThan(1));
      }
    });

    test('已找數 → SESSION_LOCKED', () async {
      final host = await register('hostl');
      final amy = await register('amyl');
      await befriend(host, 'amyl', amy);
      final sid = 'PK-LOCK';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2], settled: true),
                  token: host.$1))
              .statusCode,
          200);
      final r = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'lock1',
          playerId: 'p0',
          type: 'start_hand',
          extra: {'button_index': 0},
        ),
        token: host.$1,
      );
      expect(r.statusCode, 409);
      expect((await json(r))['code'], 'SESSION_LOCKED');
    });

    test('chips 模式街注 → NOT_YOUR_ACTION；host settle 仍可', () async {
      final host = await register('hostc');
      final amy = await register('amyc');
      await befriend(host, 'amyc', amy);
      final sid = 'PK-CHIPS';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2], pokerMode: 'chips'),
                  token: host.$1))
              .statusCode,
          200);
      final fold = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'chip-fold', playerId: 'p0', type: 'fold'),
        token: host.$1,
      );
      expect(fold.statusCode, 403);
      expect((await json(fold))['code'], 'NOT_YOUR_ACTION');
      final settle = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'chip-settle',
          playerId: 'p0',
          type: 'settle',
          extra: {'winner_ids': ['p0']},
        ),
        token: host.$1,
      );
      expect(settle.statusCode, 200);
    });

    test('money／no_chips：開枱→start_hand→街注→settle 全通', () async {
      final host = await register('hostm');
      final amy = await register('amym');
      await befriend(host, 'amym', amy);
      final sid = 'PK-MONEY';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, amy.$2],
                      pokerMode: 'no_chips'),
                  token: host.$1))
              .statusCode,
          200);
      expect(
          (await call(
            'POST',
            '/sessions/$sid/poker/actions',
            body: actionBody(
              clientId: 'm-sh',
              playerId: 'p0',
              type: 'start_hand',
              extra: {'button_index': 1, 'big_blind': 2, 'current_bet': 2},
            ),
            token: host.$1,
          ))
              .statusCode,
          200);
      final fold = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(clientId: 'm-fold', playerId: 'p1', type: 'fold'),
        token: amy.$1,
      );
      expect(fold.statusCode, 200);
      expect((await json(fold))['ok'], true);
      final settle = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'm-settle',
          playerId: 'p0',
          type: 'settle',
          extra: {'winner_ids': ['p0']},
        ),
        token: host.$1,
      );
      expect(settle.statusCode, 200);
      final got = await call(
        'GET',
        '/sessions/$sid/poker/actions?after=0',
        token: host.$1,
      );
      expect(got.statusCode, 200);
      final actions = (await json(got))['actions'] as List;
      expect(actions.length, greaterThanOrEqualTo(3));
    });

    test('no_chips：枱主可代未連結本機座位操作，但仍唔可以代已連結好友操作', () async {
      final host = await register('hostloc');
      final amy = await register('amyloc');
      await befriend(host, 'amyloc', amy);
      final sid = 'PK-LOCAL-SEAT';
      // p0=host, p1=local(null), p2=amy
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, null, amy.$2],
                      pokerMode: 'no_chips'),
                  token: host.$1))
              .statusCode,
          200);
      // 3 seats: btn=0 -> sb=1, bb=2, acting=0 (p0)
      expect(
          (await call(
            'POST',
            '/sessions/$sid/poker/actions',
            body: actionBody(
              clientId: 'loc-sh',
              playerId: 'p0',
              type: 'start_hand',
              extra: {'button_index': 0, 'big_blind': 2, 'current_bet': 2},
            ),
            token: host.$1,
          ))
              .statusCode,
          200);
      // p0 (host) calls -> next acting is p1 (unlinked local seat)
      expect(
          (await call(
            'POST',
            '/sessions/$sid/poker/actions',
            body: actionBody(
              clientId: 'loc-p0-call',
              playerId: 'p0',
              type: 'call',
            ),
            token: host.$1,
          ))
              .statusCode,
          200);
      // host acts on behalf of unlinked local seat p1 -> allowed (200)
      final localAct = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'loc-p1-call',
          playerId: 'p1',
          type: 'call',
        ),
        token: host.$1,
      );
      expect(localAct.statusCode, 200);
      // next acting is p2 (linked amy) -> host forging p2 still gets 403 NOT_YOUR_ACTION
      final forgeLinked = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'loc-p2-forge',
          playerId: 'p2',
          type: 'check',
        ),
        token: host.$1,
      );
      expect(forgeLinked.statusCode, 403);
      expect((await json(forgeLinked))['code'], 'NOT_YOUR_ACTION');
    });

    test('Heads-Up 2人單挑：Button 先行動，fold 後接 end_hand 唔會誤報 NOT_YOUR_ACTION',
        () async {
      final host = await register('huhost');
      final p2 = await register('hup2');
      await befriend(host, 'hup2', p2);
      const sid = 'PK-HU-1';
      expect(
          (await call('PUT', '/sessions/$sid',
                  body: pokerLiveUpload([host.$2, p2.$2]), token: host.$1))
              .statusCode,
          200);
      expect(
          (await call(
            'POST',
            '/sessions/$sid/poker/actions',
            body: actionBody(
              clientId: 'hu-start',
              playerId: 'p0',
              type: 'start_hand',
              extra: {'button_index': 0, 'big_blind': 2},
            ),
            token: host.$1,
          ))
              .statusCode,
          200);
      // 2人單挑：Button (p0) 係 SB 且翻牌前先行動
      final foldRes = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'hu-fold',
          playerId: 'p0',
          type: 'fold',
        ),
        token: host.$1,
      );
      expect(foldRes.statusCode, 200);
      final endRes = await call(
        'POST',
        '/sessions/$sid/poker/actions',
        body: actionBody(
          clientId: 'hu-end',
          playerId: 'p0',
          type: 'end_hand',
          extra: {
            'winner_ids': ['p1'],
            'pot': 3,
            'auto_fold': true,
          },
        ),
        token: host.$1,
      );
      expect(endRes.statusCode, 200);
    });
  });
}
