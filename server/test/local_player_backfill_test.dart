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

  Future<Response> send(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
  }) =>
      Future.value(
        handler(
          Request(
            method,
            Uri.parse('http://localhost$path'),
            headers: {
              if (token != null) 'authorization': 'Bearer $token',
              if (body != null) 'content-type': 'application/json',
            },
            body: body == null ? null : jsonEncode(body),
          ),
        ),
      );

  Future<Map<String, dynamic>> bodyOf(Response res) async =>
      jsonDecode(await res.readAsString()) as Map<String, dynamic>;

  Future<({String id, String token})> register(String username) async {
    final res = await send('POST', '/register', body: {
      'username': username,
      'password': 'pass1234',
      'displayName': username,
      'email': testEmail(username),
    });
    expect(res.statusCode, 200);
    final j = await bodyOf(res);
    final token = j['token'] as String;
    final verify = await send('POST', '/me/email/verify',
        token: token, body: {'code': mail.codeFor(testEmail(username))});
    expect(verify.statusCode, 200);
    return (
      id: (j['user'] as Map)['id'] as String,
      token: token,
    );
  }

  Future<void> makeFriends(
    ({String id, String token}) a,
    ({String id, String token}) b,
    String bUsername,
  ) async {
    expect(
      (await send('POST', '/friends/request',
              token: a.token, body: {'username': bUsername}))
          .statusCode,
      200,
    );
    expect(
      (await send('POST', '/friends/accept',
              token: b.token, body: {'userId': a.id}))
          .statusCode,
      200,
    );
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_backfill_test');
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

  test('已找數牌局補連本機玩家 userId（含改名同步）：對方即時見到未註冊前紀錄；改銀碼／改統計／拆連／頂替／非好友皆被擋',
      () async {
    final host = await register('host1');
    final settledPayload = {
      'title': '未註冊前麻雀局',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'mode': 'hongKong',
      'players': [
        {
          'key': 'p-host',
          'name': 'host1',
          'userId': host.id,
          'net': 120,
          'hu': 2,
          'zimo': 1,
          'chong': 0,
        },
        {
          'key': 'p-ming',
          'name': '阿明',
          'userId': null,
          'net': -120,
          'hu': 0,
          'zimo': 0,
          'chong': 2,
        },
      ],
      'transfers': [
        {'from': 'p-ming', 'to': 'p-host', 'amount': 120},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host1'},
          {'id': 'p-ming', 'name': '阿明'},
        ],
        'hands': <Object>[],
      },
    };

    // 1. 對方未註冊前，枱主先上傳已找數牌局（阿明 userId == null）
    final first = await send(
      'PUT',
      '/sessions/sess-backfill-1',
      token: host.token,
      body: settledPayload,
    );
    expect(first.statusCode, 200);

    // 2. 之後阿明註冊帳號，但未加好友前唔准直接補連（403）
    final ming = await register('aming');
    final linkedPayload = {
      ...settledPayload,
      'players': [
        {
          'key': 'p-host',
          'name': 'host1',
          'userId': host.id,
          'net': 120,
          'hu': 2,
          'zimo': 1,
          'chong': 0,
        },
        {
          'key': 'p-ming',
          'name': 'aming',
          'userId': ming.id,
          'net': -120,
          'hu': 0,
          'zimo': 0,
          'chong': 2,
        },
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host1'},
          {'id': 'p-ming', 'name': 'aming'},
        ],
        'hands': <Object>[],
      },
    };
    final notFriend = await send(
      'PUT',
      '/sessions/sess-backfill-1',
      token: host.token,
      body: linkedPayload,
    );
    expect(notFriend.statusCode, 403);

    // 成為好友前，阿明睇唔到呢場
    await makeFriends(host, ming, 'aming');
    final before = await bodyOf(
      await send('GET', '/me/sessions', token: ming.token),
    );
    expect((before['sessions'] as List), isEmpty);

    // 3. 成為好友後，枱主連結本機玩家並重新上傳（阿明由 null 補連至 ming.id，同步顯示名亦應成功）
    final second = await send(
      'PUT',
      '/sessions/sess-backfill-1',
      token: host.token,
      body: linkedPayload,
    );
    expect(second.statusCode, 200);

    // 阿明帳號即時見到未註冊前嘅紀錄
    final after = await bodyOf(
      await send('GET', '/me/sessions', token: ming.token),
    );
    final sessions = after['sessions'] as List;
    expect(sessions, hasLength(1));
    expect((sessions.first as Map)['id'], 'sess-backfill-1');

    // 4. 嘗試順便改銀碼 → 409 SESSION_LOCKED
    final tamperedNet = {
      ...linkedPayload,
      'players': [
        {
          'key': 'p-host',
          'name': 'host1',
          'userId': host.id,
          'net': 200,
          'hu': 2,
          'zimo': 1,
          'chong': 0,
        },
        {
          'key': 'p-ming',
          'name': 'aming',
          'userId': ming.id,
          'net': -200,
          'hu': 0,
          'zimo': 0,
          'chong': 2,
        },
      ],
    };
    expect(
      (await send('PUT', '/sessions/sess-backfill-1',
              token: host.token, body: tamperedNet))
          .statusCode,
      409,
    );

    // 5. 嘗試改糊數／銃數 → 409 SESSION_LOCKED
    final tamperedStats = {
      ...linkedPayload,
      'players': [
        {
          'key': 'p-host',
          'name': 'host1',
          'userId': host.id,
          'net': 120,
          'hu': 5,
          'zimo': 1,
          'chong': 0,
        },
        {
          'key': 'p-ming',
          'name': 'aming',
          'userId': ming.id,
          'net': -120,
          'hu': 0,
          'zimo': 0,
          'chong': 2,
        },
      ],
    };
    expect(
      (await send('PUT', '/sessions/sess-backfill-1',
              token: host.token, body: tamperedStats))
          .statusCode,
      409,
    );

    // 6. 嘗試拆走已連結嘅 userId（改回 null）→ 409 SESSION_LOCKED
    expect(
      (await send('PUT', '/sessions/sess-backfill-1',
              token: host.token, body: settledPayload))
          .statusCode,
      409,
    );

    // 7. 嘗試頂替已連結嘅 userId → 409 SESSION_LOCKED
    final other = await register('otheruser');
    await makeFriends(host, other, 'otheruser');
    final hijack = {
      ...linkedPayload,
      'players': [
        {
          'key': 'p-host',
          'name': 'host1',
          'userId': host.id,
          'net': 120,
          'hu': 2,
          'zimo': 1,
          'chong': 0,
        },
        {
          'key': 'p-ming',
          'name': 'aming',
          'userId': other.id,
          'net': -120,
          'hu': 0,
          'zimo': 0,
          'chong': 2,
        },
      ],
    };
    expect(
      (await send('PUT', '/sessions/sess-backfill-1',
              token: host.token, body: hijack))
          .statusCode,
      409,
    );
  });

  test('有中途換人（swaps）嘅已找數牌局：補連入替本機玩家並同步顯示名都成功（200）', () async {
    final host = await register('host2');
    final basePayload = {
      'title': '換人牌局',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'mode': 'hongKong',
      'players': [
        {'key': 'p-host', 'name': 'host2', 'userId': host.id, 'net': 60},
        {'key': 'p-out', 'name': '玩家2', 'userId': null, 'net': -20},
        {'key': 'p-in', 'name': '阿強', 'userId': null, 'net': -40},
        {'key': 'p-3', 'name': '玩家3', 'userId': null, 'net': 0},
        {'key': 'p-4', 'name': '玩家4', 'userId': null, 'net': 0},
      ],
      'transfers': [
        {'from': 'p-out', 'to': 'p-host', 'amount': 20},
        {'from': 'p-in', 'to': 'p-host', 'amount': 40},
      ],
      'swaps': [
        {'afterHand': 2, 'seat': 1, 'out': 'p-out', 'in': 'p-in'},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host2'},
          {'id': 'p-out', 'name': '玩家2'},
          {'id': 'p-3', 'name': '玩家3'},
          {'id': 'p-4', 'name': '玩家4'},
        ],
        'hands': <Object>[],
        'swaps': [
          {
            'afterHand': 2,
            'seq': 0,
            'seat': 1,
            'out': {'id': 'p-out', 'name': '玩家2'},
            'in': {'id': 'p-in', 'name': '阿強'},
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-swap-backfill',
              token: host.token, body: basePayload))
          .statusCode,
      200,
    );

    final keung = await register('akeung');
    await makeFriends(host, keung, 'akeung');

    final updatedPayload = {
      ...basePayload,
      'players': [
        {'key': 'p-host', 'name': 'host2', 'userId': host.id, 'net': 60},
        {'key': 'p-out', 'name': '玩家2', 'userId': null, 'net': -20},
        {'key': 'p-in', 'name': 'akeung', 'userId': keung.id, 'net': -40},
        {'key': 'p-3', 'name': '玩家3', 'userId': null, 'net': 0},
        {'key': 'p-4', 'name': '玩家4', 'userId': null, 'net': 0},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host2'},
          {'id': 'p-out', 'name': '玩家2'},
          {'id': 'p-3', 'name': '玩家3'},
          {'id': 'p-4', 'name': '玩家4'},
        ],
        'hands': <Object>[],
        'swaps': [
          {
            'afterHand': 2,
            'seq': 0,
            'seat': 1,
            'out': {'id': 'p-out', 'name': '玩家2'},
            'in': {'id': 'p-in', 'name': 'akeung'},
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-swap-backfill',
              token: host.token, body: updatedPayload))
          .statusCode,
      200,
    );

    final keungSessions = await bodyOf(
      await send('GET', '/me/sessions', token: keung.token),
    );
    expect(
      (keungSessions['sessions'] as List).map((s) => (s as Map)['id']),
      contains('sess-swap-backfill'),
    );
  });

  test('已找數牌局合併未連結本機玩家至已連結好友 local key（oldKey → newKey）成功；改數或頂替仍回 409',
      () async {
    final host = await register('host3');
    final friend = await register('friend1234');
    final other = await register('other1234');
    await makeFriends(host, friend, 'friend1234');
    await makeFriends(host, other, 'other1234');

    final initialPayload = {
      'title': '合併測試局',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'mode': 'hongKong',
      'players': [
        {
          'key': 'p-host',
          'name': 'host3',
          'userId': host.id,
          'net': -12,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': 'p-old-local',
          'name': '1234',
          'userId': null,
          'net': 12,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
      ],
      'transfers': [
        {'from': 'p-host', 'to': 'p-old-local', 'amount': 12},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host3'},
          {'id': 'p-old-local', 'name': '1234'},
        ],
        'hands': [
          {
            'index': 0,
            'type': 'discard',
            'winnerIds': ['p-old-local'],
            'discarderId': 'p-host',
            'deltas': [
              {'playerId': 'p-old-local', 'amount': 12, 'hu': 1},
              {'playerId': 'p-host', 'amount': -12, 'chong': 1},
            ],
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-merge-key',
              token: host.token, body: initialPayload))
          .statusCode,
      200,
    );

    // 1. 合法合併：p-old-local (userId: null) → p-existing-friend (userId: friend.id)
    final mergedPayload = {
      ...initialPayload,
      'players': [
        {
          'key': 'p-host',
          'name': 'host3',
          'userId': host.id,
          'net': -12,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': 'p-existing-friend',
          'name': 'friend1234',
          'userId': friend.id,
          'net': 12,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
      ],
      'transfers': [
        {'from': 'p-host', 'to': 'p-existing-friend', 'amount': 12},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host3'},
          {'id': 'p-existing-friend', 'name': 'friend1234'},
        ],
        'hands': [
          {
            'index': 0,
            'type': 'discard',
            'winnerIds': ['p-existing-friend'],
            'discarderId': 'p-host',
            'deltas': [
              {'playerId': 'p-existing-friend', 'amount': 12, 'hu': 1},
              {'playerId': 'p-host', 'amount': -12, 'chong': 1},
            ],
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-merge-key',
              token: host.token, body: mergedPayload))
          .statusCode,
      200,
    );

    final friendSessions = await bodyOf(
      await send('GET', '/me/sessions', token: friend.token),
    );
    expect(
      (friendSessions['sessions'] as List).map((s) => (s as Map)['id']),
      contains('sess-merge-key'),
    );

    // 2. 企圖改動銀碼 → 409 SESSION_LOCKED
    final tamperedNet = {
      ...mergedPayload,
      'players': [
        {
          'key': 'p-host',
          'name': 'host3',
          'userId': host.id,
          'net': -24,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': 'p-existing-friend',
          'name': 'friend1234',
          'userId': friend.id,
          'net': 24,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
      ],
    };
    final tamperedRes = await send('PUT', '/sessions/sess-merge-key',
        token: host.token, body: tamperedNet);
    expect(tamperedRes.statusCode, 409);
    expect((await bodyOf(tamperedRes))['code'], 'SESSION_LOCKED');

    // 3. 已連結後再企圖改 key 並頂替為其他好友 → 409 SESSION_LOCKED
    final hijackMerged = {
      ...mergedPayload,
      'players': [
        {
          'key': 'p-host',
          'name': 'host3',
          'userId': host.id,
          'net': -12,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': 'p-other-friend',
          'name': 'other1234',
          'userId': other.id,
          'net': 12,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
      ],
      'transfers': [
        {'from': 'p-host', 'to': 'p-other-friend', 'amount': 12},
      ],
    };
    final hijackRes = await send('PUT', '/sessions/sess-merge-key',
        token: host.token, body: hijackMerged);
    expect(hijackRes.statusCode, 409);
    expect((await bodyOf(hijackRes))['code'], 'SESSION_LOCKED');
  });

  test('已找數牌局：枱主重登／換機後自身 local key 變更（同一 userId）同時補連好友亦成功（200）',
      () async {
    final host = await register('host4');
    final friend = await register('friend4');
    await makeFriends(host, friend, 'friend4');

    final initialPayload = {
      'title': '重登補連局',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'mode': 'hongKong',
      'players': [
        {
          'key': 'old-host-me',
          'name': 'host4',
          'userId': host.id,
          'net': -4,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': 'old-local-friend',
          'name': '補連',
          'userId': null,
          'net': 4,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
      ],
      'transfers': [
        {'from': 'old-host-me', 'to': 'old-local-friend', 'amount': 4},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'old-host-me', 'name': 'host4'},
          {'id': 'old-local-friend', 'name': '補連'},
        ],
        'hands': [
          {
            'index': 0,
            'type': 'discard',
            'winnerIds': ['old-local-friend'],
            'discarderId': 'old-host-me',
            'deltas': [
              {'playerId': 'old-local-friend', 'amount': 4, 'hu': 1},
              {'playerId': 'old-host-me', 'amount': -4, 'chong': 1},
            ],
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-relogin-backfill',
              token: host.token, body: initialPayload))
          .statusCode,
      200,
    );

    // 枱主重登後 local key 由 old-host-me 變成 new-host-me（同一 userId），
    // 同時將 old-local-friend 補連並合併為 existing-friend-key
    final afterReloginPayload = {
      ...initialPayload,
      'players': [
        {
          'key': 'new-host-me',
          'name': 'host4',
          'userId': host.id,
          'net': -4,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': 'existing-friend-key',
          'name': 'friend4',
          'userId': friend.id,
          'net': 4,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
      ],
      'transfers': [
        {'from': 'new-host-me', 'to': 'existing-friend-key', 'amount': 4},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'new-host-me', 'name': 'host4'},
          {'id': 'existing-friend-key', 'name': 'friend4'},
        ],
        'hands': [
          {
            'index': 0,
            'type': 'discard',
            'winnerIds': ['existing-friend-key'],
            'discarderId': 'new-host-me',
            'deltas': [
              {'playerId': 'existing-friend-key', 'amount': 4, 'hu': 1},
              {'playerId': 'new-host-me', 'amount': -4, 'chong': 1},
            ],
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-relogin-backfill',
              token: host.token, body: afterReloginPayload))
          .statusCode,
      200,
    );

    final friendSessions = await bodyOf(
      await send('GET', '/me/sessions', token: friend.token),
    );
    expect(
      (friendSessions['sessions'] as List).map((s) => (s as Map)['id']),
      contains('sess-relogin-backfill'),
    );
  });

  test('已找數牌局合併本機玩家後 hands[*].x 依 playerId 排序位置改變亦成功（200）',
      () async {
    final host = await register('host5');
    final friend = await register('friend5');
    await makeFriends(host, friend, 'friend5');

    final initialPayload = {
      'title': '結一1220K',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'mode': 'hongKong',
      'players': [
        {
          'key': 'be06-host',
          'name': 'host5',
          'userId': host.id,
          'net': -8,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': '6d59-local',
          'name': '補連1220K',
          'userId': null,
          'net': 8,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
        {'key': '1e3d-a', 'name': '甲', 'userId': null, 'net': 0},
        {'key': '6eb5-b', 'name': '乙', 'userId': null, 'net': 0},
      ],
      'transfers': [
        {'from': 'be06-host', 'to': '6d59-local', 'amount': 8},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'be06-host', 'name': 'host5'},
          {'id': '6d59-local', 'name': '補連1220K'},
          {'id': '1e3d-a', 'name': '甲'},
          {'id': '6eb5-b', 'name': '乙'},
        ],
        'hands': [
          {
            'i': 1,
            't': 'discard',
            'w': ['6d59-local'],
            'd': 'be06-host',
            'f': 3,
            'x': [
              ['1e3d-a', 0, 0, 0, 0],
              ['6d59-local', 8, 1, 0, 0],
              ['6eb5-b', 0, 0, 0, 0],
              ['be06-host', -8, 0, 1, 0],
            ],
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-uuid-order',
              token: host.token, body: initialPayload))
          .statusCode,
      200,
    );

    final mergedPayload = {
      ...initialPayload,
      'players': [
        {
          'key': 'be06-host',
          'name': 'host5',
          'userId': host.id,
          'net': -8,
          'hu': 0,
          'zimo': 0,
          'chong': 1,
        },
        {
          'key': 'b383-friend',
          'name': 'friend5',
          'userId': friend.id,
          'net': 8,
          'hu': 1,
          'zimo': 0,
          'chong': 0,
        },
        {'key': '1e3d-a', 'name': '甲', 'userId': null, 'net': 0},
        {'key': '6eb5-b', 'name': '乙', 'userId': null, 'net': 0},
      ],
      'transfers': [
        {'from': 'be06-host', 'to': 'b383-friend', 'amount': 8},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'be06-host', 'name': 'host5'},
          {'id': 'b383-friend', 'name': 'friend5'},
          {'id': '1e3d-a', 'name': '甲'},
          {'id': '6eb5-b', 'name': '乙'},
        ],
        'hands': [
          {
            'i': 1,
            't': 'discard',
            'w': ['b383-friend'],
            'd': 'be06-host',
            'f': 3,
            'x': [
              ['1e3d-a', 0, 0, 0, 0],
              ['6eb5-b', 0, 0, 0, 0],
              ['b383-friend', 8, 1, 0, 0],
              ['be06-host', -8, 0, 1, 0],
            ],
          },
        ],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-uuid-order',
              token: host.token, body: mergedPayload))
          .statusCode,
      200,
    );

    final friendSessions = await bodyOf(
      await send('GET', '/me/sessions', token: friend.token),
    );
    expect(
      (friendSessions['sessions'] as List).map((s) => (s as Map)['id']),
      contains('sess-uuid-order'),
    );
  });

  test('已結德州局合併本機玩家（game.poker remapped 或舊版未 remap 殘留舊 id 自動修復）成功；改籌碼仍回 409',
      () async {
    final host = await register('host6');
    final friend = await register('friend6');
    await makeFriends(host, friend, 'friend6');

    final initialPokerPayload = {
      'title': '已結德州1220U',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'mode': 'poker',
      'players': [
        {
          'key': 'p-host',
          'name': 'host6',
          'userId': host.id,
          'net': 10,
        },
        {
          'key': 'p-local-poker',
          'name': '補連德州1220U',
          'userId': null,
          'net': -10,
        },
      ],
      'transfers': [
        {'from': 'p-local-poker', 'to': 'p-host', 'amount': 10},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host6'},
          {'id': 'p-local-poker', 'name': '補連德州1220U'},
        ],
        'hands': <Object>[],
        'extras': [
          {
            'afterHand': 0,
            'seq': 0,
            'kind': 'settleAdjust',
            'actorId': 'p-host',
            'deltas': [
              {'playerId': 'p-host', 'amount': 10},
              {'playerId': 'p-local-poker', 'amount': -10},
            ],
          },
        ],
        'poker': {
          'chips': {'p-host': 1100, 'p-local-poker': 900},
          'moneyIn': {'p-host': 100, 'p-local-poker': 100},
          'buttonIndex': 0,
          'handInProgress': false,
        },
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-poker-autoheal',
              token: host.token, body: initialPokerPayload))
          .statusCode,
      200,
    );

    // 1. 自動修復情境：舊版 client 合併後 players/transfers/extras 已改去 p-friend-existing，
    // 但 game.poker 仲留住舊 p-local-poker → 伺服器應接受並即時同步畀 friend6（200）
    final stalePokerMerged = {
      ...initialPokerPayload,
      'players': [
        {'key': 'p-host', 'name': 'host6', 'userId': host.id, 'net': 10},
        {
          'key': 'p-friend-existing',
          'name': 'friend6',
          'userId': friend.id,
          'net': -10,
        },
      ],
      'transfers': [
        {'from': 'p-friend-existing', 'to': 'p-host', 'amount': 10},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p-host', 'name': 'host6'},
          {'id': 'p-friend-existing', 'name': 'friend6'},
        ],
        'hands': <Object>[],
        'extras': [
          {
            'afterHand': 0,
            'seq': 0,
            'kind': 'settleAdjust',
            'actorId': 'p-host',
            'deltas': [
              {'playerId': 'p-friend-existing', 'amount': -10},
              {'playerId': 'p-host', 'amount': 10},
            ],
          },
        ],
        'poker': {
          'chips': {'p-host': 1100, 'p-local-poker': 900},
          'moneyIn': {'p-host': 100, 'p-local-poker': 100},
          'buttonIndex': 0,
          'handInProgress': false,
        },
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-poker-autoheal',
              token: host.token, body: stalePokerMerged))
          .statusCode,
      200,
    );

    final friendSessions = await bodyOf(
      await send('GET', '/me/sessions', token: friend.token),
    );
    expect(
      (friendSessions['sessions'] as List).map((s) => (s as Map)['id']),
      contains('sess-poker-autoheal'),
    );

    // 2. 新版 client：game.poker 已 remap 且 map key 順序唔同 → 200
    expect(
      (await send('PUT', '/sessions/sess-poker-remapped',
              token: host.token, body: initialPokerPayload))
          .statusCode,
      200,
    );
    final remappedPokerPayload = {
      ...stalePokerMerged,
      'game': {
        ...(stalePokerMerged['game'] as Map<String, dynamic>),
        'poker': {
          'moneyIn': {'p-friend-existing': 100, 'p-host': 100},
          'chips': {'p-friend-existing': 900, 'p-host': 1100},
          'handInProgress': false,
          'buttonIndex': 0,
        },
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-poker-remapped',
              token: host.token, body: remappedPokerPayload))
          .statusCode,
      200,
    );

    // 3. 嘗試篡改 game.poker 入面嘅籌碼數 → 依然嚴格 409 SESSION_LOCKED
    final tamperedPoker = {
      ...remappedPokerPayload,
      'game': {
        ...(remappedPokerPayload['game'] as Map<String, dynamic>),
        'poker': {
          'moneyIn': {'p-friend-existing': 100, 'p-host': 100},
          'chips': {'p-friend-existing': 800, 'p-host': 1200},
          'handInProgress': false,
          'buttonIndex': 0,
        },
      },
    };
    final tamperedRes = await send('PUT', '/sessions/sess-poker-remapped',
        token: host.token, body: tamperedPoker);
    expect(tamperedRes.statusCode, 409);
    expect((await bodyOf(tamperedRes))['code'], 'SESSION_LOCKED');
  });

  test('5人以上直接補錄麻雀局（0鋪已找數、無 swaps）允許上傳同步；有實際鋪數但缺 swaps 仍回 400',
      () async {
    final host = await register('host_bf5');
    final friend = await register('friend_bf5');
    await makeFriends(host, friend, 'friend_bf5');

    final directBackfill5 = {
      'title': '全日局5人補錄',
      'startedAt': 1700000000000,
      'settledAt': 1700000000000,
      'mode': 'hongKong',
      'players': [
        {'key': 'p1', 'name': 'host_bf5', 'userId': host.id, 'net': 40},
        {'key': 'p2', 'name': 'friend_bf5', 'userId': friend.id, 'net': -10},
        {'key': 'p3', 'name': '甲', 'userId': null, 'net': -10},
        {'key': 'p4', 'name': '乙', 'userId': null, 'net': -10},
        {'key': 'p5', 'name': '丙', 'userId': null, 'net': -10},
      ],
      'transfers': [
        {'from': 'p2', 'to': 'p1', 'amount': 10},
        {'from': 'p3', 'to': 'p1', 'amount': 10},
        {'from': 'p4', 'to': 'p1', 'amount': 10},
        {'from': 'p5', 'to': 'p1', 'amount': 10},
      ],
      'game': {
        'v': 1,
        'players': [
          {'id': 'p1', 'name': 'host_bf5'},
          {'id': 'p2', 'name': 'friend_bf5'},
          {'id': 'p3', 'name': '甲'},
          {'id': 'p4', 'name': '乙'},
          {'id': 'p5', 'name': '丙'},
        ],
        'hands': <Object>[],
        'extras': [
          {
            'afterHand': 0,
            'seq': 0,
            'kind': 'settleAdjust',
            'actorId': 'p1',
            'deltas': [
              {'playerId': 'p1', 'amount': 40},
              {'playerId': 'p2', 'amount': -10},
              {'playerId': 'p3', 'amount': -10},
              {'playerId': 'p4', 'amount': -10},
              {'playerId': 'p5', 'amount': -10},
            ],
          },
        ],
      },
    };
    final ok = await send(
      'PUT',
      '/sessions/sess-direct-bf5',
      token: host.token,
      body: directBackfill5,
    );
    expect(ok.statusCode, 200);

    final friendSessions = await bodyOf(
      await send('GET', '/me/sessions', token: friend.token),
    );
    expect(
      (friendSessions['sessions'] as List).map((s) => (s as Map)['id']),
      contains('sess-direct-bf5'),
    );

    final withHandsNoSwap = {
      ...directBackfill5,
      'game': {
        ...(directBackfill5['game'] as Map<String, dynamic>),
        'hands': [
          {
            'i': 1,
            't': 'discard',
            'w': ['p1'],
            'd': 'p2',
            'f': 3,
            'x': [
              ['p1', 10, 1, 0, 0],
              ['p2', -10, 0, 1, 0],
            ],
          },
        ],
      },
    };
    final bad = await send(
      'PUT',
      '/sessions/sess-hands-noswap',
      token: host.token,
      body: withHandsNoSwap,
    );
    expect(bad.statusCode, 400);
    expect((await bodyOf(bad))['error'], contains('換人'));
  });

  test('已找數牌局純改牌局名稱（title 同 game.title）允許重新上傳（200）；同步改銀碼仍回 409',
      () async {
    final host = await register('host_rename');
    final settledPayload = {
      'title': '舊牌局名',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'mode': 'hongKong',
      'players': [
        {'key': 'p1', 'name': 'host_rename', 'userId': host.id, 'net': 20},
        {'key': 'p2', 'name': '對手', 'userId': null, 'net': -20},
      ],
      'transfers': [
        {'from': 'p2', 'to': 'p1', 'amount': 20},
      ],
      'game': {
        'v': 1,
        'title': '舊牌局名',
        'players': [
          {'id': 'p1', 'name': 'host_rename'},
          {'id': 'p2', 'name': '對手'},
        ],
        'hands': <Object>[],
      },
    };
    expect(
      (await send('PUT', '/sessions/sess-rename-settled',
              token: host.token, body: settledPayload))
          .statusCode,
      200,
    );

    final renamedPayload = {
      ...settledPayload,
      'title': '新牌局名',
      'game': {
        ...(settledPayload['game'] as Map<String, dynamic>),
        'title': '新牌局名',
      },
    };
    final ok = await send(
      'PUT',
      '/sessions/sess-rename-settled',
      token: host.token,
      body: renamedPayload,
    );
    expect(ok.statusCode, 200);

    final fetched = await bodyOf(
      await send('GET', '/sessions/sess-rename-settled', token: host.token),
    );
    expect(fetched['title'], '新牌局名');

    final renamedAndTampered = {
      ...renamedPayload,
      'players': [
        {'key': 'p1', 'name': 'host_rename', 'userId': host.id, 'net': 50},
        {'key': 'p2', 'name': '對手', 'userId': null, 'net': -50},
      ],
    };
    final bad = await send(
      'PUT',
      '/sessions/sess-rename-settled',
      token: host.token,
      body: renamedAndTampered,
    );
    expect(bad.statusCode, 409);
    expect((await bodyOf(bad))['code'], 'SESSION_LOCKED');
  });
}
