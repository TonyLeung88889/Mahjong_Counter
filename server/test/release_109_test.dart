import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/usernames.dart';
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

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj109');
    db = openServerDb('${dir.path}/s.sqlite');
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            requirePremium: false,
            requireVerifiedEmail: true)
        .handler;
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });

  test('DELETE /friends soft-delete；兩邊名單即時冇；可再邀請', () async {
    final a = await register('alice109');
    final b = await register('bob109');
    await call('POST', '/friends/request',
        body: {'username': 'bob109'}, token: a.$1);
    await call('POST', '/friends/accept', body: {'userId': a.$2}, token: b.$1);

    expect(
        ((await json(await call('GET', '/friends', token: a.$1)))['friends']
                as List)
            .length,
        1);

    final del = await call('DELETE', '/friends/${b.$2}', token: a.$1);
    expect(del.statusCode, 204);

    expect((await json(await call('GET', '/friends', token: a.$1)))['friends'],
        isEmpty);
    expect((await json(await call('GET', '/friends', token: b.$1)))['friends'],
        isEmpty);
    expect(
      db.select(
          "SELECT status FROM friends WHERE user_id = ? AND friend_id = ?",
          [a.$2, b.$2]).first['status'],
      'deleted',
    );

    final again = await json(await call('POST', '/friends/request',
        body: {'username': 'bob109'}, token: a.$1));
    expect(again['relation'], 'outgoing');
  });

  test('admin soft-delete：匿名化、釋放 username、好友 soft-delete', () async {
    // 設管理員
    final boss = await register('boss109');
    db.execute("UPDATE users SET role = 'admin' WHERE id = ?", [boss.$2]);
    // 重新登入攞有 admin 嘅 token
    final login = await json(await call('POST', '/login', body: {
      'identifier': 'boss109',
      'password': 'pass1234',
    }));
    final t = login['token'] as String;
    await call('POST', '/admin/reauth',
        body: {'password': 'pass1234'}, token: t);

    final victim = await register('victim109');
    await call('POST', '/friends/request',
        body: {'username': 'victim109'}, token: t);
    await call('POST', '/friends/accept',
        body: {'userId': boss.$2}, token: victim.$1);

    final del = await call('DELETE', '/admin/users/${victim.$2}', token: t);
    expect(del.statusCode, 200, reason: await del.readAsString());

    final row =
        db.select('SELECT * FROM users WHERE id = ?', [victim.$2]).first;
    expect(row['deleted_at'], isNotNull);
    expect(row['display_name'], '已刪除用戶');
    expect(row['email'], isNull);
    expect(usernameTaken(db, 'victim109'), isFalse);

    expect(
      db.select(
          "SELECT status FROM friends WHERE (user_id = ? OR friend_id = ?) "
          "AND status = 'accepted'",
          [victim.$2, victim.$2]),
      isEmpty,
    );

    // username 釋放：可以再註冊
    final again = await register('victim109');
    expect(again.$2, isNot(equals(victim.$2)));
  });

  test('登入失敗訊息係 Email 或密碼錯誤', () async {
    await register('carol109');
    final r = await call('POST', '/login', body: {
      'identifier': 'carol109@example.test', // wrong email
      'password': 'nope',
    });
    expect(r.statusCode, 401);
    expect(jsonDecode(await r.readAsString())['error'], 'Email 或密碼錯誤');
  });


  test('找數上傳小數 transfers（一場淨額比例）唔再 400；settledAt 清 live', () async {
    final a = await register('host109b');
    final b = await register('guest109b');
    await call('POST', '/friends/request',
        body: {'username': 'guest109b'}, token: a.$1);
    await call('POST', '/friends/accept', body: {'userId': a.$2}, token: b.$1);

    final sid = 'sess-settle-109';
    final started = DateTime.now().millisecondsSinceEpoch;
    // 進行中
    final live = await call('PUT', '/sessions/$sid', token: a.$1, body: {
      'title': '找數測試',
      'startedAt': started,
      'live': true,
      'mode': 'hongKong',
      'players': [
        {'key': 'A', 'name': 'A', 'userId': a.$2, 'net': 100},
        {'key': 'B', 'name': 'B', 'userId': b.$2, 'net': 50},
        {'key': 'C', 'name': 'C', 'net': -90},
        {'key': 'D', 'name': 'D', 'net': -60},
      ],
      'transfers': [],
    });
    expect(live.statusCode, 200, reason: await live.readAsString());
    expect(
      db.select('SELECT 1 FROM live_seats WHERE session_id = ?', [sid]),
      isNotEmpty,
    );

    // 找數：App 會送出 double（即使係 60.0）同 1 位小數
    final settledAt = started + 3600000;
    final body = {
      'title': '找數測試',
      'startedAt': started,
      'settledAt': settledAt,
      'mode': 'hongKong',
      'players': [
        {'key': 'A', 'name': 'A', 'userId': a.$2, 'net': 100},
        {'key': 'B', 'name': 'B', 'userId': b.$2, 'net': 50},
        {'key': 'C', 'name': 'C', 'net': -90},
        {'key': 'D', 'name': 'D', 'net': -60},
      ],
      // 模擬 jsonEncode(round1(...))：60.0 → double；另有 33.3
      'transfers': [
        {'from': 'C', 'to': 'A', 'amount': 60.0},
        {'from': 'C', 'to': 'B', 'amount': 30.0},
        {'from': 'D', 'to': 'A', 'amount': 40.0},
        {'from': 'D', 'to': 'B', 'amount': 20.0},
      ],
    };
    // 強制經 JSON round-trip，確保 60.0 變成 double（再現 1.0.9+19 bug）
    final encoded = jsonDecode(jsonEncode(body)) as Map<String, dynamic>;
    expect(encoded['transfers'][0]['amount'], isA<double>());

    final put = await call('PUT', '/sessions/$sid', token: a.$1, body: encoded);
    expect(put.statusCode, 200, reason: await put.readAsString());

    final row =
        db.select('SELECT settled_at, payload FROM game_sessions WHERE id = ?', [
      sid
    ]).first;
    expect(row['settled_at'], settledAt);
    expect(
      db.select('SELECT 1 FROM live_seats WHERE session_id = ?', [sid]),
      isEmpty,
    );
    final payload = jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    expect(payload['live'], isNot(true));
    expect((payload['transfers'] as List).length, 4);

    // 除唔盡嘅 1 位小數
    final sid2 = 'sess-decimal-109';
    final put2 = await call('PUT', '/sessions/$sid2', token: a.$1, body: {
      'title': '小數',
      'startedAt': started,
      'settledAt': settledAt,
      'players': [
        {'key': 'A', 'name': 'A', 'userId': a.$2, 'net': 100},
        {'key': 'B', 'name': 'B', 'net': 50},
        {'key': 'C', 'name': 'C', 'net': -100},
        {'key': 'D', 'name': 'D', 'net': -50},
      ],
      'transfers': [
        {'from': 'C', 'to': 'A', 'amount': 66.7},
        {'from': 'C', 'to': 'B', 'amount': 33.3},
        {'from': 'D', 'to': 'A', 'amount': 33.3},
        {'from': 'D', 'to': 'B', 'amount': 16.7},
      ],
    });
    expect(put2.statusCode, 200, reason: await put2.readAsString());
  });
}
