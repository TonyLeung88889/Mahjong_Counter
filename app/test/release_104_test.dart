// 1.0.4：一個帳號一個已驗證電郵（註冊、驗證碼、重寄冷卻、加／改電郵、忘記密碼、
// 用戶名或電郵登入）；一個帳號同一時間只可以喺一場進行中牌局（「牌局中」）。
// 窄機 320px × 1.0／1.3 字唔爆。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/auth/auth_errors.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:mahjong_counter/screens/account_screen.dart';
import 'package:mahjong_counter/screens/email_screens.dart';
import 'package:mahjong_counter/screens/login_screen.dart';
import 'package:mahjong_counter/sync/sync_controller.dart';
import 'package:mahjong_counter/sync/sync_service.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/widgets/player_picker.dart';
import 'package:mahjong_counter/roster/ranking.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const server = ServerConfig(builtInUrl: 'https://mj.test', allowCustom: false);

Map<String, dynamic> userJson({bool verified = true, String? pending}) => {
      'id': 'u1',
      'username': 'ming',
      'displayName': '阿明',
      'email': verified ? 'ming@example.com' : null,
      'emailVerified': verified,
      if (pending != null) 'pendingEmail': pending,
    };

/// 假登入伺服器。
class AuthServer {
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>>{};
  bool verified = false;
  bool resendLimited = false;
  final busySessions = <String, List<String>>{};
  final puts = <String>[];

  MockClient get client => MockClient((req) async {
        final key = '${req.method} ${req.url.path}';
        calls.add(key);
        final body = req.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(req.body) as Map<String, dynamic>;
        bodies[key] = body;
        http.Response res(Object b, [int status = 200]) =>
            http.Response(jsonEncode(b), status,
                headers: {'content-type': 'application/json; charset=utf-8'});
        switch (key) {
          case 'GET /health':
            return res({'ok': true});
          case 'POST /register':
            return res({
              'token': 't-reg',
              'user':
                  userJson(verified: false, pending: body['email'] as String),
            });
          case 'POST /login':
            return res(
                {'token': 't-login', 'user': userJson(verified: verified)});
          case 'GET /me':
            return res(userJson(verified: verified));
          case 'POST /me/email':
            return res({
              'user': userJson(
                  verified: verified, pending: body['email'] as String),
              'sent': true,
            });
          case 'POST /me/email/resend':
            return resendLimited
                ? res({'error': 'x', 'code': 'RATE_LIMITED', 'retryAfter': 42},
                    429)
                : res({'user': userJson(verified: verified), 'sent': true});
          case 'POST /me/email/verify':
            if (body['code'] != '123456') {
              return res({'error': '驗證碼唔啱', 'code': 'CODE_INVALID'}, 400);
            }
            verified = true;
            return res({'user': userJson()});
          case 'POST /auth/password/forgot':
            return res({'ok': true});
          case 'POST /auth/password/verify':
            return body['code'] == '654321'
                ? res({'resetToken': 'rt-1'})
                : res({'error': 'x', 'code': 'CODE_INVALID'}, 400);
          case 'POST /auth/password/reset':
            return res({'token': 't-new', 'user': userJson()});
          case 'POST /users/live-status':
            return res({
              'busy': ['f2']
            });
        }
        if (req.method == 'PUT' && req.url.path.startsWith('/sessions/')) {
          final id = req.url.pathSegments.last;
          final busy = busySessions[id];
          if (busy != null) {
            return res(
                {'error': 'x', 'code': 'IN_LIVE_GAME', 'userIds': busy}, 409);
          }
          puts.add(id);
          return res({'ok': true});
        }
        if (req.method == 'DELETE' && req.url.path.startsWith('/sessions/')) {
          return res({'ok': true});
        }
        return http.Response('{}', 404);
      });
}

double scale = 1.0;

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 320, double height = 900}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: home,
  ));
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

const p1 = Player(id: 'p1', name: '阿明');
const p2 = Player(id: 'p2', name: '阿強');
const p3 = Player(id: 'p3', name: '阿珍');
const p4 = Player(id: 'p4', name: '阿芬');
const p5 = Player(id: 'p5', name: '客人');
const p6 = Player(id: 'p6', name: '阿美');

