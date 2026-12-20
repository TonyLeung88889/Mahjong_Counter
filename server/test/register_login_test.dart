import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/mail/mailer.dart';
import 'package:mahjong_server/web/web_session.dart';
import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'mail_support.dart';

void main() {
  late Directory dir;
  late Database db;
  late CapturingMailer mail;
  late DateTime now;
  late Handler handler;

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

  Future<Response> call(
    String method,
    String path, {
    Object? body,
    String? token,
    Map<String, String> headers = const {},
  }) =>
      Future.sync(() => handler(Request(
            method,
            Uri.parse('http://localhost$path'),
            body: body == null ? null : jsonEncode(body),
            headers: {
              if (token != null) 'authorization': 'Bearer $token',
              ...headers,
            },
          )));

  Future<Map<String, dynamic>> jsonOf(Response r) async =>
      jsonDecode(await r.readAsString()) as Map<String, dynamic>;

  String? extractCookieValue(Response r, String name) {
    final setCookie = r.headers['set-cookie'];
    if (setCookie == null) return null;
    final m = RegExp('$name=([^;]+)').firstMatch(setCookie);
    return m?.group(1);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mj_reg_login_test');
    db = openServerDb('${dir.path}/s.sqlite');
    mail = CapturingMailer();
    now = DateTime(2026, 12, 12, 20);
    handler = makeApi().handler;
  });

  tearDown(() {
    db.dispose();
    dir.deleteSync(recursive: true);
  });

  group('CORS & Mailer 診斷', () {
    test('OPTIONS /register 允許 x-mahjong-web header', () async {
      final res = await call('OPTIONS', '/register');
      expect(res.statusCode, 200);
      final allowed =
          (res.headers['access-control-allow-headers'] ?? '').toLowerCase();
      expect(allowed, contains('authorization'));
      expect(allowed, contains('content-type'));
      expect(allowed, contains(webClientHeader));
    });

    test('ResendMailer 失敗時保留錯誤訊息方便排查', () async {
      final resend = ResendMailer(
        apiKey: 're_secret_should_not_leak',
        from: 'onboarding@resend.dev',
        client: MockClient((_) async => http.Response(
              '{"statusCode":403,"message":"You can only send testing emails to your own email address"}',
              403,
            )),
      );
      await expectLater(
        () => resend.send(
          codeEmail('other@example.com', '123456', CodePurpose.verify,
              const Duration(minutes: 10)),
        ),
        throwsA(
          isA<MailerException>()
              .having((e) => e.message, 'message', contains('Resend 回 403'))
              .having(
                  (e) => e.message, 'message', contains('testing emails'))
              .having((e) => e.message, 'message',
                  isNot(contains('re_secret_should_not_leak'))),
        ),
      );
    });
  });

  group('註冊（POST /register）', () {
    test('正常註冊：細楷化用戶名、寄驗證碼、回傳 token 同未驗證狀態', () async {
      final res = await call('POST', '/register', body: {
        'username': '  Tony_88 ',
        'password': 'secret123',
        'displayName': '大文',
        'email': '  Tony@Example.com ',
      });
      expect(res.statusCode, 200);
      final body = await jsonOf(res);
      expect(body['token'], isA<String>());
      final user = body['user'] as Map<String, dynamic>;
      expect(user['username'], 'tony_88');
      expect(user['displayName'], '大文');
      expect(user['emailVerified'], isFalse);
      expect(user['pendingEmail'], 'tony@example.com');
      expect(mail.codeFor('tony@example.com'), matches(RegExp(r'^\d{6}$')));
    });

    test('網頁版註冊（x-mahjong-web: 1）：設 HttpOnly cookie 並用 cookie 驗證電郵',
        () async {
      final res = await call(
        'POST',
        '/register',
        body: {
          'username': 'webuser',
          'password': 'secret123',
          'displayName': '網頁用戶',
          'email': 'webuser@example.com',
        },
        headers: {webClientHeader: '1'},
      );
      expect(res.statusCode, 200);
      final body = await jsonOf(res);
      expect(body['token'], webCookieToken);
      final cookie = extractCookieValue(res, webSessionCookie);
      expect(cookie, isNotNull);
      expect(cookie, isNot(webCookieToken));

      final code = mail.codeFor('webuser@example.com');
      final verify = await call(
        'POST',
        '/me/email/verify',
        body: {'code': code},
        token: webCookieToken,
        headers: {
          webClientHeader: '1',
          'cookie': '$webSessionCookie=$cookie',
        },
      );
      expect(verify.statusCode, 200);
      expect(((await jsonOf(verify))['user'] as Map)['emailVerified'], isTrue);
    });

    test('欄位驗證：用戶名太短、非英數底線（例如填咗電郵）、密碼太短、缺電郵、電郵格式錯', () async {
      final shortUser = await call('POST', '/register', body: {
        'username': 'ab',
        'password': 'secret123',
        'email': 'a@example.com',
      });
      expect(shortUser.statusCode, 400);

      final shortPass = await call('POST', '/register', body: {
        'username': 'amy',
        'password': '123',
        'email': 'a@example.com',
      });
      expect(shortPass.statusCode, 400);

      final emailAsUser = await call('POST', '/register', body: {
        'username': 'amy@example.com',
        'password': 'secret123',
        'email': 'amy@example.com',
      });
      expect(emailAsUser.statusCode, 400);
      expect((await jsonOf(emailAsUser))['error'], contains('英數同底線'));

      final noEmail = await call('POST', '/register', body: {
        'username': 'amy',
        'password': 'secret123',
        'email': '   ',
      });
      expect(noEmail.statusCode, 400);
      expect((await jsonOf(noEmail))['code'], 'EMAIL_REQUIRED');

      final badEmail = await call('POST', '/register', body: {
        'username': 'amy',
        'password': 'secret123',
        'email': 'not-an-email',
      });
      expect(badEmail.statusCode, 400);
      expect((await jsonOf(badEmail))['code'], 'EMAIL_INVALID');
    });

    test('重複用戶名（大細楷）→ 409 USERNAME_TAKEN；重複已驗證電郵 → 409 EMAIL_IN_USE',
        () async {
      final first = await call('POST', '/register', body: {
        'username': 'alice',
        'password': 'secret123',
        'email': 'alice.wong@gmail.com',
      });
      expect(first.statusCode, 200);
      final token = (await jsonOf(first))['token'] as String;
      await call(
        'POST',
        '/me/email/verify',
        body: {'code': mail.codeFor('alice.wong@gmail.com')},
        token: token,
      );

      final dupUser = await call('POST', '/register', body: {
        'username': 'ALICE',
        'password': 'secret123',
        'email': 'other@example.com',
      });
      expect(dupUser.statusCode, 409);
      expect((await jsonOf(dupUser))['code'], 'USERNAME_TAKEN');

      final dupEmail = await call('POST', '/register', body: {
        'username': 'alice2',
        'password': 'secret123',
        'email': 'AliceWong+test@googlemail.com',
      });
      expect(dupEmail.statusCode, 409);
      expect((await jsonOf(dupEmail))['code'], 'EMAIL_IN_USE');
    });

    test('寄信未設定 → 503；寄信失敗 → 502 兼回滾帳號唔會霸住用戶名', () async {
      handler = makeApi(mailer: const UnconfiguredMailer()).handler;
      final unconf = await call('POST', '/register', body: {
        'username': 'bob',
        'password': 'secret123',
        'email': 'bob@example.com',
      });
      expect(unconf.statusCode, 503);
      expect((await jsonOf(unconf))['code'], 'MAIL_NOT_CONFIGURED');

      handler = makeApi(mailer: CapturingMailer(fail: true)).handler;
      final failed = await call('POST', '/register', body: {
        'username': 'bob',
        'password': 'secret123',
        'email': 'bob@example.com',
      });
      expect(failed.statusCode, 502);
      expect((await jsonOf(failed))['code'], 'MAIL_FAILED');
      expect(db.select('SELECT 1 FROM users WHERE username = ?', ['bob']),
          isEmpty);

      // 寄信恢復後，同一個用戶名可以再註冊
      handler = makeApi(mailer: mail).handler;
      final retry = await call('POST', '/register', body: {
        'username': 'bob',
        'password': 'secret123',
        'email': 'bob@example.com',
      });
      expect(retry.statusCode, 200);
    });
  });

  group('登入（POST /login）', () {
    Future<({String token, String id})> createVerifiedUser({
      String username = 'ming',
      String password = 'password123',
      String email = 'ming.chan@gmail.com',
    }) async {
      final reg = await call('POST', '/register', body: {
        'username': username,
        'password': password,
        'email': email,
      });
      final body = await jsonOf(reg);
      final token = body['token'] as String;
      final id = (body['user'] as Map)['id'] as String;
      final v = await call(
        'POST',
        '/me/email/verify',
        body: {'code': mail.codeFor(email.toLowerCase())},
        token: token,
      );
      expect(v.statusCode, 200);
      return (token: token, id: id);
    }

    test('可用用戶名或已驗證電郵登入（支援大細楷與 Gmail 正規化）', () async {
      await createVerifiedUser();
      for (final id in [
        'ming',
        'MING',
        'ming.chan@gmail.com',
        'MingChan@googlemail.com',
      ]) {
        final res = await call('POST', '/login', body: {
          'identifier': id,
          'password': 'password123',
        });
        expect(res.statusCode, 200, reason: 'identifier=$id');
        final body = await jsonOf(res);
        expect(body['token'], isA<String>());
        expect((body['user'] as Map)['username'], 'ming');
      }
    });

    test('網頁版登入（x-mahjong-web: 1）：設 HttpOnly cookie 並以 cookie 存取 /me',
        () async {
      await createVerifiedUser();
      final res = await call(
        'POST',
        '/login',
        body: {'identifier': 'ming.chan@gmail.com', 'password': 'password123'},
        headers: {webClientHeader: '1'},
      );
      expect(res.statusCode, 200);
      final body = await jsonOf(res);
      expect(body['token'], webCookieToken);
      final cookie = extractCookieValue(res, webSessionCookie);
      expect(cookie, isNotNull);

      final meRes = await call(
        'GET',
        '/me',
        token: webCookieToken,
        headers: {
          webClientHeader: '1',
          'cookie': '$webSessionCookie=$cookie',
        },
      );
      expect(meRes.statusCode, 200);
      expect((await jsonOf(meRes))['username'], 'ming');
    });

    test('密碼錯／帳號唔存在一律回 401 BAD_CREDENTIALS；停用回 403；已刪除回 401', () async {
      final u = await createVerifiedUser();

      final badPw = await call('POST', '/login', body: {
        'identifier': 'ming',
        'password': 'wrong',
      });
      final noUser = await call('POST', '/login', body: {
        'identifier': 'nobody',
        'password': 'wrong',
      });
      expect(badPw.statusCode, 401);
      expect(noUser.statusCode, 401);
      expect((await jsonOf(badPw))['code'], 'BAD_CREDENTIALS');
      expect((await jsonOf(noUser))['code'], 'BAD_CREDENTIALS');

      // 停用帳號
      db.execute('UPDATE users SET disabled_at = ? WHERE id = ?',
          [now.millisecondsSinceEpoch, u.id]);
      final disabled = await call('POST', '/login', body: {
        'identifier': 'ming',
        'password': 'password123',
      });
      expect(disabled.statusCode, 403);
      expect((await jsonOf(disabled))['code'], 'ACCOUNT_DISABLED');

      // 已刪除帳號
      db.execute(
          'UPDATE users SET disabled_at = NULL, deleted_at = ? WHERE id = ?',
          [now.millisecondsSinceEpoch, u.id]);
      final deleted = await call('POST', '/login', body: {
        'identifier': 'ming',
        'password': 'password123',
      });
      expect(deleted.statusCode, 401);
      expect((await jsonOf(deleted))['code'], 'BAD_CREDENTIALS');
    });

    test('連續錯 3 次觸發 429 RATE_LIMITED，等待後登入成功並清零', () async {
      await createVerifiedUser();
      for (var i = 0; i < 3; i++) {
        final r = await call('POST', '/login', body: {
          'identifier': 'ming',
          'password': 'wrong',
        });
        expect(r.statusCode, 401);
      }
      final throttled = await call('POST', '/login', body: {
        'identifier': 'ming',
        'password': 'password123',
      });
      expect(throttled.statusCode, 429);
      final body = await jsonOf(throttled);
      expect(body['code'], 'RATE_LIMITED');
      expect(body['retryAfter'], greaterThan(0));

      now = now.add(const Duration(seconds: 35));
      final ok = await call('POST', '/login', body: {
        'identifier': 'ming',
        'password': 'password123',
      });
      expect(ok.statusCode, 200);
    });
  });
}
