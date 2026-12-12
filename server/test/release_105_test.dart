// 1.0.5：每個 Premium 功能都由伺服器把關（402）、刪除牌局（枱主先刪得、
// tombstone、410）、剷走 PayMe／FPS（舊 client 照用得）。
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
  late Database db;
  late Handler handler;

  void build({required bool requirePremium}) {
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: Argon2idHasher.fastForTests,
            avatarDir: '${dir.path}/av',
            requirePremium: requirePremium)
        .handler;
  }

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

  Map<String, dynamic> upload(List<String?> ids, {bool live = false}) => {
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
              'userId': i < ids.length ? ids[i] : null,
              'net': [30, -10, -10, -10][i],
              'hu': 0,
              'zimo': 0,
              'chong': 0,
            },
        ],
        'transfers': [],
      };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_105_test');
    db = openServerDb('${dir.path}/s.sqlite');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('Premium 由伺服器把關', () {
    // 全部用 online() 包住嘅 endpoint
    const gated = [
      ('GET', '/users?q=ab'),
      ('GET', '/friends'),
      ('POST', '/friends/request'),
      ('POST', '/friends/accept'),
      ('POST', '/friends/reject'),
      ('POST', '/friends/cancel'),
      ('GET', '/friends/suggestions'),
      ('POST', '/friends/suggestions/x/dismiss'),
      ('POST', '/users/x/block'),
      ('DELETE', '/users/x/block'),
      ('POST', '/me/avatar'),
      ('DELETE', '/me/avatar'),
      ('GET', '/users/x/avatar'),
      ('PUT', '/sessions/s1'),
      ('GET', '/me/sessions'),
      ('GET', '/me/live-sessions'),
      ('GET', '/sessions/s1'),
      ('GET', '/users/x/head-to-head'),
      ('POST', '/users/live-status'),
    ];

    test('免費用戶：每個 Premium endpoint 都 402 PREMIUM_REQUIRED', () async {
      build(requirePremium: true);
      final (t, _) = await register('alice');
      for (final (m, p) in gated) {
        final r = await call(m, p, body: {}, token: t);
        expect(r.statusCode, 402, reason: '$m $p');
        expect((await json(r))['code'], 'PREMIUM_REQUIRED', reason: '$m $p');
      }
      final s = await json(await call('GET', '/billing/status', token: t));
      expect(s['premium'], isFalse);
      expect(s['required'], isTrue);
    });

    test('REQUIRE_PREMIUM=false：人人 Premium，status 話 App 知', () async {
      build(requirePremium: false);
      final (t, _) = await register('alice');
      expect((await call('GET', '/friends', token: t)).statusCode, 200);
      final s = await json(await call('GET', '/billing/status', token: t));
      expect(s['premium'], isTrue);
      expect(s['required'], isFalse);
    });

    test('刪除牌局唔使 Premium（過咗期都清得走）', () async {
      build(requirePremium: true);
      final (t, _) = await register('alice');
      expect((await call('DELETE', '/sessions/abc', token: t)).statusCode, 200);
    });
  });

  group('刪除牌局', () {
    setUp(() => build(requirePremium: false));

    test('唔係枱主 403；枱主刪咗參與者睇唔到、live 位放返、舊上傳 410', () async {
      final a = await register('alice');
      final b = await register('bob');
      await call('POST', '/friends/request',
          body: {'username': 'bob'}, token: a.$1);
      await call('POST', '/friends/accept',
          body: {'userId': a.$2}, token: b.$1);
      expect(
          (await call('PUT', '/sessions/g1',
                  body: upload([a.$2, b.$2], live: true), token: a.$1))
              .statusCode,
          200);
      expect(
          (await json(
              await call('GET', '/me/live-sessions', token: b.$1)))['sessions'],
          hasLength(1));

      final no = await call('DELETE', '/sessions/g1', token: b.$1);
      expect(no.statusCode, 403);
      expect((await json(no))['code'], 'NOT_HOST');
      expect((await call('GET', '/sessions/g1', token: b.$1)).statusCode, 200);

      expect(
          (await call('DELETE', '/sessions/g1', token: a.$1)).statusCode, 200);
      expect((await call('GET', '/sessions/g1', token: b.$1)).statusCode, 404);
      expect(
          (await json(
              await call('GET', '/me/sessions', token: b.$1)))['sessions'],
          isEmpty);
      expect(
          (await json(
              await call('GET', '/me/live-sessions', token: a.$1)))['sessions'],
          isEmpty);
      // live 位已放：開新一場 live 得
      expect(
          (await call('PUT', '/sessions/g2',
                  body: upload([a.$2], live: true), token: a.$1))
              .statusCode,
          200);
      // 另一部機舊嘅上傳：唔會令佢返生
      final again =
          await call('PUT', '/sessions/g1', body: upload([a.$2]), token: a.$1);
      expect(again.statusCode, 410);
      expect((await json(again))['code'], 'SESSION_DELETED');
      // 刪多次都 OK（idempotent），而且唔會洗走已封存嘅 payload
      expect(
          (await call('DELETE', '/sessions/g1', token: a.$1)).statusCode, 200);
      final archived = db.select(
        'SELECT owner_id, deleted_by, title, payload, members_json '
        'FROM deleted_sessions WHERE id = ?',
        ['g1'],
      ).single;
      expect(archived['owner_id'], a.$2);
      expect(archived['deleted_by'], a.$2);
      expect(archived['title'], '週五局');
      expect(archived['payload'], isNotNull);
      expect(jsonDecode(archived['payload'] as String)['title'], '週五局');
      expect(
        jsonDecode(archived['members_json'] as String),
        containsAll([a.$2, b.$2]),
      );
    });

    test('未登入 401；id 唔啱 400', () async {
      final a = await register('alice');
      expect((await call('DELETE', '/sessions/g1')).statusCode, 401);
      expect((await call('DELETE', '/sessions/a%20b', token: a.$1)).statusCode,
          400);
    });

    test('刪帳號：tombstone 唔再連住個人', () async {
      final a = await register('alice');
      await call('DELETE', '/sessions/g9', token: a.$1);
      expect(
          db.select('SELECT owner_id FROM deleted_sessions').single['owner_id'],
          a.$2);
      final r = await call('DELETE', '/me',
          body: {'password': 'pass1234'}, token: a.$1);
      expect(r.statusCode, 200);
      expect(
          db.select('SELECT owner_id FROM deleted_sessions').single['owner_id'],
          '');
    });
  });

  group('PayMe／FPS 已剷走', () {
    setUp(() => build(requirePremium: false));

    test('舊 App 送 payme／fps：200，唔儲、唔回', () async {
      final (t, _) = await register('alice');
      final r = await call('PATCH', '/me',
          body: {'displayName': '阿 A', 'payme': '9123', 'fps': '1'}, token: t);
      expect(r.statusCode, 200);
      final me = await json(await call('GET', '/me', token: t));
      expect(me['displayName'], '阿 A');
      expect(me.containsKey('payme'), isFalse);
      expect(me.containsKey('fps'), isFalse);
    });

    test('舊資料庫遷移：users 冇咗 payme／fps，資料照留', () {
      final path = '${dir.path}/old.sqlite';
      final old = sqlite3.open(path);
      old.execute('CREATE TABLE users (id TEXT PRIMARY KEY, '
          'username TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL, '
          'password_hash TEXT, payme TEXT, fps TEXT, '
          'created_at INTEGER NOT NULL)');
      old.execute("INSERT INTO users (id, username, display_name, payme, fps, "
          "created_at) VALUES ('u1', 'ming', '阿明', '9', '1', 1)");
      old.dispose();
      final db2 = openServerDb(path);
      addTearDown(db2.dispose);
      final cols = [
        for (final r in db2.select('PRAGMA table_info(users)')) r['name']
      ];
      expect(cols, isNot(contains('payme')));
      expect(cols, isNot(contains('fps')));
      expect(
          db2.select('SELECT username FROM users').single['username'], 'ming');
      expect(
          db2.select("SELECT name FROM sqlite_master WHERE name = "
              "'deleted_sessions'"),
          hasLength(1));
    });
  });
}
