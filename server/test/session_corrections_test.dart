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

  Map<String, dynamic> settledUpload(
    List<String?> userIds, {
    List<int> nets = const [30, -10, -10, -10],
    String? groupId,
    int? startedAt,
    int? settledAt,
  }) {
    assert(nets.length == 4);
    assert(nets.fold<int>(0, (a, b) => a + b) == 0);
    final now = DateTime.now().millisecondsSinceEpoch;
    return {
      'title': '週五局',
      'startedAt': startedAt ?? (now - 3600000),
      'settledAt': settledAt ?? now,
      if (groupId != null) 'groupId': groupId,
      'mode': 'hongKong',
      'players': [
        for (var i = 0; i < 4; i++)
          {
            'key': 'p$i',
            'name': ['阿明', '阿強', '阿美', '阿芬'][i],
            'userId': i < userIds.length ? userIds[i] : null,
            'net': nets[i],
            'hu': i == 0 ? 1 : 0,
            'zimo': 0,
            'chong': i == 1 ? 1 : 0,
          },
      ],
      'transfers': [
        {'from': 'p1', 'to': 'p0', 'amount': 10},
        {'from': 'p2', 'to': 'p0', 'amount': 10},
        {'from': 'p3', 'to': 'p0', 'amount': 10},
      ],
    };
  }

  Map<String, dynamic> proposedNets(List<int> nets) => {
        'players': [
          for (var i = 0; i < 4; i++)
            {
              'key': 'p$i',
              'name': ['阿明', '阿強', '阿美', '阿芬'][i],
              'net': nets[i],
            },
        ],
        'transfers': [
          if (nets[0] > 0)
            for (var i = 1; i < 4; i++)
              if (nets[i] < 0)
                {'from': 'p$i', 'to': 'p0', 'amount': -nets[i]},
        ],
      };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_corr_test');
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

  group('G-P1-02 session corrections', () {
    test('settled PUT changing nets → SESSION_LOCKED; title-only ok', () async {
      final host = await register('host');
      final amy = await register('amy');
      await befriend(host, 'amy', amy);

      // Freeze timestamps so title-only PUT does not drift settledAt (PM: any
      // settledAt change → SESSION_LOCKED; title/notes-only → 200).
      const startedAt = 1700000000000;
      const settledAt = 1700003600000;

      final put = await call('PUT', '/sessions/S1',
          body: settledUpload([host.$2, amy.$2],
              startedAt: startedAt, settledAt: settledAt),
          token: host.$1);
      expect(put.statusCode, 200);

      final locked = await call('PUT', '/sessions/S1',
          body: settledUpload([host.$2, amy.$2],
              nets: [40, -20, -10, -10],
              startedAt: startedAt,
              settledAt: settledAt),
          token: host.$1);
      expect(locked.statusCode, 409);
      expect((await json(locked))['code'], 'SESSION_LOCKED');

      final same = settledUpload([host.$2, amy.$2],
          startedAt: startedAt, settledAt: settledAt);
      same['title'] = '改名唔改帳';
      final titleOk =
          await call('PUT', '/sessions/S1', body: same, token: host.$1);
      expect(titleOk.statusCode, 200);

      // v1.0.66: 已找數場純改日期（startedAt / settledAt，包含 game 內日期）應放行；
      // 取消找數（settledAt: null）或改銀碼仍必須鎖定（409 SESSION_LOCKED）。
      const newStartedAt = 1700500000000;
      const newSettledAt = 1700503600000;
      final dateOnly = settledUpload([host.$2, amy.$2],
          startedAt: newStartedAt, settledAt: newSettledAt);
      final dateOk =
          await call('PUT', '/sessions/S1', body: dateOnly, token: host.$1);
      expect(dateOk.statusCode, 200);
      final updatedSess =
          await json(await call('GET', '/sessions/S1', token: host.$1));
      expect(updatedSess['startedAt'], newStartedAt);
      expect(updatedSess['settledAt'], newSettledAt);

      final unsettle = settledUpload([host.$2, amy.$2],
          startedAt: newStartedAt, settledAt: newSettledAt)
        ..['settledAt'] = null
        ..['live'] = true;
      final unsettleBlocked =
          await call('PUT', '/sessions/S1', body: unsettle, token: host.$1);
      expect(unsettleBlocked.statusCode, 409);
      expect((await json(unsettleBlocked))['code'], 'SESSION_LOCKED');
    });

    test('request → approve updates nets + audit; reject keeps ledger',
        () async {
      final host = await register('host2');
      final amy = await register('amy2');
      await befriend(host, 'amy2', amy);

      await call('PUT', '/sessions/S2',
          body: settledUpload([host.$2, amy.$2]), token: host.$1);

      final req = await call('POST', '/sessions/S2/corrections',
          token: host.$1,
          body: {
            'reason': '記錯銃',
            'proposed': proposedNets([20, -20, 0, 0]),
          });
      expect(req.statusCode, 201);
      final corr = await json(req);
      expect(corr['status'], 'pending');
      final cid = corr['id'] as String;

      // self-decide forbidden
      final self = await call('POST', '/sessions/S2/corrections/$cid/decide',
          token: host.$1, body: {'decision': 'approve'});
      expect(self.statusCode, 403);
      expect((await json(self))['code'], 'NOT_DECIDER');

      final approve = await call(
          'POST', '/sessions/S2/corrections/$cid/decide',
          token: amy.$1, body: {'decision': 'approve', 'note': 'OK'});
      expect(approve.statusCode, 200);
      expect((await json(approve))['status'], 'approved');

      final sess =
          await json(await call('GET', '/sessions/S2', token: host.$1));
      final players = (sess['players'] as List).cast<Map<String, dynamic>>();
      expect(players.map((p) => p['net']).toList(), [20, -20, 0, 0]);

      final audit =
          await json(await call('GET', '/sessions/S2/audit', token: host.$1));
      final actions =
          (audit['audit'] as List).map((e) => (e as Map)['action']).toList();
      expect(actions, contains('correction.request'));
      expect(actions, contains('correction.approve'));
      expect(actions, contains('correction.apply'));
    });

    test('reject leaves nets unchanged; cancel by requester', () async {
      final host = await register('host3');
      final bob = await register('bob3');
      await befriend(host, 'bob3', bob);

      await call('PUT', '/sessions/S3',
          body: settledUpload([host.$2, bob.$2]), token: host.$1);

      final req = await call('POST', '/sessions/S3/corrections',
          token: bob.$1,
          body: {
            'proposed': proposedNets([10, -10, 0, 0]),
          });
      final cid = (await json(req))['id'] as String;

      final reject = await call(
          'POST', '/sessions/S3/corrections/$cid/decide',
          token: host.$1, body: {'decision': 'reject', 'note': '唔啱'});
      expect(reject.statusCode, 200);
      expect((await json(reject))['status'], 'rejected');

      final sess =
          await json(await call('GET', '/sessions/S3', token: host.$1));
      expect(
        (sess['players'] as List).map((p) => (p as Map)['net']).toList(),
        [30, -10, -10, -10],
      );

      // new pending then cancel
      final req2 = await call('POST', '/sessions/S3/corrections',
          token: host.$1,
          body: {
            'proposed': proposedNets([0, 0, 10, -10]),
          });
      expect(req2.statusCode, 201);
      final cid2 = (await json(req2))['id'] as String;
      final cancel = await call(
          'POST', '/sessions/S3/corrections/$cid2/cancel',
          token: host.$1);
      expect(cancel.statusCode, 200);
      expect((await json(cancel))['status'], 'cancelled');
    });

    test('double pending + non-participant + unsettled', () async {
      final host = await register('host4');
      final amy = await register('amy4');
      final eve = await register('eve4');
      await befriend(host, 'amy4', amy);

      // unsettled live → SESSION_NOT_SETTLED
      final liveBody = settledUpload([host.$2, amy.$2])
        ..remove('settledAt')
        ..['live'] = true;
      await call('PUT', '/sessions/S4', body: liveBody, token: host.$1);
      final unset = await call('POST', '/sessions/S4/corrections',
          token: host.$1,
          body: {
            'proposed': proposedNets([0, 0, 0, 0]),
          });
      expect(unset.statusCode, 409);
      expect((await json(unset))['code'], 'SESSION_NOT_SETTLED');

      // settle
      await call('PUT', '/sessions/S4',
          body: settledUpload([host.$2, amy.$2]), token: host.$1);

      final first = await call('POST', '/sessions/S4/corrections',
          token: host.$1,
          body: {
            'proposed': proposedNets([20, -10, -10, 0]),
          });
      expect(first.statusCode, 201);

      final second = await call('POST', '/sessions/S4/corrections',
          token: amy.$1,
          body: {
            'proposed': proposedNets([10, -10, 0, 0]),
          });
      expect(second.statusCode, 409);
      expect((await json(second))['code'], 'CORRECTION_PENDING');

      final stranger = await call('POST', '/sessions/S4/corrections',
          token: eve.$1,
          body: {
            'proposed': proposedNets([0, 0, 0, 0]),
          });
      expect(stranger.statusCode, 403);
      expect((await json(stranger))['code'], 'NOT_PARTICIPANT');
    });

    test('group owner can decide; NET_NOT_ZERO rejected', () async {
      final owner = await register('gowner');
      final host = await register('ghost');
      final amy = await register('gamy');
      await befriend(owner, 'ghost', host);
      await befriend(owner, 'gamy', amy);
      await befriend(host, 'gamy', amy);

      final g = await call('PUT', '/me/groups/G1',
          token: owner.$1,
          body: {
            'name': '麻雀圈',
            'memberIds': [host.$2, amy.$2],
          });
      expect(g.statusCode, 200);

      await call('PUT', '/sessions/S5',
          body: settledUpload([host.$2, amy.$2], groupId: 'G1'),
          token: host.$1);

      final bad = await call('POST', '/sessions/S5/corrections',
          token: host.$1,
          body: {
            'proposed': {
              'players': [
                for (var i = 0; i < 4; i++)
                  {
                    'key': 'p$i',
                    'name': 'x$i',
                    'net': i == 0 ? 1 : 0, // sum != 0
                  },
              ],
              'transfers': [],
            },
          });
      expect(bad.statusCode, 400);
      expect((await json(bad))['code'], 'NET_NOT_ZERO');

      final req = await call('POST', '/sessions/S5/corrections',
          token: host.$1,
          body: {
            'proposed': proposedNets([12, -4, -4, -4]),
          });
      final cid = (await json(req))['id'] as String;

      // owner not a session member but is group owner → can decide
      final decide = await call(
          'POST', '/sessions/S5/corrections/$cid/decide',
          token: owner.$1, body: {'decision': 'approve'});
      expect(decide.statusCode, 200);
      expect((await json(decide))['status'], 'approved');
    });
  });
}
