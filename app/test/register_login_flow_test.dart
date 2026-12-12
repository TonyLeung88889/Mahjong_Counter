import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/auth/social_sign_in.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/screens/email_screens.dart';
import 'package:mahjong_counter/screens/login_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _server =
    ServerConfig(builtInUrl: 'https://mj.test', allowCustom: false);

class _NoSocial implements SocialSignIn {
  @override
  bool get googleAvailable => false;
  @override
  bool appleAvailable(String serverUrl) => false;
  @override
  Future<SocialCredential?> google() async => null;
  @override
  Future<SocialCredential?> apple(String serverUrl) async => null;
}

class _FakeAuthServer {
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>>{};
  http.Response? registerReply;
  http.Response? loginReply;
  bool offline = false;
  bool verified = true;

  MockClient get client => MockClient((req) async {
        final key = '${req.method} ${req.url.path}';
        calls.add(key);
        final body = req.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(req.body) as Map<String, dynamic>;
        bodies[key] = body;
        if (offline) throw http.ClientException('network down');

        http.Response json(Object b, [int status = 200]) =>
            http.Response(jsonEncode(b), status, headers: {
              'content-type': 'application/json; charset=utf-8',
            });

        switch (key) {
          case 'POST /register':
            if (registerReply != null) return registerReply!;
            return json({
              'token': 't-reg',
              'user': {
                'id': 'u-new',
                'username': (body['username'] as String).toLowerCase(),
                'displayName': (body['displayName'] as String).isEmpty
                    ? body['username']
                    : body['displayName'],
                'email': null,
                'emailVerified': false,
                'pendingEmail': body['email'],
              },
            });
          case 'POST /me/email/verify':
            if (body['code'] != '123456') {
              return json({'error': '驗證碼唔啱', 'code': 'CODE_INVALID'}, 400);
            }
            return json({
              'user': {
                'id': 'u-new',
                'username': 'ming',
                'displayName': '阿明',
                'email': 'ming@example.com',
                'emailVerified': true,
              },
            });
          case 'POST /login':
            if (loginReply != null) return loginReply!;
            return json({
              'token': 't-login',
              'user': {
                'id': 'u1',
                'username': 'ming',
                'displayName': '阿明',
                'email': verified ? 'ming@example.com' : null,
                'emailVerified': verified,
                if (!verified) 'pendingEmail': 'ming@example.com',
              },
            });
        }
        return json({'error': 'not found'}, 404);
      });
}