void main() {
  late AuthServer fake;
  late ApiClient api;
  late GameRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  Future<ApiClient> fresh(
      {Map<String, String>? creds, bool verified = false}) async {
    SharedPreferences.setMockInitialValues({
      if (creds != null) 'me_cache': jsonEncode(userJson(verified: verified)),
    });
    final c =
        ApiClient(store: MemoryCredentialStore(creds ?? {}), server: server);
    await c.load(online: false);
    return c;
  }

  setUp(() async {
    fake = AuthServer();
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
  });

  group('ApiClient', () {
    test('註冊一定帶電郵；未驗證就唔開網上功能', () async {
      api = await fresh();
      await http.runWithClient(() async {
        final u = await api.register(
            username: 'ming',
            password: 'pw12',
            displayName: '阿明',
            email: ' Ming@Example.com ');
        expect(fake.bodies['POST /register']!['email'], 'Ming@Example.com');
        expect(u.emailVerified, isFalse);
        expect(u.pendingEmail, 'Ming@Example.com');
        expect(api.needsEmailVerification, isTrue);
        expect(api.onlineAccount, isFalse);
        await api.verifyEmail(' 123456 ');
        expect(api.me!.emailVerified, isTrue);
        expect(api.onlineAccount, isTrue);
      }, () => fake.client);
    });

    test('用戶名或電郵登入；記住我記低用嘅識別', () async {
      api = await fresh();
      await http.runWithClient(() async {
        await api.login(
            identifier: ' ming@example.com ', password: 'pw', remember: true);
        expect(fake.bodies['POST /login']!['identifier'], 'ming@example.com');
        final r = await api.rememberedLogin();
        expect(r.username, 'ming@example.com');
      }, () => fake.client);
    });

    test('重設密碼：新 token、記住我換新密碼', () async {
      api = await fresh();
      await api.setRemembered(true, username: 'ming', password: 'old');
      await http.runWithClient(() async {
        await api.forgotPassword('ming@example.com');
        final t = await api.verifyResetCode('ming@example.com', '654321');
        await api.resetPassword(
            email: 'ming@example.com', resetToken: t, password: 'newpw');
        expect(fake.bodies['POST /auth/password/reset']!['resetToken'], 'rt-1');
        expect(api.token, 't-new');
        expect((await api.rememberedLogin()).password, 'newpw');
        expect((await api.rememberedLogin()).username, 'ming');
      }, () => fake.client);
    });

    test('錯誤：retryAfter、牌局中帳號、短句', () {
      final e = ApiException('x',
          statusCode: 429, code: 'RATE_LIMITED', data: {'retryAfter': 42});
      expect(e.retryAfterSeconds, 42);
      expect(authErrorText(e), '請 42 秒後再試');
      final busy =
          ApiException('x', statusCode: 409, code: 'IN_LIVE_GAME', data: {
        'userIds': ['a', 'b']
      });
      expect(busy.isInLiveGame, isTrue);
      expect(busy.busyUserIds, {'a', 'b'});
      expect(
          authErrorText(
              ApiException('x', code: 'CODE_EXPIRED', statusCode: 400)),
          '驗證碼過咗期');
      expect(
          socialConflictText(
              ApiException('x', statusCode: 409, code: 'EMAIL_IN_USE')),
          contains('連結'));
      expect(authErrorText(ApiException('x')), '連唔到伺服器');
    });
  });

  group('同步', () {
    test('未驗證電郵：唔同步；伺服器話 403 就停', () async {
      api = await fresh(creds: {
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      });
      final sync = SyncController(repo, api);
      expect(sync.enabled, isFalse);
      sync.dispose();
    });

    test('409 IN_LIVE_GAME：記低邊個牌局中，留低下次再上；其他場照上', () async {
      api = await fresh(creds: {
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }, verified: true);
      await repo.upsertPlayer(p1);
      await repo.upsertPlayer(p2);
      await repo.linkAccount(p2.id, 'f9');
      final busy = await repo.createSession(
          title: '甲', players: const [p1, p2, p3, p4], rules: const RuleSet());
      final ok = await repo.createSession(
          title: '乙', players: const [p1, p3, p4, p5], rules: const RuleSet());
      fake.busySessions[busy.id] = ['f9'];
      await http.runWithClient(() async {
        final out = await SyncService(repo, api).syncDetailed();
        expect(out.liveConflicts, {
          busy.id: {'f9'}
        });
        expect(fake.puts, contains(ok.id));
        expect(await repo.isPendingSync(busy.id), isTrue);
        expect(await repo.isPendingSync(ok.id), isFalse);

        final sync = SyncController(repo, api);
        await sync.kick();
        expect(sync.busyAccountsIn(busy.id), {'f9'});
        // 對方完咗場：再上就得，「牌局中」消失
        fake.busySessions.clear();
        await sync.kick();
        expect(sync.busyAccountsIn(busy.id), isEmpty);
        expect(await repo.isPendingSync(busy.id), isFalse);
        sync.dispose();
      }, () => fake.client);
    });
  });

  group('一人一場（本機）', () {
    test('進行中牌局坐緊嘅帳號；換咗出去、完場、客人都唔計', () async {
      for (final p in [p1, p2, p3, p4, p5, p6]) {
        await repo.upsertPlayer(p);
      }
      await repo.linkAccount(p1.id, 'acc1');
      await repo.linkAccount(p2.id, 'acc2');
      await repo.linkAccount(p6.id, 'acc6');
      final g1 = await repo.createSession(
          title: '甲', players: const [p1, p2, p3, p4], rules: const RuleSet());
      expect(await repo.accountsInLiveGames(), {'acc1', 'acc2'});
      expect(await repo.accountsInLiveGames(exceptSession: g1.id), isEmpty);
      // p2 換出、p6 換入
      g1.swap(seat: 1, incoming: p6);
      await repo.insertSwap(g1.id, g1.swaps.last);
      expect(await repo.accountsInLiveGames(), {'acc1', 'acc6'});
      expect(await repo.accountsInSession(g1.id), {'acc1', 'acc2', 'acc6'});
      // 完場就放返
      await repo.settleSession((await repo.loadSession(g1.id))!);
      expect(await repo.accountsInLiveGames(), isEmpty);
    });

    test('候選人：牌局中嘅帳號標 busy，客人唔受影響', () {
      final list = buildCandidates(
        localPlayers: const [(id: 'p1', name: '阿明'), (id: 'p5', name: '客人')],
        accountLinks: const {'p1': 'acc1'},
        friends: const [(id: 'acc2', name: '阿強')],
        busyAccounts: const {'acc1', 'acc2'},
      );
      expect({for (final c in list) c.name: c.busy},
          {'阿強': true, '阿明': true, '客人': false});
    });
  });

  for (final k in [1.0, 1.3]) {
    group('字 ${k}x', () {
      setUp(() => scale = k);

      testWidgets('註冊：有電郵欄；建立帳號後入驗證碼，重寄有冷卻', (tester) async {
        await tester.runAsync(() async => api = await fresh());
        var done = 0;
        await http.runWithClient(() async {
          await pumpAt(tester, LoginScreen(api: api, onDone: () => done++));
          expect(find.text('Email 或用戶名'), findsOneWidget);
          expect(find.byKey(const Key('forgot-password')), findsOneWidget);
          await tester.tap(find.text('未有帳號？去註冊'));
          await settle(tester);
          expect(find.textContaining('用戶名'), findsOneWidget);
          expect(find.byKey(const Key('register-email')), findsOneWidget);
          await tester.enterText(
              find.byKey(const Key('login-identifier')), 'ming');
          await tester.enterText(
              find.byKey(const Key('register-email')), 'ming@example.com');
          await tester.enterText(find.widgetWithText(TextField, '密碼'), 'pw12');
          await tester.ensureVisible(find.text('建立帳號'));
          await tester.tap(find.text('建立帳號'));
          await settle(tester);
          expect(find.byType(EmailCodeScreen), findsOneWidget);
          expect(find.text('ming@example.com'), findsOneWidget);
          // 啱啱寄咗：重寄要等
          final resend = tester.widget<TextButton>(find.descendant(
              of: find.byKey(const Key('resend-code')),
              matching: find.byWidgetPredicate((w) => w is TextButton)));
          expect(resend.onPressed, isNull);
          expect(find.textContaining('重寄（'), findsOneWidget);
          await tester.enterText(find.byKey(const Key('email-code')), '000000');
          await tester.tap(find.byKey(const Key('verify-email')));
          await settle(tester);
          expect(find.text('驗證碼唔啱'), findsOneWidget);
          await tester.enterText(find.byKey(const Key('email-code')), '123456');
          await tester.tap(find.byKey(const Key('verify-email')));
          await settle(tester);
          expect(find.byType(EmailCodeScreen), findsNothing);
          expect(done, 1);
          expect(api.me!.emailVerified, isTrue);
          expect(tester.takeException(), isNull);
        }, () => fake.client);
      });

      testWidgets('重寄：伺服器 429 就照 retryAfter 倒數', (tester) async {
        await tester.runAsync(() async => api = await fresh(creds: {
              'auth_token': 't1',
              'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
            }));
        fake.resendLimited = true;
        await http.runWithClient(() async {
          await pumpAt(
              tester, EmailCodeScreen(api: api, email: 'ming@example.com'));
          await tester.pump(const Duration(seconds: 61));
          await settle(tester);
          expect(find.text('重寄'), findsOneWidget);
          await tester.tap(find.byKey(const Key('resend-code')));
          await settle(tester);
          expect(find.text('請 42 秒後再試'), findsOneWidget);
          expect(find.textContaining('重寄（4'), findsOneWidget);
          await tester.pump(const Duration(seconds: 43));
        }, () => fake.client);
      });

      testWidgets('忘記密碼：電郵 → 驗證碼 → 新密碼 → 已登入', (tester) async {
        await tester.runAsync(() async => api = await fresh());
        var done = 0;
        await http.runWithClient(() async {
          await pumpAt(tester, LoginScreen(api: api, onDone: () => done++));
          await tester.enterText(
              find.byKey(const Key('login-identifier')), 'ming@example.com');
          await tester.tap(find.byKey(const Key('forgot-password')));
          await settle(tester);
          expect(find.byType(ForgotPasswordScreen), findsOneWidget);
          expect(find.text('ming@example.com'), findsOneWidget,
              reason: '帶埋打咗嘅電郵');
          await tester.tap(find.byKey(const Key('reset-next')));
          await settle(tester);
          expect(fake.calls, contains('POST /auth/password/forgot'));
          await tester.enterText(find.byKey(const Key('reset-code')), '654321');
          await tester.tap(find.byKey(const Key('reset-next')));
          await settle(tester);
          await tester.enterText(find.byKey(const Key('reset-pass')), 'newpw');
          await tester.enterText(find.byKey(const Key('reset-pass2')), 'other');
          await tester.tap(find.byKey(const Key('reset-next')));
          await settle(tester);
          expect(find.text('兩次密碼唔一樣'), findsOneWidget);
          await tester.enterText(find.byKey(const Key('reset-pass2')), 'newpw');
          await tester.tap(find.byKey(const Key('reset-next')));
          await settle(tester);
          expect(find.byType(ForgotPasswordScreen), findsNothing);
          expect(done, 1);
          expect(api.token, 't-new');
          expect(tester.takeException(), isNull);
        }, () => fake.client);
      });

      testWidgets('舊帳號冇電郵：帳號頁「未有電郵／未驗證」，加電郵驗證', (tester) async {
        await tester.runAsync(() async => api = await fresh(creds: {
              'auth_token': 't1',
              'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
            }));
        await http.runWithClient(() async {
          await pumpAt(tester, AccountScreen(api: api, repo: repo));
          expect(find.text('未有電郵'), findsOneWidget);
          expect(find.byKey(const Key('email-unverified')), findsOneWidget);
          await tester.tap(find.byKey(const Key('account-email')));
          await settle(tester);
          expect(find.byType(AddEmailScreen), findsOneWidget);
          await tester.enterText(
              find.byKey(const Key('new-email')), 'ming@example.com');
          await tester.tap(find.byKey(const Key('send-code')));
          await settle(tester);
          expect(find.byType(EmailCodeScreen), findsOneWidget);
          await tester.enterText(find.byKey(const Key('email-code')), '123456');
          await tester.tap(find.byKey(const Key('verify-email')));
          await settle(tester);
          expect(find.byType(AccountScreen), findsOneWidget);
          expect(find.text('ming@example.com'), findsOneWidget);
          expect(find.text('更改'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }, () => fake.client);
      });

      testWidgets('揀人：「牌局中」揀唔到，長名唔爆', (tester) async {
        final sections = rankCandidates(
          candidates: const [
            Candidate(
                name: '黃大文 Christopher 好長好長嘅名',
                accountId: 'acc1',
                friend: true,
                busy: true),
            Candidate(name: '客人', playerId: 'p5'),
          ],
          seated: const [],
          exclude: const [],
          membership: const {},
          groupNames: const {},
          groupOrder: const [],
          sessionGroupId: null,
          query: '',
          filterGroupId: null,
        );
        Candidate? picked;
        await pumpAt(
          tester,
          Scaffold(
            body: Column(children: [
              RankedChipRow(
                  sections: sections,
                  avatars: const {},
                  onPick: (c) => picked = c),
              RankedSections(
                  sections: sections,
                  avatars: const {},
                  onPick: (c) => picked = c),
            ]),
          ),
        );
        expect(find.text(busyLabel), findsNWidgets(2));
        await tester.tap(find.byKey(const ValueKey('busy-a:acc1')).last);
        await tester.pump();
        expect(picked, isNull);
        await tester.tap(find.widgetWithText(ChoiceChip, '客人').last);
        expect(picked?.name, '客人');
        expect(tester.takeException(), isNull);
      });
    });
  }
}
