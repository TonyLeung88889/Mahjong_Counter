import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/push/push_sender.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

/// G-P1-04 產品推播：註冊 token＋四事件收件人＋刪場／無權／opt-out。
void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late Handler handler;
  late Database db;
  late FakePushSender push;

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

  Future<void> registerToken((String, String) u, String deviceToken) async {
    final r = await call('PUT', '/me/device-tokens',
        body: {'token': deviceToken, 'platform': 'android'}, token: u.$1);
    expect(r.statusCode, 200);
  }

  Map<String, dynamic> liveSession({
    required String hostId,
    required String friendId,
    List<Map<String, dynamic>> hands = const [],
    int? settledAt,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return {
      'title': '推播場',
      'startedAt': now - 60000,
      'settledAt': settledAt,
      'live': settledAt == null,
      'mode': 'hongKong',
      'players': [
        {
          'key': 'p0',
          'name': 'Host',
          'userId': hostId,
          'net': settledAt == null ? 0 : 30,
          'hu': 0,
          'zimo': 0,
          'chong': 0,
        },
        {
          'key': 'p1',
          'name': 'Friend',
          'userId': friendId,
          'net': settledAt == null ? 0 : -10,
          'hu': 0,
          'zimo': 0,
          'chong': 0,
        },
        {
          'key': 'p2',
          'name': 'C',
          'userId': null,
          'net': settledAt == null ? 0 : -10,
          'hu': 0,
          'zimo': 0,
          'chong': 0,
        },
        {
          'key': 'p3',
          'name': 'D',
          'userId': null,
          'net': settledAt == null ? 0 : -10,
          'hu': 0,
          'zimo': 0,
          'chong': 0,
        },
      ],
      'transfers': settledAt == null
          ? <Map<String, dynamic>>[]
          : [
              {'from': 'p1', 'to': 'p0', 'amount': 10},
              {'from': 'p2', 'to': 'p0', 'amount': 10},
              {'from': 'p3', 'to': 'p0', 'amount': 10},
            ],
      'game': {
        'v': 1,
        'id': 'G1',
        'title': '清章',
        'rules': {'mode': 'hongKong', 'chongMode': 'full'},
        'status': 'playing',
        'startedAt': now - 60000,
        'players': [
          for (final id in ['p0', 'p1', 'p2', 'p3']) {'id': id, 'name': id},
        ],
        'hands': hands,
        'swaps': [],
        'extras': [],
      },
    };
  }

  Map<String, dynamic> oneHand() => {
        'v': 1,
        'kind': 'discard',
        'winnerIds': ['p0'],
        'loserId': 'p1',
        'fan': 3,
        'deltas': [
          {'playerId': 'p0', 'amount': 3},
          {'playerId': 'p1', 'amount': -3},
        ],
      };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_push_test');
    db = openServerDb('${dir.path}/s.sqlite');
    push = FakePushSender();
    handler = Api(
      db,
      mailer: mail,
      limits: AbuseLimits.relaxed,
      passwordHasher: Argon2idHasher.fastForTests,
      avatarDir: '${dir.path}/av',
      requirePremium: false,
      pushSender: push,
    ).handler;
    mail.sent.clear();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('G-P1-04 product push', () {
    test('register / unregister device token', () async {
      final u = await register('tokuser');
      final ok = await call('PUT', '/me/device-tokens',
          body: {'token': 'fcm-token-abc12345', 'platform': 'ios'},
          token: u.$1);
      expect(ok.statusCode, 200);
      final rows = db.select(
        'SELECT user_id, platform FROM device_tokens WHERE token = ?',
        ['fcm-token-abc12345'],
      );
      expect(rows, hasLength(1));
      expect(rows.first['user_id'], u.$2);
      expect(rows.first['platform'], 'ios');

      final me = await json(await call('GET', '/me', token: u.$1));
      expect(me['pushEnabled'], isTrue);

      final del = await call('DELETE', '/me/device-tokens',
          body: {'token': 'fcm-token-abc12345'}, token: u.$1);
      expect(del.statusCode, 200);
      expect(
        db.select('SELECT 1 FROM device_tokens WHERE token = ?',
            ['fcm-token-abc12345']),
        isEmpty,
      );
    });

    test('hand.recorded → other members only', () async {
      final host = await register('host');
      final amy = await register('amy');
      await befriend(host, 'amy', amy);
      await registerToken(host, 'tok-host-hand0001');
      await registerToken(amy, 'tok-amy-hand00001');
      push.clear();

      final open = await call('PUT', '/sessions/PH1',
          body: liveSession(hostId: host.$2, friendId: amy.$2),
          token: host.$1);
      expect(open.statusCode, 200);
      push.clear();

      final put = await call('PUT', '/sessions/PH1',
          body: liveSession(
            hostId: host.$2,
            friendId: amy.$2,
            hands: [oneHand()],
          ),
          token: host.$1);
      expect(put.statusCode, 200);
      final msgs = push.ofType(ProductPushType.handRecorded);
      expect(msgs, isNotEmpty);
      expect(push.userIdsOfType(ProductPushType.handRecorded), {amy.$2});
      expect(msgs.first.data['sessionId'], 'PH1');
      expect(msgs.first.data.containsKey('type'), isTrue);
    });

    test('settlement.produced → other members', () async {
      final host = await register('host2');
      final amy = await register('amy2');
      await befriend(host, 'amy2', amy);
      await registerToken(amy, 'tok-amy-settle001');
      await registerToken(host, 'tok-host-settle01');

      await call('PUT', '/sessions/PS1',
          body: liveSession(hostId: host.$2, friendId: amy.$2),
          token: host.$1);
      push.clear();

      final now = DateTime.now().millisecondsSinceEpoch;
      final put = await call('PUT', '/sessions/PS1',
          body: liveSession(
            hostId: host.$2,
            friendId: amy.$2,
            hands: [oneHand()],
            settledAt: now,
          ),
          token: host.$1);
      expect(put.statusCode, 200);
      expect(push.userIdsOfType(ProductPushType.settlementProduced), {amy.$2});
      // 同時可能有 hand.recorded；settlement 另計
      expect(
        push.ofType(ProductPushType.settlementProduced).first.data['sessionId'],
        'PS1',
      );
    });

    test('friend.invite → invitee', () async {
      final a = await register('alice');
      final b = await register('bob');
      await registerToken(b, 'tok-bob-invite0001');
      push.clear();

      final r = await call('POST', '/friends/request',
          body: {'username': 'bob'}, token: a.$1);
      expect(r.statusCode, 200);
      expect(push.userIdsOfType(ProductPushType.friendInvite), {b.$2});
      expect(
        push.ofType(ProductPushType.friendInvite).first.data['fromUserId'],
        a.$2,
      );
    });

    test('correction.requested → approvers only (not requester)', () async {
      final host = await register('host3');
      final amy = await register('amy3');
      final stranger = await register('stranger');
      await befriend(host, 'amy3', amy);
      await registerToken(host, 'tok-host-corr0001');
      await registerToken(amy, 'tok-amy-corr00001');
      await registerToken(stranger, 'tok-stranger-corr1');

      final now = DateTime.now().millisecondsSinceEpoch;
      final put = await call('PUT', '/sessions/PC1',
          body: liveSession(
            hostId: host.$2,
            friendId: amy.$2,
            hands: [oneHand()],
            settledAt: now,
          ),
          token: host.$1);
      expect(put.statusCode, 200);
      push.clear();

      final req = await call('POST', '/sessions/PC1/corrections',
          body: {
            'reason': '計錯',
            'proposed': {
              'players': [
                {'key': 'p0', 'name': 'Host', 'net': 20},
                {'key': 'p1', 'name': 'Friend', 'net': 0},
                {'key': 'p2', 'name': 'C', 'net': -10},
                {'key': 'p3', 'name': 'D', 'net': -10},
              ],
              'transfers': [
                {'from': 'p2', 'to': 'p0', 'amount': 10},
                {'from': 'p3', 'to': 'p0', 'amount': 10},
              ],
            },
          },
          token: amy.$1);
      expect(req.statusCode, 201);
      final j = await json(req);
      expect(push.userIdsOfType(ProductPushType.correctionRequested),
          {host.$2});
      expect(
        push
            .ofType(ProductPushType.correctionRequested)
            .first
            .data['correctionId'],
        j['id'],
      );
      expect(push.userIdsOfType(ProductPushType.correctionRequested),
          isNot(contains(amy.$2)));
      expect(push.userIdsOfType(ProductPushType.correctionRequested),
          isNot(contains(stranger.$2)));
    });

    test('deleted session PUT → no push; opt-out skips', () async {
      final host = await register('host4');
      final amy = await register('amy4');
      await befriend(host, 'amy4', amy);
      await registerToken(amy, 'tok-amy-optout0001');

      await call('PUT', '/sessions/PD1',
          body: liveSession(hostId: host.$2, friendId: amy.$2),
          token: host.$1);
      final del = await call('DELETE', '/sessions/PD1', token: host.$1);
      expect(del.statusCode, 200);
      push.clear();

      final again = await call('PUT', '/sessions/PD1',
          body: liveSession(
            hostId: host.$2,
            friendId: amy.$2,
            hands: [oneHand()],
          ),
          token: host.$1);
      expect(again.statusCode, 410);
      expect(push.sent, isEmpty);

      // opt-out
      await call('PUT', '/sessions/PO1',
          body: liveSession(hostId: host.$2, friendId: amy.$2),
          token: host.$1);
      final off = await call('PATCH', '/me',
          body: {'pushEnabled': false}, token: amy.$1);
      expect(off.statusCode, 200);
      final me = await json(await call('GET', '/me', token: amy.$1));
      expect(me['pushEnabled'], isFalse);
      push.clear();
      await call('PUT', '/sessions/PO1',
          body: liveSession(
            hostId: host.$2,
            friendId: amy.$2,
            hands: [oneHand()],
          ),
          token: host.$1);
      expect(push.ofType(ProductPushType.handRecorded), isEmpty);
    });

    test('billing RTDN routes still present (smoke)', () async {
      final r = await call('POST', '/billing/apple/notifications', body: {});
      // 未登入／payload 無效 → 唔係 404（路由仍在）
      expect(r.statusCode, isNot(404));
    });
  });
}