Future<void> _pumpLogin(
  WidgetTester tester,
  ApiClient api, {
  VoidCallback? onDone,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(420, 1200);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    home: LoginScreen(
      api: api,
      onDone: onDone ?? () {},
      social: _NoSocial(),
    ),
  ));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  late _FakeAuthServer fake;
  late MemoryCredentialStore store;

  Future<ApiClient> freshApi([Map<String, String>? initialCreds]) async {
    SharedPreferences.setMockInitialValues({});
    store = MemoryCredentialStore(initialCreds);
    final api = ApiClient(store: store, server: _server);
    await api.load(online: false);
    return api;
  }

  setUp(() {
    fake = _FakeAuthServer();
  });

  test('authTimeout 預留足夠時間俾 Argon2id + 寄信（大過一般 5 秒 timeout）', () {
    expect(ApiClient.authTimeout, greaterThan(ApiClient.timeout));
    expect(ApiClient.authTimeout, greaterThanOrEqualTo(const Duration(seconds: 15)));
  });

  group('註冊流程（LoginScreen）', () {
    testWidgets('由登入切去註冊：自動將記住嘅 Email 搬去電郵格，唔會誤當用戶名', (tester) async {
      final api = await freshApi({
        'remember_me': '1',
        'remember_user': 'tony@example.com',
        'remember_pass': 'pass1234',
      });
      await _pumpLogin(tester, api);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('login-identifier')))
            .controller!
            .text,
        'tony@example.com',
      );
      await tester.tap(find.byKey(const Key('login-toggle-mode')));
      await tester.pump();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('login-identifier')))
            .controller!
            .text,
        isEmpty,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('register-email')))
            .controller!
            .text,
        'tony@example.com',
      );
    });

    testWidgets('前端驗證：用戶名太短、含非法字元、缺電郵、電郵錯、密碼太短都即時提示且唔發請求',
        (tester) async {
      final api = await freshApi();
      await http.runWithClient(() async {
        await _pumpLogin(tester, api);
        await tester.tap(find.byKey(const Key('login-toggle-mode')));
        await tester.pump();

        // 用戶名太短
        await tester.enterText(find.byKey(const Key('login-identifier')), 'ab');
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.text('用戶名至少 3 字'), findsOneWidget);

        // 用戶名含 @（非法字元）
        await tester.enterText(
            find.byKey(const Key('login-identifier')), 'a@b.com');
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.text('用戶名只可以用英數同底線'), findsOneWidget);

        // 缺電郵
        await tester.enterText(
            find.byKey(const Key('login-identifier')), 'tony_1');
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.text('要填電郵'), findsOneWidget);

        // 電郵格式唔啱
        await tester.enterText(find.byKey(const Key('register-email')), 'bad');
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.text('電郵格式唔啱'), findsOneWidget);

        // 密碼太短
        await tester.enterText(
            find.byKey(const Key('register-email')), 'tony@example.com');
        await tester.enterText(find.byKey(const Key('login-password')), '123');
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.text('密碼至少 4 字'), findsOneWidget);

        expect(fake.calls, isEmpty);
      }, () => fake.client);
    });

    testWidgets('伺服器錯誤顯示：MAIL_FAILED、EMAIL_IN_USE、USERNAME_TAKEN、RATE_LIMITED、離線',
        (tester) async {
      final api = await freshApi();
      await http.runWithClient(() async {
        await _pumpLogin(tester, api);
        await tester.tap(find.byKey(const Key('login-toggle-mode')));
        await tester.pump();
        await tester.enterText(
            find.byKey(const Key('login-identifier')), 'tony_1');
        await tester.enterText(
            find.byKey(const Key('register-email')), 'tony@example.com');
        await tester.enterText(
            find.byKey(const Key('login-password')), 'pass1234');

        http.Response jsonRes(Object b, int status) => http.Response(
              jsonEncode(b),
              status,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
        final cases = <(http.Response, String)>[
          (
            jsonRes({'error': '寄唔到電郵', 'code': 'MAIL_FAILED'}, 502),
            '暫時寄唔到電郵',
          ),
          (
            jsonRes({'error': '電郵已用', 'code': 'EMAIL_IN_USE'}, 409),
            '呢個電郵已經有帳號',
          ),
          (
            jsonRes({'error': '撞名', 'code': 'USERNAME_TAKEN'}, 409),
            '呢個帳號名已經有人用',
          ),
          (
            jsonRes(
                {'error': '太多次', 'code': 'RATE_LIMITED', 'retryAfter': 30},
                429),
            '請 30 秒後再試',
          ),
        ];

        for (final (reply, expectedText) in cases) {
          fake.registerReply = reply;
          await tester.tap(find.byKey(const Key('login-submit')));
          await _settle(tester);
          expect(find.text(expectedText), findsOneWidget);
        }

        fake.registerReply = null;
        fake.offline = true;
        await tester.tap(find.byKey(const Key('login-submit')));
        await _settle(tester);
        expect(find.text('連唔到伺服器'), findsOneWidget);
      }, () => fake.client);
    });

    testWidgets('正常註冊 → 進入驗證碼頁 → 驗證成功完成 onDone', (tester) async {
      final api = await freshApi();
      var done = 0;
      await http.runWithClient(() async {
        await _pumpLogin(tester, api, onDone: () => done++);
        await tester.tap(find.byKey(const Key('login-toggle-mode')));
        await tester.pump();
        await tester.enterText(
            find.byKey(const Key('login-identifier')), ' ming ');
        await tester.enterText(
            find.byKey(const Key('register-email')), ' ming@example.com ');
        await tester.enterText(
            find.byKey(const Key('register-display-name')), ' 阿明 ');
        await tester.enterText(
            find.byKey(const Key('login-password')), 'pass1234');
        await tester.tap(find.byKey(const Key('login-submit')));
        await _settle(tester);

        expect(fake.bodies['POST /register'], {
          'username': 'ming',
          'password': 'pass1234',
          'displayName': '阿明',
          'email': 'ming@example.com',
        });
        expect(find.byType(EmailCodeScreen), findsOneWidget);

        await tester.enterText(find.byKey(const Key('email-code')), '123456');
        await tester.tap(find.byKey(const Key('verify-email')));
        await _settle(tester);
        expect(done, 1);
        expect(api.me?.emailVerified, isTrue);
      }, () => fake.client);
    });
  });

  group('登入流程（LoginScreen）', () {
    testWidgets('空欄位驗證、密碼錯、停用帳號都正確顯示錯誤', (tester) async {
      final api = await freshApi();
      await http.runWithClient(() async {
        await _pumpLogin(tester, api);

        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.text('請輸入 Email 或用戶名'), findsOneWidget);

        await tester.enterText(
            find.byKey(const Key('login-identifier')), 'ming@example.com');
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.text('請輸入密碼'), findsOneWidget);
        expect(fake.calls, isEmpty);

        http.Response jsonRes(Object b, int status) => http.Response(
              jsonEncode(b),
              status,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
        await tester.enterText(
            find.byKey(const Key('login-password')), 'wrongpw');
        fake.loginReply = jsonRes(
          {'error': 'Email 或密碼錯誤', 'code': 'BAD_CREDENTIALS'},
          401,
        );
        await tester.tap(find.byKey(const Key('login-submit')));
        await _settle(tester);
        expect(find.text('用戶名或密碼唔啱'), findsOneWidget);

        fake.loginReply = jsonRes(
          {'error': '帳號已停用', 'code': 'ACCOUNT_DISABLED'},
          403,
        );
        await tester.tap(find.byKey(const Key('login-submit')));
        await _settle(tester);
        expect(find.text('帳號已停用'), findsOneWidget);
      }, () => fake.client);
    });

    testWidgets('已驗證帳號登入 + 記住我 → 儲存帳密並完成 onDone', (tester) async {
      final api = await freshApi();
      var done = 0;
      await http.runWithClient(() async {
        await _pumpLogin(tester, api, onDone: () => done++);
        await tester.enterText(
            find.byKey(const Key('login-identifier')), ' ming@example.com ');
        await tester.enterText(
            find.byKey(const Key('login-password')), 'pass1234');
        // 記住我預設已勾選，唔需要再點（再點會取消勾選）
        expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
        await tester.tap(find.byKey(const Key('login-submit')));
        await _settle(tester);

        expect(done, 1);
        expect(api.token, 't-login');
        expect(api.me?.emailVerified, isTrue);
        final remembered = await api.rememberedLogin();
        expect(remembered.remember, isTrue);
        expect(remembered.username, 'ming@example.com');
        expect(remembered.password, 'pass1234');
      }, () => fake.client);
    });

    testWidgets('未驗證電郵帳號登入 → 自動引導去 EmailCodeScreen 驗證', (tester) async {
      final api = await freshApi();
      fake.verified = false;
      var done = 0;
      await http.runWithClient(() async {
        await _pumpLogin(tester, api, onDone: () => done++);
        await tester.enterText(
            find.byKey(const Key('login-identifier')), 'ming');
        await tester.enterText(
            find.byKey(const Key('login-password')), 'pass1234');
        await tester.tap(find.byKey(const Key('login-submit')));
        await _settle(tester);

        expect(find.byType(EmailCodeScreen), findsOneWidget);
        await tester.enterText(find.byKey(const Key('email-code')), '123456');
        await tester.tap(find.byKey(const Key('verify-email')));
        await _settle(tester);
        expect(done, 1);
        expect(api.me?.emailVerified, isTrue);
      }, () => fake.client);
    });
  });
}
