// 管理員後台：角色只喺伺服器、非管理員 404、敏感操作要再輸入密碼、
// 操作紀錄只可以加、手動 Premium、資料庫工具、密碼一律 Argon2id。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/admin/admin_accounts.dart';
import 'package:mahjong_server/admin/db_console.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/billing/entitlements.dart';
import 'package:mahjong_server/billing/store_clients.dart';
import 'package:mahjong_server/db.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

class FakePlay implements PlayStoreClient {
  final subs = <String, StoreSubscription>{};
  @override
  bool get configured => true;
  @override
  Future<StoreSubscription> fetch(String token) async =>
      subs[token] ?? (throw StoreException('x', notFound: true));
}

StoreSubscription playSub(String token, DateTime expires,
        {String? account,
        SubscriptionStatus status = SubscriptionStatus.active}) =>
    StoreSubscription(
      platform: 'google',
      productId: premiumProductId,
      originalTransactionId: token,
      purchaseToken: token,
      expiresAt: expires,
      status: status,
      accountToken: account,
    );

const hasher = Argon2idHasher.fastForTests;
const adminPass = 'boss-password-1234';

void main() {
  final mail = CapturingMailer();
  late Directory dir;
  late Database db;
  late Handler handler;
  late DateTime now;
  late FakePlay play;
  late String dbPath;
  final logs = <String>[];

  void build({bool requirePremium = true}) {
    handler = Api(db,
            mailer: mail,
            limits: AbuseLimits.relaxed,
            passwordHasher: hasher,
            avatarDir: '${dir.path}/av',
            clock: () => now,
            playStore: play,
            requirePremium: requirePremium,
            dbPath: dbPath)
        .handler;
  }

  // 截住 logRequests 等 print，檢查冇明文密碼
  Future<Response> call(String method, String path,
          {Object? body, String? token}) =>
      runZoned(
        () => Future.sync(() => handler(Request(
              method,
              Uri.parse('http://localhost$path'),
              body: body == null ? null : jsonEncode(body),
              headers: {if (token != null) 'authorization': 'Bearer $token'},
            ))),
        zoneSpecification:
            ZoneSpecification(print: (_, __, ___, line) => logs.add(line)),
      );
  Future<Map<String, dynamic>> json(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;
  Future<(String, String)> register(String name,
      {String password = 'pass1234', bool verify = true}) async {
    final j = await json(await call('POST', '/register', body: {
      'username': name,
      'password': password,
      'email': testEmail(name),
    }));
    final token = j['token'] as String;
    if (verify) {
      await call('POST', '/me/email/verify',
          body: {'code': mail.codeFor(testEmail(name))}, token: token);
    }
    return (token, (j['user'] as Map)['id'] as String);
  }

  Future<(String, String)> boss() async {
    final b = await register('boss', password: adminPass);
    expect(AdminAccounts(db, hasher).grant('boss'), isTrue);
    return b;
  }

  Future<void> reauth(String token) async {
    final r = await call('POST', '/admin/reauth',
        body: {'password': adminPass}, token: token);
    expect(r.statusCode, 200);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_admin_test');
    dbPath = '${dir.path}/s.sqlite';
    db = openServerDb(dbPath);
    now = DateTime.now();
    play = FakePlay();
    logs.clear();
    build();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  // 全部 /admin/* 路（有參數嘅用假值）
  const routes = [
    ('POST', '/admin/reauth'),
    ('GET', '/admin/overview'),
    ('POST', '/admin/settings/premium-required'),
    ('GET', '/admin/users'),
    ('GET', '/admin/users/x'),
    ('POST', '/admin/users/x/premium'),
    ('POST', '/admin/users/x/verify-email'),
    ('POST', '/admin/users/x/logout-all'),
    ('POST', '/admin/users/x/reset-password'),
    ('POST', '/admin/users/x/disable'),
    ('DELETE', '/admin/users/x'),
    ('GET', '/admin/sessions'),
    ('GET', '/admin/sessions/x'),
    ('DELETE', '/admin/sessions/x'),
    ('POST', '/admin/sessions/x/restore'),
    ('POST', '/admin/sessions/x/release-lock'),
    ('GET', '/admin/groups'),
    ('GET', '/admin/groups/x'),
    ('PATCH', '/admin/groups/x'),
    ('DELETE', '/admin/groups/x'),
    ('GET', '/admin/entitlements'),
    ('GET', '/admin/db/tables'),
    ('GET', '/admin/db/tables/users/rows'),
    ('GET', '/admin/db/tables/users/rows/1'),
    ('PATCH', '/admin/db/tables/users/rows/1'),
    ('DELETE', '/admin/db/tables/users/rows/1'),
    ('POST', '/admin/db/query'),
    ('POST', '/admin/db/execute'),
    ('GET', '/admin/backups'),
    ('POST', '/admin/backups'),
    ('GET', '/admin/backups/server-20260101-000000.sqlite'),
    ('GET', '/admin/audit'),
  ];

  group('權限', () {
    test('非管理員、未登入、未驗證電郵嘅管理員、停用咗：每條 /admin 路都 404（同冇呢條路一樣）', () async {
      final (user, _) = await register('alice');
      final (unverified, _) = await register('carol', verify: false);
      AdminAccounts(db, hasher).grant('carol');
      final missing = await call('GET', '/admin/nope', token: user);
      final missingBody = await missing.readAsString();
      for (final (m, p) in routes) {
        for (final t in [null, user, unverified]) {
          final r = await call(m, p, body: {}, token: t);
          expect(r.statusCode, 404, reason: '$m $p');
          expect(await r.readAsString(), missingBody, reason: '$m $p');
        }
      }
      // /me 冇 role
      expect(
          (await json(await call('GET', '/me', token: user)))['role'], isNull);
    });

    test('管理員：/me 有 role=admin；收返角色即刻 404', () async {
      final (t, _) = await boss();
      expect((await json(await call('GET', '/me', token: t)))['role'], 'admin');
      expect((await call('GET', '/admin/overview', token: t)).statusCode, 200);
      AdminAccounts(db, hasher).revoke('boss');
      expect((await call('GET', '/admin/overview', token: t)).statusCode, 404);
      expect((await json(await call('GET', '/me', token: t)))['role'], isNull);
    });

    test('App 改唔到角色：PATCH /me 帶 role 冇用', () async {
      final (t, _) = await register('alice');
      await call('PATCH', '/me', body: {'role': 'admin'}, token: t);
      expect((await call('GET', '/admin/overview', token: t)).statusCode, 404);
    });
  });

  group('再輸入密碼', () {
    const sensitive = [
      ('POST', '/admin/users/x/premium'),
      ('DELETE', '/admin/users/x'),
      ('DELETE', '/admin/sessions/x'),
      ('POST', '/admin/sessions/x/restore'),
      ('PATCH', '/admin/groups/x'),
      ('DELETE', '/admin/groups/x'),
      ('PATCH', '/admin/db/tables/users/rows/1'),
      ('DELETE', '/admin/db/tables/users/rows/1'),
      ('POST', '/admin/db/execute'),
      ('GET', '/admin/backups/server-20260101-000000.sqlite'),
    ];

    test('未再驗證 403；密碼錯 401；啱咗 5 分鐘內得；過咗又要', () async {
      final (t, _) = await boss();
      for (final (m, p) in sensitive) {
        final r = await call(m, p, body: {}, token: t);
        expect(r.statusCode, 403, reason: '$m $p');
        expect((await json(r))['code'], 'REAUTH_REQUIRED');
      }
      final bad = await call('POST', '/admin/reauth',
          body: {'password': 'wrong'}, token: t);
      expect(bad.statusCode, 401);
      await reauth(t);
      for (final (m, p) in sensitive) {
        final r = await call(m, p, body: {}, token: t);
        expect(r.statusCode, isNot(403), reason: '$m $p');
      }
      now = now.add(adminReauthWindow + const Duration(seconds: 1));
      final r = await call('POST', '/admin/db/execute', body: {}, token: t);
      expect(r.statusCode, 403);
    });

    test('再驗證只對嗰部機（token）有效', () async {
      final (t, _) = await boss();
      await reauth(t);
      final other = await json(await call('POST', '/login',
          body: {'username': 'boss', 'password': adminPass}));
      final r = await call('POST', '/admin/db/execute',
          body: {}, token: other['token'] as String);
      expect(r.statusCode, 403);
    });
  });

  group('手動 Premium', () {
    test('REQUIRE_PREMIUM=true：管理員俾咗就用得；商店更新唔會蓋；收返就 402；有紀錄', () async {
      final (t, _) = await boss();
      final (u, uid) = await register('alice');
      expect((await call('GET', '/friends', token: u)).statusCode, 402);
      await reauth(t);
      final g = await call('POST', '/admin/users/$uid/premium',
          body: {'grant': true}, token: t);
      expect(g.statusCode, 200);
      expect((await call('GET', '/friends', token: u)).statusCode, 200);
      final status = await json(await call('GET', '/billing/status', token: u));
      expect((status['entitlement'] as Map)['platform'], adminSource);

      // 用戶之後喺 Play 買咗又退款：商店紀錄 revoked，管理員嗰行唔郁
      play.subs['tok'] = playSub('tok', now.add(const Duration(days: 30)),
          account: accountTokenFor(uid));
      await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok'}, token: u);
      play.subs['tok'] = playSub('tok', now.add(const Duration(days: 30)),
          account: accountTokenFor(uid), status: SubscriptionStatus.revoked);
      await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok'}, token: u);
      expect((await call('GET', '/friends', token: u)).statusCode, 200);
      final list = await json(
          await call('GET', '/admin/entitlements?source=admin', token: t));
      expect((list['entitlements'] as List).single['permanent'], isTrue);

      final rv = await call('POST', '/admin/users/$uid/premium',
          body: {'grant': false}, token: t);
      expect(rv.statusCode, 200);
      expect((await call('GET', '/friends', token: u)).statusCode, 402);

      final audit = await json(await call('GET', '/admin/audit', token: t));
      final actions = [
        for (final e in audit['entries'] as List) (e as Map)['action']
      ];
      expect(actions,
          containsAll(['premium.grant', 'premium.revoke', 'admin.reauth']));
      final grant = (audit['entries'] as List)
          .cast<Map>()
          .firstWhere((e) => e['action'] == 'premium.grant');
      expect(grant['admin'], 'boss');
      expect(grant['target'], uid);
      expect(grant['ip'], isNotNull);
      expect((grant['after'] as Map)['permanent'], isTrue);
    });

    test('有到期日：過咗（加寬限期）就冇', () async {
      final (t, _) = await boss();
      final (u, uid) = await register('alice');
      await reauth(t);
      final exp = now.add(const Duration(days: 10));
      await call('POST', '/admin/users/$uid/premium',
          body: {'grant': true, 'expiresAt': exp.millisecondsSinceEpoch},
          token: t);
      expect((await call('GET', '/friends', token: u)).statusCode, 200);
      now = now.add(
          const Duration(days: 10) + premiumGrace + const Duration(hours: 1));
      expect((await call('GET', '/friends', token: u)).statusCode, 402);
    });

    test('一鍵開關全站 Premium 要求：關閉後一般用戶免訂閱可用全部功能，但唔包括管理後台；重啟保留',
        () async {
      final (t, _) = await boss();
      final (u, _) = await register('alice');
      expect((await call('GET', '/friends', token: u)).statusCode, 402);
      expect(
          (await json(await call('GET', '/billing/status', token: u)))[
              'required'],
          isTrue);

      // 管理員一鍵關閉 Premium 要求
      final off = await call('POST', '/admin/settings/premium-required',
          body: {'required': false}, token: t);
      expect(off.statusCode, 200);
      expect((await json(off))['premiumRequired'], isFalse);

      // 一般用戶即刻用到全部網上功能，但依然入唔到管理後台
      expect((await call('GET', '/friends', token: u)).statusCode, 200);
      final st = await json(await call('GET', '/billing/status', token: u));
      expect(st['premium'], isTrue);
      expect(st['required'], isFalse);
      expect((await call('GET', '/admin/overview', token: u)).statusCode, 404);
      expect(
          (await call('POST', '/admin/settings/premium-required',
                  body: {'required': true}, token: u))
              .statusCode,
          404);

      // 模擬伺服器重啟（即使啟動參數 requirePremium: true，仍保留 DB 設定）
      build(requirePremium: true);
      expect((await call('GET', '/friends', token: u)).statusCode, 200);
      expect(
          (await json(await call('GET', '/admin/overview', token: t)))[
              'premiumRequired'],
          isFalse);

      // 管理員一鍵重開 Premium 要求 → 即刻恢復 402
      final on = await call('POST', '/admin/settings/premium-required',
          body: {'required': true}, token: t);
      expect(on.statusCode, 200);
      expect((await json(on))['premiumRequired'], isTrue);
      expect((await call('GET', '/friends', token: u)).statusCode, 402);

      // 有審計紀錄
      expect(auditFor(db, 'settings.premium_required')['after_json'],
          contains('true'));
    });
  });

  group('操作紀錄', () {
    test('只可以加：UPDATE／DELETE 俾 trigger 擋；寫入 SQL 掂唔到', () async {
      final (t, _) = await boss();
      await reauth(t);
      expect(() => db.execute("UPDATE admin_audit_log SET action = 'x'"),
          throwsA(isA<SqliteException>()));
      expect(() => db.execute('DELETE FROM admin_audit_log'),
          throwsA(isA<SqliteException>()));
      final r = await call('POST', '/admin/db/execute',
          body: {
            'sql': 'DROP TRIGGER admin_audit_log_no_delete',
            'confirm': adminSqlConfirmText
          },
          token: t);
      expect(r.statusCode, 400);
      expect((await json(r))['code'], 'PROTECTED');
      final del = await call(
          'DELETE', '/admin/db/tables/admin_audit_log/rows/1?confirm=true',
          token: t);
      expect((await json(del))['code'], 'PROTECTED');
    });
  });

  group('用戶管理', () {
    test('詳情、強制登出、停用（登入 403）、啟用、刪除；唔可以停用自己', () async {
      final (t, bossId) = await boss();
      final (u, uid) = await register('alice');
      final d = await json(await call('GET', '/admin/users/$uid', token: t));
      expect(d['username'], 'alice');
      expect(d['emailVerified'], isTrue);
      expect(d['devices'], hasLength(1));
      expect(jsonEncode(d), isNot(contains('password_hash')));
      final s = await json(await call('GET', '/admin/users?q=ali', token: t));
      expect((s['users'] as List).single['id'], uid);

      await call('POST', '/admin/users/$uid/logout-all', token: t);
      expect((await call('GET', '/me', token: u)).statusCode, 401);

      await call('POST', '/admin/users/$uid/disable',
          body: {'disabled': true}, token: t);
      final login = await call('POST', '/login',
          body: {'username': 'alice', 'password': 'pass1234'});
      expect(login.statusCode, 403);
      expect((await json(login))['code'], 'ACCOUNT_DISABLED');
      await call('POST', '/admin/users/$uid/disable',
          body: {'disabled': false}, token: t);
      expect(
          (await call('POST', '/login',
                  body: {'username': 'alice', 'password': 'pass1234'}))
              .statusCode,
          200);
      expect(
          (await call('POST', '/admin/users/$bossId/disable',
                  body: {'disabled': true}, token: t))
              .statusCode,
          400);

      await reauth(t);
      expect((await call('DELETE', '/admin/users/$uid', token: t)).statusCode,
          200);
      final gone = db.select(
          'SELECT deleted_at, display_name FROM users WHERE id = ?',
          [uid]).single;
      expect(gone['deleted_at'], isNotNull);
      expect(gone['display_name'], '已刪除用戶');
    });

    test('手動標記電郵已驗證、寄重設碼', () async {
      final (t, _) = await boss();
      final (_, uid) = await register('dave', verify: false);
      final r = await call('POST', '/admin/users/$uid/verify-email', token: t);
      expect(r.statusCode, 200);
      expect(
          db.select('SELECT email_key FROM users WHERE id = ?', [uid]).single[
              'email_key'],
          isNotNull);
      final before = mail.countTo(testEmail('dave'));
      final rp =
          await call('POST', '/admin/users/$uid/reset-password', token: t);
      expect(rp.statusCode, 200);
      expect(mail.countTo(testEmail('dave')), before + 1);
    });
  });

  group('牌局', () {
    test('清單、詳情、放返鎖、刪除（tombstone）', () async {
      build(requirePremium: false);
      final (t, _) = await boss();
      final (u, uid) = await register('alice');
      final put = await call('PUT', '/sessions/g1',
          body: {
            'title': '週五局',
            'startedAt': now.millisecondsSinceEpoch,
            'live': true,
            'mode': 'hongKong',
            'players': [
              for (var i = 0; i < 4; i++)
                {
                  'key': 'p$i',
                  'name': 'P$i',
                  'userId': i == 0 ? uid : null,
                  'net': 0,
                  'hu': 0,
                  'zimo': 0,
                  'chong': 0,
                },
            ],
            'transfers': [],
          },
          token: u);
      expect(put.statusCode, 200, reason: await put.readAsString());
      final l = await json(
          await call('GET', '/admin/sessions?status=live', token: t));
      expect((l['sessions'] as List).single['live'], isTrue);
      final d = await json(await call('GET', '/admin/sessions/g1', token: t));
      expect(d['payload']['title'], '週五局');
      await call('POST', '/admin/sessions/g1/release-lock', token: t);
      expect(db.select('SELECT 1 FROM live_seats'), isEmpty);
      await reauth(t);
      expect((await call('DELETE', '/admin/sessions/g1', token: t)).statusCode,
          200);
      expect(
          db.select('SELECT owner_id FROM deleted_sessions').single['owner_id'],
          uid);
      final o = await json(await call('GET', '/admin/overview', token: t));
      expect(o['users'], 2);
      expect(o['games'], 0);

      // 軟刪除封存：Admin 睇到封存清單同詳情，並可還原（普通用戶 404）
      expect(
          (await call('GET', '/admin/sessions?status=deleted', token: u))
              .statusCode,
          404);
      expect(
          (await call('POST', '/admin/sessions/g1/restore', token: u))
              .statusCode,
          404);
      final delList = await json(
          await call('GET', '/admin/sessions?status=deleted', token: t));
      final delItem = (delList['sessions'] as List).single as Map;
      expect(delItem['id'], 'g1');
      expect(delItem['deleted'], isTrue);
      expect(delItem['restorable'], isTrue);
      final delDetail =
          await json(await call('GET', '/admin/sessions/g1', token: t));
      expect(delDetail['deleted'], isTrue);
      expect(delDetail['payload']['title'], '週五局');

      final restore =
          await call('POST', '/admin/sessions/g1/restore', token: t);
      expect(restore.statusCode, 200);
      expect(db.select('SELECT 1 FROM deleted_sessions'), isEmpty);
      expect((await call('GET', '/sessions/g1', token: u)).statusCode, 200);
      expect(auditFor(db, 'session.restore')['target'], 'g1');
    });
  });

  group('資料庫', () {
    test('睇表：密碼／token／驗證碼 hash 遮住；改得普通欄，改唔到 hash 欄', () async {
      final (t, _) = await boss();
      await register('alice');
      final tables =
          await json(await call('GET', '/admin/db/tables', token: t));
      expect([for (final x in tables['tables'] as List) x['name']],
          containsAll(['users', 'tokens', 'admin_audit_log']));
      for (final tb in ['users', 'tokens', 'email_codes']) {
        final rows = await json(
            await call('GET', '/admin/db/tables/$tb/rows', token: t));
        final text = jsonEncode(rows['rows']);
        expect(text, isNot(contains(r'$argon2id')), reason: tb);
        expect(RegExp(r'"[0-9a-f]{64}"').hasMatch(text), isFalse, reason: tb);
      }
      final users = await json(
          await call('GET', '/admin/db/tables/users/rows?q=alice', token: t));
      final row = (users['rows'] as List).single as Map;
      final rowid = row['_rowid'];
      await reauth(t);
      final bad = await call('PATCH', '/admin/db/tables/users/rows/$rowid',
          body: {
            'confirm': true,
            'values': {'password_hash': 'x'}
          },
          token: t);
      expect((await json(bad))['code'], 'PROTECTED');
      final noConfirm =
          await call('PATCH', '/admin/db/tables/users/rows/$rowid',
              body: {
                'values': {'display_name': '阿 A'}
              },
              token: t);
      expect((await json(noConfirm))['code'], 'CONFIRM_REQUIRED');
      final ok = await call('PATCH', '/admin/db/tables/users/rows/$rowid',
          body: {
            'confirm': true,
            'values': {'display_name': '阿 A'}
          },
          token: t);
      expect(ok.statusCode, 200);
      final audit = auditFor(db, 'db.update');
      expect(audit['before_json'], contains('alice'));
      expect(audit['after_json'], contains('阿 A'));
      expect(audit['before_json'], isNot(contains(r'$argon2id')));
    });

    test('唯讀 SQL：SELECT 得；寫入一律拒絕；hash 遮住（包括 UNION 繞路）', () async {
      final (t, _) = await boss();
      await register('alice');
      Future<Response> q(String sql) =>
          call('POST', '/admin/db/query', body: {'sql': sql}, token: t);
      final r =
          await json(await q('SELECT username, password_hash FROM users'));
      expect((r['rows'] as List).length, 2);
      expect(jsonEncode(r), isNot(contains(r'$argon2id')));
      final u = await json(
          await q("SELECT 'a' AS x UNION ALL SELECT password_hash FROM users"));
      expect(jsonEncode(u), isNot(contains(r'$argon2id')));
      final tok = await json(
          await q('SELECT 1 AS a UNION ALL SELECT token FROM tokens'));
      expect(RegExp(r'"[0-9a-f]{64}"').hasMatch(jsonEncode(tok)), isFalse);
      for (final sql in [
        'DELETE FROM users',
        'UPDATE users SET role = NULL',
        'SELECT 1; DELETE FROM users',
        "WITH x AS (SELECT 1) DELETE FROM users",
        "WITH x AS (SELECT 1) INSERT INTO rate_events VALUES ('a', 1)",
        'DROP TABLE users',
        "ATTACH DATABASE '/tmp/x.db' AS x",
        'PRAGMA query_only = OFF',
        'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c',
      ]) {
        final res = await q(sql);
        expect(res.statusCode, 400, reason: sql);
      }
      expect(db.select('SELECT COUNT(*) AS n FROM users').single['n'], 2);
      // 行數上限
      for (var i = 0; i < sqlRowLimit + 5; i++) {
        db.execute('INSERT INTO rate_events VALUES (?, ?)', ['b', i]);
      }
      final big = await json(await q('SELECT * FROM rate_events'));
      expect((big['rows'] as List).length, sqlRowLimit);
      expect(big['truncated'], isTrue);
    });

    test('寫入 SQL：要打「執行」；執行前自動備份；有紀錄；備份下載得', () async {
      final (t, _) = await boss();
      await register('alice');
      await reauth(t);
      final no = await call('POST', '/admin/db/execute',
          body: {'sql': "UPDATE users SET display_name = 'X'"}, token: t);
      expect((await json(no))['code'], 'CONFIRM_REQUIRED');
      final r = await json(await call('POST', '/admin/db/execute',
          body: {
            'sql':
                "UPDATE users SET display_name = 'X' WHERE username = 'alice'",
            'confirm': adminSqlConfirmText,
          },
          token: t));
      expect(r['changes'], 1);
      final name = r['backup'] as String;
      final snap = sqlite3.open('${dir.path}/backups/$name');
      addTearDown(snap.dispose);
      expect(
          snap
              .select("SELECT display_name FROM users WHERE username = 'alice'")
              .single['display_name'],
          'alice',
          reason: '備份係改之前');
      expect(
          auditFor(db, 'db.execute')['after_json'], contains('UPDATE users'));
      expect(auditFor(db, 'db.execute.done')['after_json'], contains(name));

      final list = await json(await call('GET', '/admin/backups', token: t));
      expect(
          [for (final b in list['backups'] as List) b['name']], contains(name));
      final dl = await call('GET', '/admin/backups/$name', token: t);
      expect(dl.statusCode, 200);
      expect(dl.headers['content-type'], 'application/vnd.sqlite3');
      final bytes = await dl.read().expand((b) => b).toList();
      expect(utf8.decode(bytes.sublist(0, 15)), 'SQLite format 3');
      expect(
          (await call('GET', '/admin/backups/..%2Fs.sqlite', token: t))
              .statusCode,
          404);
    });
  });

  group('.env 管理員', () {
    test('開帳號（Argon2id）、idempotent、ADMIN_EMAIL 當已驗證、提示冇密碼', () {
      final a = AdminAccounts(db, hasher);
      const env = AdminEnv(
          username: 'owner',
          password: 'very-long-secret-1',
          email: 'o@example.com');
      final notes = a.ensureFromEnv(env, production: true);
      expect(notes.join(), isNot(contains('very-long-secret-1')));
      final row =
          db.select("SELECT * FROM users WHERE username = 'owner'").single;
      expect(row['password_hash'] as String, startsWith(r'$argon2id$'));
      expect(row['role'], adminRole);
      expect(a.isAdmin(row['id'] as String), isTrue);
      final hash = row['password_hash'];
      a.ensureFromEnv(env, production: true);
      expect(
          db
              .select(
                  "SELECT password_hash FROM users WHERE username = 'owner'")
              .single['password_hash'],
          hash,
          reason: '密碼冇變就唔重新 hash');
      expect(db.select("SELECT COUNT(*) AS n FROM users").single['n'], 1);
    });

    test('正式環境密碼太短唔啟動；hash 格式唔啱唔啟動；用 hash 得', () {
      final a = AdminAccounts(db, hasher);
      expect(
          () => a.ensureFromEnv(
              const AdminEnv(username: 'owner', password: 'short'),
              production: true),
          throwsA(isA<AdminConfigError>()));
      expect(
          () => a.ensureFromEnv(
              const AdminEnv(username: 'owner', passwordHash: 'plain'),
              production: true),
          throwsA(isA<AdminConfigError>()));
      expect(db.select('SELECT 1 FROM users'), isEmpty);
      final h = hasher.hash('another-long-secret');
      a.ensureFromEnv(AdminEnv(username: 'owner', passwordHash: h),
          production: true);
      expect(
          db
              .select(
                  "SELECT password_hash FROM users WHERE username = 'owner'")
              .single['password_hash'],
          h);
    });

    test('CLI grant／revoke／list；ADMIN_USERNAMES', () async {
      await register('alice');
      final a = AdminAccounts(db, hasher);
      expect(a.grant('nobody'), isFalse);
      expect(a.grant('alice'), isTrue);
      expect(a.list().single.username, 'alice');
      expect(a.revoke('alice'), isTrue);
      expect(a.list(), isEmpty);
      a.ensureFromEnv(const AdminEnv(extraUsernames: {'alice'}),
          production: true);
      expect(a.list().single.username, 'alice');
      expect(auditFor(db, 'admin.grant')['admin_id'], 'cli');
    });
  });

  test('密碼一律 Argon2id：資料庫、備份、紀錄、log 都冇明文', () async {
    const secrets = [
      'alice-Plain-Pass-1',
      'bob-Plain-Pass-2',
      'reset-Plain-Pass-3',
      adminPass,
      'env-Admin-Plain-Pass-4',
    ];
    AdminAccounts(db, hasher).ensureFromEnv(
        const AdminEnv(
            username: 'owner',
            password: 'env-Admin-Plain-Pass-4',
            email: 'owner@example.com'),
        production: true);
    final (t, _) = await boss();
    await register('alice', password: secrets[0]);
    await register('bob', password: secrets[1]);
    await call('POST', '/login',
        body: {'username': 'alice', 'password': secrets[0]});
    await call('POST', '/login',
        body: {'username': 'alice', 'password': 'wrong-x'});
    // 忘記密碼 → 新密碼
    await call('POST', '/auth/password/forgot',
        body: {'email': testEmail('bob')});
    await call('POST', '/auth/password/reset', body: {
      'email': testEmail('bob'),
      'code': mail.codeFor(testEmail('bob')),
      'password': secrets[2],
    });
    await reauth(t);
    await call('POST', '/admin/reauth',
        body: {'password': 'wrong-y'}, token: t);
    await call('POST', '/admin/db/execute',
        body: {
          'sql': "UPDATE users SET display_name = display_name",
          'confirm': adminSqlConfirmText
        },
        token: t);
    await call('POST', '/admin/backups', token: t);

    for (final r in db.select('SELECT username, password_hash FROM users')) {
      expect(r['password_hash'] as String, startsWith(r'$argon2id$'),
          reason: '${r['username']}');
    }
    final files = [
      File(dbPath),
      ...Directory('${dir.path}/backups').listSync().whereType<File>(),
    ];
    expect(files.length, greaterThan(2));
    final haystacks = <String, String>{
      for (final f in files) f.path: latin1.decode(f.readAsBytesSync()),
      'logs': logs.join('\n'),
      'audit': jsonEncode(db.select('SELECT * FROM admin_audit_log').toList()),
    };
    for (final s in secrets) {
      final needle = latin1.decode(utf8.encode(s));
      for (final h in haystacks.entries) {
        expect(h.value.contains(needle), isFalse, reason: '${h.key} 有明文');
      }
    }
    expect(logs, isNotEmpty, reason: '有截到 request log');
  });
}

Map<String, Object?> auditFor(Database db, String action) => db.select(
    'SELECT * FROM admin_audit_log WHERE action = ? ORDER BY id DESC LIMIT 1',
    [action]).single;
