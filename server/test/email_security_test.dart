import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/email.dart';
import 'package:mahjong_server/auth/email_codes.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/billing/apple_jws.dart';
import 'package:mahjong_server/config.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/env_file.dart';
import 'package:mahjong_server/mail/mailer.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'account_billing_test.dart' show signedJws;
import 'apple_chain.dart';
import 'mail_support.dart';

void main() {
  late Directory dir;
  late Database db;
  late Handler handler;
  late CapturingMailer mail;
  late DateTime now;

  Api makeApi({
    Mailer? mailer,
    AbuseLimits limits = AbuseLimits.relaxed,
    bool requirePremium = false,
  }) =>
      Api(
        db,
        avatarDir: '${dir.path}/av',
        clock: () => now,
        mailer: mailer ?? mail,
        limits: limits,
        requirePremium: requirePremium,
        passwordHasher: Argon2idHasher.fastForTests,
      );

  Future<Response> call(String method, String path,
          {Object? body, String? token, String? ip}) =>
      Future.sync(() => handler(Request(
            method,
            Uri.parse('http://localhost$path'),
            body: body == null ? null : jsonEncode(body),
            headers: {
              if (token != null) 'authorization': 'Bearer $token',
              if (ip != null) 'cf-connecting-ip': ip,
            },
          )));
  Future<Map<String, dynamic>> json(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  Future<Response> signup(String name, {String? email, String? ip}) =>
      call('POST', '/register',
          body: {
            'username': name,
            'password': 'pass1234',
            'email': email ?? testEmail(name),
          },
          ip: ip);

  /// 註冊 + 驗證，回 (token, id)。
  Future<(String, String)> verified(String name, {String? email}) async {
    final e = email ?? testEmail(name);
    final j = await json(await signup(name, email: e));
    final t = j['token'] as String;
    final v = await call('POST', '/me/email/verify',
        body: {'code': mail.codeFor(normalizeEmail(e))}, token: t);
    expect(v.statusCode, 200, reason: await v.readAsString());
    return (t, (j['user'] as Map)['id'] as String);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_email_test');
    db = openServerDb('${dir.path}/s.sqlite');
    mail = CapturingMailer();
    now = DateTime(2026, 10, 22, 15);
    handler = makeApi().handler;
  });
  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });

  group('電郵正規化', () {
    test('細楷、去空格；+標籤同 Gmail 點當同一個', () {
      expect(normalizeEmail('  A.B@Gmail.COM '), 'a.b@gmail.com');
      expect(emailKey('A.B+mj@googlemail.com'), 'ab@gmail.com');
      expect(emailKey('ab@gmail.com'), 'ab@gmail.com');
      expect(emailKey('a.b+x@outlook.com'), 'a.b@outlook.com');
      expect(emailKey('relay1@privaterelay.appleid.com'),
          'relay1@privaterelay.appleid.com');
      expect(isValidEmail('a@b.co'), isTrue);
      expect(isValidEmail('a@b'), isFalse);
      expect(isValidEmail('no at'), isFalse);
    });
  });

  group('註冊同驗證', () {
    test('一定要電郵；格式唔啱 400', () async {
      final r = await call('POST', '/register',
          body: {'username': 'amy', 'password': 'pass1234'});
      expect(r.statusCode, 400);
      expect((await json(r))['code'], 'EMAIL_REQUIRED');
      final bad = await signup('amy', email: 'nope');
      expect((await json(bad))['code'], 'EMAIL_INVALID');
    });

    test('冇設定寄信：唔開帳號（503），寄唔到都唔留低帳號', () async {
      handler = makeApi(mailer: const UnconfiguredMailer()).handler;
      final r = await signup('amy');
      expect(r.statusCode, 503);
      expect((await json(r))['code'], 'MAIL_NOT_CONFIGURED');
      handler = makeApi(mailer: CapturingMailer(fail: true)).handler;
      expect((await signup('amy')).statusCode, 502);
      expect(db.select('SELECT 1 FROM users'), isEmpty);
    });

    test('未驗證：本機資料照用，網上功能 403 EMAIL_UNVERIFIED；驗證咗就得', () async {
      final j = await json(await signup('amy', email: 'Amy@Example.com'));
      final t = j['token'] as String;
      expect((j['user'] as Map)['emailVerified'], isFalse);
      expect((j['user'] as Map)['pendingEmail'], 'amy@example.com');
      expect((await call('GET', '/me', token: t)).statusCode, 200);
      final f = await call('GET', '/friends', token: t);
      expect(f.statusCode, 403);
      expect((await json(f))['code'], 'EMAIL_UNVERIFIED');
      final v = await call('POST', '/me/email/verify',
          body: {'code': mail.codeFor('amy@example.com')}, token: t);
      final user = (await json(v))['user'] as Map;
      expect(user['emailVerified'], isTrue);
      expect(user['email'], 'amy@example.com');
      expect((await call('GET', '/friends', token: t)).statusCode, 200);
    });

    test('驗證碼只存 hash；錯 5 次就鎖；10 分鐘過期', () async {
      final t = (await json(await signup('amy')))['token'] as String;
      final code = mail.codeFor(testEmail('amy'));
      final rows = db.select('SELECT code_hash, salt FROM email_codes');
      expect(rows.single['code_hash'], isNot(contains(code)));
      expect(jsonEncode(db.select('SELECT * FROM email_codes').first),
          isNot(contains('"$code"')));
      final wrong = code == '000000' ? '111111' : '000000';
      for (var i = 0; i < 4; i++) {
        final r = await call('POST', '/me/email/verify',
            body: {'code': wrong}, token: t);
        expect((await json(r))['code'], 'CODE_INVALID');
      }
      final fifth = await call('POST', '/me/email/verify',
          body: {'code': wrong}, token: t);
      expect((await json(fifth))['code'], 'CODE_TOO_MANY_ATTEMPTS');
      final locked = await call('POST', '/me/email/verify',
          body: {'code': code}, token: t);
      expect((await json(locked))['code'], 'CODE_TOO_MANY_ATTEMPTS');

      now = now.add(const Duration(minutes: 2));
      await call('POST', '/me/email/resend', token: t);
      now = now.add(const Duration(minutes: 11));
      final late = await call('POST', '/me/email/verify',
          body: {'code': mail.codeFor(testEmail('amy'))}, token: t);
      expect((await json(late))['code'], 'CODE_EXPIRED');
    });

    test('重寄：60 秒冷卻（429 + retryAfter）；每個電郵每個鐘最多 5 個', () async {
      handler = makeApi(limits: const AbuseLimits()).handler;
      final t = (await json(await signup('amy')))['token'] as String;
      final r = await call('POST', '/me/email/resend', token: t);
      expect(r.statusCode, 429);
      final j = await json(r);
      expect(j['code'], 'RATE_LIMITED');
      expect(j['retryAfter'], inInclusiveRange(1, 61));
      for (var i = 0; i < 4; i++) {
        now = now.add(const Duration(seconds: 61));
        expect(
            (await call('POST', '/me/email/resend', token: t)).statusCode, 200);
      }
      now = now.add(const Duration(seconds: 61));
      expect(
          (await call('POST', '/me/email/resend', token: t)).statusCode, 429);
      expect(mail.countTo(testEmail('amy')), 5);
      now = now.add(const Duration(hours: 1));
      expect(
          (await call('POST', '/me/email/resend', token: t)).statusCode, 200);
    });

    test('每個 IP 每日最多開 10 個帳號', () async {
      handler = makeApi(limits: const AbuseLimits()).handler;
      for (var i = 0; i < 10; i++) {
        expect((await signup('user$i', ip: '203.0.113.9')).statusCode, 200);
      }
      final r = await signup('user10', ip: '203.0.113.9');
      expect(r.statusCode, 429);
      expect((await signup('user11', ip: '198.51.100.1')).statusCode, 200);
      now = now.add(const Duration(days: 1, minutes: 1));
      expect((await signup('user12', ip: '203.0.113.9')).statusCode, 200);
    });

    test('一個電郵一個帳號：Gmail 點／+標籤當同一個；未驗證唔霸位', () async {
      await verified('amy', email: 'amy.lee@gmail.com');
      final dup = await signup('amy2', email: 'AmyLee+mj@googlemail.com');
      expect(dup.statusCode, 409);
      expect((await json(dup))['code'], 'EMAIL_IN_USE');

      // 未驗證：另一個人都可以用（邊個先驗證就係邊個）
      final a =
          (await json(await signup('bob', email: 'x@example.com')))['token']
              as String;
      final aCode = mail.codeFor('x@example.com');
      final b =
          (await json(await signup('cat', email: 'x@example.com')))['token']
              as String;
      final bCode = mail.codeFor('x@example.com');
      expect(
          (await call('POST', '/me/email/verify',
                  body: {'code': bCode}, token: b))
              .statusCode,
          200);
      final late = await call('POST', '/me/email/verify',
          body: {'code': aCode}, token: a);
      expect(late.statusCode, 409);
      expect((await json(late))['code'], 'EMAIL_IN_USE');
    });

    test('舊帳號冇電郵：要加電郵驗證咗先用網上功能', () async {
      final (t, id) = await verified('amy');
      db.execute(
          'UPDATE users SET email = NULL, email_key = NULL WHERE id = ?', [id]);
      expect((await call('GET', '/friends', token: t)).statusCode, 403);
      final me = await json(await call('GET', '/me', token: t));
      expect(me['emailVerified'], isFalse);
      final add = await call('POST', '/me/email',
          body: {'email': 'new@example.com'}, token: t);
      expect(add.statusCode, 200);
      await call('POST', '/me/email/verify',
          body: {'code': mail.codeFor('new@example.com')}, token: t);
      expect((await call('GET', '/friends', token: t)).statusCode, 200);
    });

    test('改電郵：驗證新地址先生效；其他裝置登出；舊地址放返', () async {
      final (t, _) = await verified('amy');
      final other = (await json(await call('POST', '/login',
              body: {'username': 'amy', 'password': 'pass1234'})))['token']
          as String;
      now = now.add(const Duration(minutes: 2));
      final r = await call('POST', '/me/email',
          body: {'email': 'amy.new@example.com'}, token: t);
      expect(((await json(r))['user'] as Map)['email'], testEmail('amy'),
          reason: '未驗證唔改');
      await call('POST', '/me/email/verify',
          body: {'code': mail.codeFor('amy.new@example.com')}, token: t);
      final me = await json(await call('GET', '/me', token: t));
      expect(me['email'], 'amy.new@example.com');
      expect((await call('GET', '/me', token: other)).statusCode, 401);
      // 舊地址可以俾人用
      expect((await signup('bob', email: testEmail('amy'))).statusCode, 200);
      // 人哋用緊嘅地址唔得
      final (bobT, _) = await verified('cat');
      final taken = await call('POST', '/me/email',
          body: {'email': 'amy.new@example.com'}, token: bobT);
      expect(taken.statusCode, 409);
    });
  });

  group('忘記密碼', () {
    test('唔透露有冇呢個電郵；驗證碼 → resetToken → 新密碼；全部 token 作廢', () async {
      final (t, _) = await verified('amy');
      final unknown = await call('POST', '/auth/password/forgot',
          body: {'email': 'ghost@example.com'});
      final known = await call('POST', '/auth/password/forgot',
          body: {'email': 'AMY@example.com'});
      expect(unknown.statusCode, 200);
      expect(known.statusCode, 200);
      expect(await unknown.readAsString(), await known.readAsString());
      // 冷卻中再要都係一樣回應（唔透露）
      final again = await call('POST', '/auth/password/forgot',
          body: {'email': testEmail('amy')});
      expect(again.statusCode, 200);
      expect(mail.sent.where((m) => m.subject.contains('重設密碼')), hasLength(1));

      final code = mail.codeFor(testEmail('amy'));
      final ghostTry = await call('POST', '/auth/password/verify',
          body: {'email': 'ghost@example.com', 'code': code});
      final wrongTry = await call('POST', '/auth/password/verify', body: {
        'email': testEmail('amy'),
        'code': code == '000000' ? '111111' : '000000'
      });
      expect(ghostTry.statusCode, wrongTry.statusCode);
      expect((await json(ghostTry))['code'], (await json(wrongTry))['code']);

      final v = await json(await call('POST', '/auth/password/verify',
          body: {'email': testEmail('amy'), 'code': code}));
      final ticket = v['resetToken'] as String;
      final reset = await call('POST', '/auth/password/reset', body: {
        'email': testEmail('amy'),
        'resetToken': ticket,
        'password': 'newpass99',
      });
      expect(reset.statusCode, 200);
      expect((await call('GET', '/me', token: t)).statusCode, 401);
      // 憑證只用得一次
      final reuse = await call('POST', '/auth/password/reset', body: {
        'email': testEmail('amy'),
        'resetToken': ticket,
        'password': 'other999',
      });
      expect(reuse.statusCode, 400);
      final login = await call('POST', '/login',
          body: {'identifier': testEmail('amy'), 'password': 'newpass99'});
      expect(login.statusCode, 200);
      expect(
          (await call('POST', '/login',
                  body: {'username': 'amy', 'password': 'pass1234'}))
              .statusCode,
          401);
    });
  });

  group('登入', () {
    test('用戶名或者電郵（正規化）都得；錯就一律同一句', () async {
      await verified('amy', email: 'Amy.Lee@gmail.com');
      for (final id in [
        'amy',
        'AMY',
        'amy.lee@gmail.com',
        'AmyLee@GoogleMail.com'
      ]) {
        final r = await call('POST', '/login',
            body: {'identifier': id, 'password': 'pass1234'});
        expect(r.statusCode, 200, reason: id);
      }
      final wrongPw = await call('POST', '/login',
          body: {'username': 'amy', 'password': 'nope'});
      final noUser = await call('POST', '/login',
          body: {'username': 'ghost', 'password': 'nope'});
      expect(wrongPw.statusCode, 401);
      expect(noUser.statusCode, 401);
      expect(await wrongPw.readAsString(), await noUser.readAsString());
    });

    test('連續錯：5 次之後逐步加長等候；冇呢個帳號都一樣', () async {
      await verified('amy');
      for (final user in ['amy', 'ghost']) {
        for (var i = 0; i < 5; i++) {
          final r = await call('POST', '/login',
              body: {'username': user, 'password': 'bad'});
          expect(r.statusCode, 401);
        }
        final locked = await call('POST', '/login',
            body: {'username': user, 'password': 'bad'});
        expect(locked.statusCode, 429, reason: user);
        expect((await json(locked))['retryAfter'], inInclusiveRange(1, 31));
      }
      // 鎖住時密碼啱都要等
      expect(
          (await call('POST', '/login',
                  body: {'username': 'amy', 'password': 'pass1234'}))
              .statusCode,
          429);
      now = now.add(const Duration(seconds: 31));
      expect(
          (await call('POST', '/login',
                  body: {'username': 'amy', 'password': 'bad'}))
              .statusCode,
          401);
      // 第 6 次錯之後要等 60 秒
      final r = await call('POST', '/login',
          body: {'username': 'amy', 'password': 'pass1234'});
      expect(r.statusCode, 429);
      expect((await json(r))['retryAfter'], greaterThan(31));
      now = now.add(const Duration(seconds: 61));
      expect(
          (await call('POST', '/login',
                  body: {'username': 'amy', 'password': 'pass1234'}))
              .statusCode,
          200);
      // 成功之後清零
      expect(
          (await call('POST', '/login',
                  body: {'username': 'amy', 'password': 'bad'}))
              .statusCode,
          401);
    });

    test('密碼用 Argon2id；舊 sha256 hash 照登入並自動升級', () async {
      final (_, id) = await verified('amy');
      final stored = db.select(
              'SELECT password_hash FROM users WHERE id = ?', [id]).first[0]
          as String;
      expect(stored, startsWith(r'$argon2id$v=19$'));
      expect(stored, isNot(contains('pass1234')));
      final legacy = sha256.convert(utf8.encode('salt1:oldpass')).toString();
      db.execute('UPDATE users SET password_hash = ?, salt = ? WHERE id = ?',
          [legacy, 'salt1', id]);
      expect(
          (await call('POST', '/login',
                  body: {'username': 'amy', 'password': 'oldpass'}))
              .statusCode,
          200);
      final upgraded = db.select(
              'SELECT password_hash FROM users WHERE id = ?', [id]).first[0]
          as String;
      expect(upgraded, startsWith(r'$argon2id$'));
      expect(
          (await call('POST', '/login',
                  body: {'username': 'amy', 'password': 'oldpass'}))
              .statusCode,
          200);
    });

    test('正式參數嘅 Argon2id 驗得返', () {
      const h = Argon2idHasher();
      final s = h.hash('秘密 pass');
      expect(h.verify('秘密 pass', s), isTrue);
      expect(h.verify('秘密 pas', s), isFalse);
      expect(h.needsRehash(s), isFalse);
      expect(h.needsRehash(Argon2idHasher.fastForTests.hash('x')), isTrue);
      expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
    });
  });

  group('Token', () {
    test('DB 只存 sha256；logout／refresh 作廢', () async {
      final (t, _) = await verified('amy');
      final rows = db.select('SELECT token FROM tokens');
      expect(rows.map((r) => r['token']), isNot(contains(t)));
      expect(rows.map((r) => r['token']),
          contains(sha256.convert(utf8.encode(t)).toString()));
      final r = await json(await call('POST', '/auth/refresh', token: t));
      final t2 = r['token'] as String;
      expect((await call('GET', '/me', token: t)).statusCode, 401);
      await call('POST', '/logout', token: t2);
      expect((await call('GET', '/me', token: t2)).statusCode, 401);
    });

    test('舊版明文 token 升級後照用', () async {
      final path = '${dir.path}/old.sqlite';
      final old = sqlite3.open(path);
      old.execute(
          'CREATE TABLE users (id TEXT PRIMARY KEY, username TEXT UNIQUE '
          'NOT NULL, password_hash TEXT NOT NULL, salt TEXT NOT NULL, '
          'display_name TEXT NOT NULL, payme TEXT, fps TEXT, created_at INTEGER NOT NULL)');
      old.execute(
          'CREATE TABLE tokens (token TEXT PRIMARY KEY, user_id TEXT NOT NULL, '
          'created_at INTEGER NOT NULL)');
      old.execute(
          "INSERT INTO users VALUES ('u1', 'old', '', '', 'Old', NULL, NULL, 0)");
      old.execute('INSERT INTO tokens VALUES (?, ?, ?)',
          ['plain-old-token', 'u1', now.millisecondsSinceEpoch]);
      old.dispose();
      final migrated = openServerDb(path);
      expect(
          migrated
              .select("SELECT 1 FROM tokens WHERE token = 'plain-old-token'"),
          isEmpty);
      final h =
          Api(migrated, avatarDir: '${dir.path}/av', clock: () => now).handler;
      final r = await h(Request('GET', Uri.parse('http://localhost/me'),
          headers: {'authorization': 'Bearer plain-old-token'}));
      expect(r.statusCode, 200);
      migrated.dispose();
    });
  });

  group('授權', () {
    test('除咗公開端點，全部都要有效 token', () async {
      const protected = [
        ('GET', '/me'),
        ('PATCH', '/me'),
        ('DELETE', '/me'),
        ('POST', '/me/email'),
        ('POST', '/me/email/resend'),
        ('POST', '/me/email/verify'),
        ('POST', '/auth/refresh'),
        ('GET', '/me/identities'),
        ('POST', '/me/identities/google'),
        ('DELETE', '/me/identities/google'),
        ('GET', '/billing/status'),
        ('POST', '/billing/verify'),
        ('GET', '/users?q=a'),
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
        ('PUT', '/sessions/S1'),
        ('GET', '/me/sessions'),
        ('GET', '/me/live-sessions'),
        ('GET', '/sessions/S1'),
        ('DELETE', '/sessions/S1'),
        ('GET', '/users/x/head-to-head'),
        ('POST', '/users/live-status'),
      ];
      for (final token in [null, 'garbage-token']) {
        for (final (m, p) in protected) {
          final r = await call(m, p, body: {}, token: token);
          expect(r.statusCode, 401, reason: '$m $p token=$token');
        }
      }
      // 公開：health、註冊、登入、忘記密碼
      expect((await call('GET', '/health')).statusCode, 200);
    });
  });

  group('一人一場進行中牌局', () {
    Map<String, dynamic> game(List<String?> ids,
            {bool live = true,
            List<Map<String, dynamic>>? swaps,
            int players = 4}) =>
        {
          'title': '局',
          'startedAt': now.millisecondsSinceEpoch,
          if (!live) 'settledAt': now.millisecondsSinceEpoch,
          if (live) 'live': true,
          'players': [
            for (var i = 0; i < players; i++)
              {
                'key': 'p$i',
                'name': '玩家$i',
                'userId': i < ids.length ? ids[i] : null,
                'net': 0,
              },
          ],
          'transfers': [],
          if (swaps != null) 'swaps': swaps,
        };

    late (String, String) a, b, c;
    setUp(() async {
      a = await verified('amy');
      b = await verified('bob');
      c = await verified('cat');
      Future<void> friends(
          (String, String) x, String yName, (String, String) y) async {
        await call('POST', '/friends/request',
            body: {'username': yName}, token: x.$1);
        await call('POST', '/friends/accept',
            body: {'userId': x.$2}, token: y.$1);
      }

      await friends(a, 'bob', b);
      await friends(c, 'bob', b);
      await friends(a, 'cat', c);
    });

    test('喺另一場進行中就 409 IN_LIVE_GAME；完場／刪除就放返', () async {
      expect(
          (await call('PUT', '/sessions/G1',
                  body: game([a.$2, b.$2]), token: a.$1))
              .statusCode,
          200);
      final r = await call('PUT', '/sessions/G2',
          body: game([c.$2, b.$2]), token: c.$1);
      expect(r.statusCode, 409);
      final j = await json(r);
      expect(j['code'], 'IN_LIVE_GAME');
      expect(j['userIds'], [b.$2]);
      // 同一場繼續更新冇問題
      expect(
          (await call('PUT', '/sessions/G1',
                  body: game([a.$2, b.$2]), token: a.$1))
              .statusCode,
          200);
      // 冇帳號嘅客人唔受影響
      expect(
          (await call('PUT', '/sessions/G3', body: game([c.$2]), token: c.$1))
              .statusCode,
          200);
      // 枱主唔可以同時主持第二場
      final second =
          await call('PUT', '/sessions/G4', body: game([a.$2]), token: a.$1);
      expect(second.statusCode, 409);
      expect((await json(second))['userIds'], [a.$2]);
      // 狀態：只睇到自己同好友
      final st = await json(await call('POST', '/users/live-status',
          body: {
            'ids': [a.$2, b.$2, c.$2]
          },
          token: b.$1));
      expect(st['busy'], unorderedEquals([a.$2, b.$2, c.$2]));
      // 完場
      await call('PUT', '/sessions/G1',
          body: game([a.$2, b.$2], live: false), token: a.$1);
      await call('DELETE', '/sessions/G3', token: c.$1);
      expect(
          (await call('PUT', '/sessions/G2',
                  body: game([c.$2, b.$2]), token: c.$1))
              .statusCode,
          200);
    });

    test('換咗出去就放返；24 小時冇更新自動放返', () async {
      await call('PUT', '/sessions/G1',
          body: game([a.$2, b.$2, null, null, null],
              players: 5,
              swaps: [
                {'afterHand': 3, 'seat': 1, 'out': 'p1', 'in': 'p4'},
              ]),
          token: a.$1);
      expect(
          (await call('PUT', '/sessions/G2',
                  body: game([c.$2, b.$2]), token: c.$1))
              .statusCode,
          200,
          reason: 'bob 換咗出去');
      // c 而家喺 G2；a 嘅 G1 想加 c → 409
      expect(
          (await call('PUT', '/sessions/G1',
                  body: game([a.$2, c.$2]), token: a.$1))
              .statusCode,
          409);
      now = now.add(const Duration(hours: 25));
      expect(
          (await call('PUT', '/sessions/G1',
                  body: game([a.$2, c.$2]), token: a.$1))
              .statusCode,
          200);
    });

    test('IDOR：唔係枱主刪唔到、改唔到；陌生人睇唔到', () async {
      await call('PUT', '/sessions/G1', body: game([a.$2, b.$2]), token: a.$1);
      expect(
          (await call('DELETE', '/sessions/G1', token: b.$1)).statusCode, 403);
      expect(
          (await call('PUT', '/sessions/G1', body: game([b.$2]), token: b.$1))
              .statusCode,
          409);
      final stranger = await verified('dan');
      expect((await call('GET', '/sessions/G1', token: stranger.$1)).statusCode,
          404);
      expect(
          (await call('DELETE', '/sessions/G1', token: stranger.$1)).statusCode,
          403);
      expect(
          (await call('GET', '/users/${a.$2}/head-to-head', token: stranger.$1))
              .statusCode,
          403);
      final st = await json(await call('POST', '/users/live-status',
          body: {
            'ids': [a.$2, b.$2]
          },
          token: stranger.$1));
      expect(st['busy'], isEmpty, reason: '唔係好友唔透露');
      // 標記陌生人做玩家唔得
      expect(
          (await call('PUT', '/sessions/G9',
                  body: game([stranger.$2, a.$2]), token: stranger.$1))
              .statusCode,
          403);
    });

    test('刪帳號放返座位', () async {
      await call('PUT', '/sessions/G1', body: game([a.$2, b.$2]), token: a.$1);
      await call('DELETE', '/me', token: a.$1);
      expect(
          (await call('PUT', '/sessions/G2',
                  body: game([c.$2, b.$2]), token: c.$1))
              .statusCode,
          200);
    });
  });

  group('設定', () {
    test('寄信設定：resend／smtp／log／冇設定', () {
      expect(ServerConfig.fromEnv({}).mailer.configured, isFalse);
      expect(
          ServerConfig.fromEnv({'RESEND_API_KEY': 'k', 'MAIL_FROM': 'a@b.com'})
              .mailer,
          isA<ResendMailer>());
      expect(
          ServerConfig.fromEnv(
                  {'MAIL_PROVIDER': 'resend', 'RESEND_API_KEY': 'k'})
              .mailer
              .configured,
          isFalse,
          reason: '冇 MAIL_FROM');
      final smtp = ServerConfig.fromEnv({
        'MAIL_PROVIDER': 'smtp',
        'SMTP_HOST': 'smtp.example.com',
        'SMTP_USER': 'u',
        'SMTP_PASSWORD': 'p',
        'SMTP_SECURE': 'ssl',
        'MAIL_FROM': '麻雀發燒友 <no-reply@example.com>',
      }).mailer as SmtpMailer;
      expect(smtp.port, 465);
      expect(smtp.ssl, isTrue);
      expect(ServerConfig.fromEnv({'MAIL_PROVIDER': 'log'}).mailer,
          isA<LogMailer>());
    });

    test('APP_ENV=production：缺密鑰就列出（唔啟動），齊就冇', () {
      final bare = ServerConfig.fromEnv({'APP_ENV': 'production'});
      expect(bare.production, isTrue);
      // 只係缺寄信；冇 Play 設定唔再阻啟動（只係提示）
      expect(bare.productionProblems, hasLength(1));
      expect(bare.requirePremium, isTrue);
      expect(bare.productionWarnings, hasLength(2));
      final logOnly = ServerConfig.fromEnv({
        'APP_ENV': 'production',
        'MAIL_PROVIDER': 'log',
        'REQUIRE_PREMIUM': 'false',
        'PREMIUM_TEST_USERS': 'tester',
      });
      expect(logOnly.productionProblems, hasLength(2));
      final full = ServerConfig.fromEnv({
        'APP_ENV': 'production',
        'RESEND_API_KEY': 'k',
        'MAIL_FROM': 'no-reply@example.com',
        'GOOGLE_SERVICE_ACCOUNT_JSON': '{"client_email":"x","private_key":"y"}',
        'PLAY_PACKAGE_NAME': 'hk.example',
        'RTDN_AUDIENCE': 'https://x/billing/google/rtdn',
        'RTDN_SERVICE_ACCOUNT': 'push@x.iam.gserviceaccount.com',
      });
      expect(full.productionProblems, isEmpty);
      expect(full.productionWarnings, isEmpty);
      final noPlay = ServerConfig.fromEnv({
        'APP_ENV': 'production',
        'REQUIRE_PREMIUM': 'true',
        'RESEND_API_KEY': 'k',
        'MAIL_FROM': 'no-reply@example.com',
      });
      expect(noPlay.productionProblems, isEmpty, reason: '冇 Play 照啟動');
      expect(noPlay.requirePremium, isTrue);
      expect(noPlay.productionWarnings.join(), contains('Google Play'));
      final partialApple = ServerConfig.fromEnv({
        ...full.env,
        'BUNDLE_ID': 'hk.example',
      });
      expect(partialApple.productionProblems, hasLength(1));
    });

    test('Resend：用 API key 經 HTTPS 寄，key 唔會喺信入面', () async {
      late http.Request sent;
      final m = ResendMailer(
        apiKey: 're_test',
        from: 'no-reply@example.com',
        client: MockClient((r) async {
          sent = r;
          return http.Response('{"id":"1"}', 200);
        }),
      );
      await m.send(codeEmail('a@b.com', '123456', CodePurpose.verify, codeTtl));
      expect(sent.url.toString(), 'https://api.resend.com/emails');
      expect(sent.headers['authorization'], 'Bearer re_test');
      final body = jsonDecode(sent.body) as Map;
      expect(body['to'], ['a@b.com']);
      expect(body['text'], contains('123456'));
      expect(body.toString(), isNot(contains('re_test')));
      final failing = ResendMailer(
          apiKey: 'k',
          from: 'f@x.com',
          client: MockClient((_) async => http.Response('no', 403)));
      expect(
          () => failing
              .send(codeEmail('a@b.com', '1', CodePurpose.verify, codeTtl)),
          throwsA(isA<MailerException>()));
    });
  });

  test('.env：註解、引號、export；真環境變數優先', () {
    final f = parseEnvFile('''
# 註解
export A=1
B="two words"
C='x=y'
BAD
''');
    expect(f, {'A': '1', 'B': 'two words', 'C': 'x=y'});
    expect(mergeEnv({'A': 'real'}, f)['A'], 'real');
  });

  test('.env.example 冇真密鑰', () {
    final ex = parseEnvFile(File('.env.example').readAsStringSync());
    for (final k in [
      'RESEND_API_KEY',
      'SMTP_PASSWORD',
      'GOOGLE_SERVICE_ACCOUNT_JSON',
      'APPSTORE_PRIVATE_KEY',
      'RTDN_PUSH_TOKEN'
    ]) {
      expect(ex[k] ?? '', isEmpty, reason: k);
    }
  });

  group('App Store JWS', () {
    test('改咗 payload、根證書唔啱、過期都唔得', () {
      final v = AppleJwsVerifier(pinnedRootSha256: const {testRootSha256});
      final ok = signedJws({'a': 1});
      expect(v.verify(ok)['a'], 1);
      final parts = ok.split('.');
      final tampered =
          '${parts[0]}.${base64Url.encode(utf8.encode('{"a":2}')).replaceAll('=', '')}.${parts[2]}';
      expect(
          () => v.verify(tampered), throwsA(isA<JwsVerificationException>()));
      expect(() => AppleJwsVerifier().verify(ok),
          throwsA(isA<JwsVerificationException>()),
          reason: '預設只信 Apple Root CA G3');
      final future = AppleJwsVerifier(
          pinnedRootSha256: const {testRootSha256},
          clock: () => DateTime(2080));
      expect(() => future.verify(ok), throwsA(isA<JwsVerificationException>()));
    });
  });
}
