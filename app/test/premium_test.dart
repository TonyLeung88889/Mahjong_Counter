// Freemium + 帳號連結：權益快取／寬限期、402 轉返本機（資料唔會唔見）、
// 升級 Premium 頁、鎖、連結帳號、Google／Apple 登入掣、窄畫面。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/widgets/busy_button.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/auth/social_sign_in.dart';
import 'package:mahjong_counter/billing/billing_service.dart';
import 'package:mahjong_counter/billing/entitlement_service.dart';
import 'package:mahjong_counter/billing/purchase_flow.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/screens/linked_accounts_card.dart';
import 'package:mahjong_counter/screens/login_screen.dart';
import 'package:mahjong_counter/screens/paywall_screen.dart';
import 'package:mahjong_counter/sync/sync_controller.dart';
import 'package:mahjong_counter/widgets/premium_lock.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const user = {
  'id': 'u1',
  'username': 'ming',
  'displayName': '阿明',
  'emailVerified': true,
};
const accountToken = '11111111-2222-3333-4444-555555555555';

class FakeServer {
  bool premium = false;
  DateTime? expires;
  bool hasPassword = true;
  final identities = <Map<String, dynamic>>[];
  final calls = <String>[];
  final bodies = <String, Map<String, dynamic>>{};
  int puts = 0;

  Map<String, dynamic> billing() => {
        'premium': premium,
        'accountToken': accountToken,
        'graceDays': 3,
        if (expires != null)
          'entitlement': {
            'expiresAt': expires!.millisecondsSinceEpoch,
            'platform': 'google',
          },
      };

  Map<String, dynamic> ids() =>
      {'hasPassword': hasPassword, 'identities': identities};

  MockClient get client => MockClient((req) async {
        final key = '${req.method} ${req.url.path}';
        calls.add(key);
        if (req.body.isNotEmpty) {
          bodies[key] = jsonDecode(req.body) as Map<String, dynamic>;
        }
        http.Response ok(Object b) => http.Response(jsonEncode(b), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
        final path = req.url.path;
        if (path == '/health') return ok({'ok': true});
        if (path == '/me') return ok({...user, 'billing': billing()});
        if (path == '/billing/status') return ok(billing());
        if (path == '/billing/verify') {
          premium = true;
          expires = DateTime.now().add(const Duration(days: 30));
          return ok(billing());
        }
        if (req.method == 'PUT' && path.startsWith('/sessions/')) {
          if (!premium) {
            return http.Response(
                jsonEncode({'error': '要 Premium', 'code': 'PREMIUM_REQUIRED'}),
                402,
                headers: {'content-type': 'application/json; charset=utf-8'});
          }
          puts += 1;
          return ok({'ok': true});
        }
        if (path == '/me/identities') return ok(ids());
        if (path.startsWith('/me/identities/')) {
          final provider = path.split('/').last;
          if (req.method == 'POST') {
            identities
                .add({'provider': provider, 'email': '$provider@mail.com'});
          } else {
            identities.removeWhere((i) => i['provider'] == provider);
          }
          return ok(ids());
        }
        if (path == '/auth/google') {
          return ok({'token': 'tg', 'user': user, 'created': true});
        }
        return http.Response('{}', 404);
      });
}

class FakeBilling implements BillingService {
  final _ctrl = StreamController<StorePurchase>.broadcast();
  String? boughtWith;
  int completed = 0;
  int restored = 0;
  bool hasProduct = true;

  @override
  Future<bool> available() async => true;
  @override
  Future<StoreProduct?> product() async => hasProduct
      ? const StoreProduct(id: 'premium_monthly', price: 'HK\$18.00')
      : null;
  @override
  Future<void> buy(StoreProduct p, {required String accountToken}) async {
    boughtWith = accountToken;
    _ctrl.add(const StorePurchase(
      state: StorePurchaseState.purchased,
      verifiable: VerifiablePurchase.google('play-token'),
    ));
  }

  @override
  Future<void> restore() async => restored += 1;
  @override
  Stream<StorePurchase> get purchases => _ctrl.stream;
  @override
  Future<void> complete(StorePurchase p) async => completed += 1;
}

class FakeSocial implements SocialSignIn {
  FakeSocial({this.google_ = true, this.apple_ = true});
  final bool google_;
  final bool apple_;
  @override
  bool get googleAvailable => google_;
  @override
  bool appleAvailable(String serverUrl) => apple_;
  @override
  Future<SocialCredential?> google() async =>
      const SocialCredential.google('g-id-token');
  @override
  Future<SocialCredential?> apple(String serverUrl) async =>
      const SocialCredential.apple('a-id-token', rawNonce: 'raw-n');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeServer server;
  late ApiClient api;
  late DateTime now;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  Future<T> net<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => server.client);

  Future<void> signedIn() async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(user),
    });
    api = ApiClient(
      store: MemoryCredentialStore({
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }),
    );
    await net(() => api.load(online: false));
  }

  setUp(() async {
    server = FakeServer();
    now = DateTime.now();
    await signedIn();
  });

  group('權益快取', () {
    test('到期 + 寬限期內有效，之後轉返免費；快取跟用戶', () async {
      final ent = EntitlementService(api, clock: () => now);
      expect(ent.isPremium, isFalse);
      await ent.apply(BillingStatus(
        premium: true,
        expiresAt: now.add(const Duration(days: 1)),
        accountToken: accountToken,
      ));
      expect(ent.isPremium, isTrue);
      expect(ent.onlineAllowed, isTrue);

      now = now.add(const Duration(days: 3)); // 過期 2 日：寬限期內
      expect(ent.isPremium, isTrue);
      now = now.add(const Duration(days: 2)); // 過期 4 日
      expect(ent.isPremium, isFalse);

      // 重開 App：讀返快取（唔使連網）
      now = DateTime.now();
      final again = EntitlementService(api, clock: () => now);
      await again.load();
      expect(again.isPremium, isTrue);
      expect(again.status?.accountToken, accountToken);

      // 換咗第二個帳號：唔會用到人哋嘅快取
      api.me = const RemoteUser(
        id: 'u2',
        username: 'other',
        displayName: 'x',
        emailVerified: true,
      );
      expect(again.isPremium, isFalse);
    });

    test('refresh 用 /me 帶返嚟嘅狀態；離線就保留快取', () async {
      server.premium = true;
      await net(() => api.fetchMe());
      final ent = EntitlementService(api);
      await net(ent.refresh);
      expect(ent.isPremium, isTrue);
      expect(server.calls, isNot(contains('GET /billing/status')));

      await net(() => http.runWithClient(
            ent.refresh,
            () => MockClient((_) async => throw http.ClientException('down')),
          ));
      expect(ent.isPremium, isTrue, reason: '離線唔會當過期');
    });
  });

  group('過期轉返本機', () {
    late GameRepository repo;
    late SyncController sync;
    late EntitlementService ent;

    setUp(() async {
      repo = GameRepository(await AppDatabase.openAt(inMemoryDatabasePath));
      for (final p in const [
        Player(id: 'me', name: '阿明'),
        Player(id: 'a', name: '阿強'),
        Player(id: 'b', name: '阿珍'),
        Player(id: 'c', name: '阿芬'),
      ]) {
        await repo.upsertPlayer(p);
      }
      await repo.setMePlayerId('me');
      ent = EntitlementService(api);
      // 上次快取：仲係 Premium（但伺服器其實已經過期）
      await ent.apply(BillingStatus(
        premium: true,
        expiresAt: DateTime.now().add(const Duration(days: 10)),
      ));
      sync = SyncController(repo, api,
          entitlements: ent, debounce: const Duration(milliseconds: 20));
    });
    tearDown(() => sync.dispose());

    test('伺服器回 402：停同步、鎖返、本機牌局照留；再訂閱自動推', () async {
      await net(() async {
        final s = await repo.createSession(
          title: '今晚',
          players: const [
            Player(id: 'me', name: '阿明'),
            Player(id: 'a', name: '阿強'),
            Player(id: 'b', name: '阿珍'),
            Player(id: 'c', name: '阿芬'),
          ],
          rules: const RuleSet(),
        );
        await sync.kick();
        expect(ent.isPremium, isFalse, reason: '402 → 過期');
        expect(sync.state, SyncState.disabled);
        expect(sync.enabled, isFalse);
        expect(await repo.loadSession(s.id), isNotNull, reason: '資料唔會唔見');
        expect(await repo.isPendingSync(s.id), isTrue, reason: '留住等再上傳');

        // 停咗：再改都唔會推（唔會 402 轟炸）
        server.calls.clear();
        await sync.kick();
        expect(server.calls, isEmpty);

        // 再訂閱：權益一變就自動推返
        server.premium = true;
        await ent.apply(BillingStatus(
          premium: true,
          expiresAt: DateTime.now().add(const Duration(days: 30)),
        ));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await pumpEventQueue();
        expect(server.puts, 1);
        expect(await repo.isPendingSync(s.id), isFalse);
      });
    });
  });

  Widget host(Widget child, EntitlementService ent, {PurchaseFlow? flow}) {
    Widget app = MaterialApp(home: child);
    if (flow != null) app = PurchaseScope(flow: flow, child: app);
    return PremiumScope(service: ent, child: app);
  }

  group('升級 Premium 頁', () {
    testWidgets('未登入：要先登入；登入咗：顯示商店價錢、訂閱 → 伺服器驗證 → Premium', (tester) async {
      await tester.runAsync(() async {
        final billing = FakeBilling();
        final ent = EntitlementService(api);
        await net(() async {
          final flow =
              PurchaseFlow(billing: billing, api: api, entitlements: ent);
          await tester
              .pumpWidget(host(PaywallScreen(api: api), ent, flow: flow));
          await flow.loadProduct();
          await tester.pump();
          expect(find.text('Premium'), findsOneWidget);
          expect(find.text('HK\$18.00 / 月'), findsOneWidget);
          for (final b in premiumBenefits) {
            expect(find.text(b.$2), findsOneWidget);
          }
          expect(find.text('恢復購買'), findsOneWidget);
          expect(find.text('使用條款'), findsOneWidget);
          expect(find.text('私隱政策'), findsOneWidget);

          await tester.tap(find.byKey(const Key('paywall-subscribe')));
          await tester.pump();
          expect(find.byKey(busySpinnerKey), findsOneWidget,
              reason: '撳落同一個 frame 就轉圈');
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
          expect(billing.boughtWith, accountToken,
              reason: '買嗰陣傳帳號識別（obfuscatedAccountId／appAccountToken）');
          expect(server.bodies['POST /billing/verify'],
              {'platform': 'google', 'purchaseToken': 'play-token'});
          expect(billing.completed, 1, reason: '伺服器確認咗先完成交易');
          expect(ent.isPremium, isTrue);
          expect(find.textContaining('已訂閱 · 續期'), findsOneWidget);

          await tester.tap(find.text('恢復購買'));
          await tester.pump();
          expect(billing.restored, 1);
          flow.dispose();
        });
      });
    });

    testWidgets('未登入：顯示「登入後訂閱」', (tester) async {
      api.me = null;
      final ent = EntitlementService(api);
      final flow =
          PurchaseFlow(billing: FakeBilling(), api: api, entitlements: ent);
      await tester.pumpWidget(host(PaywallScreen(api: api), ent, flow: flow));
      expect(find.text('登入後訂閱'), findsOneWidget);
      expect(find.text('訂閱'), findsNothing);
      flow.dispose();
    });

    testWidgets('冇商店（側載 APK）：唔可以訂閱，debug 有測試開關', (tester) async {
      final ent = EntitlementService(api);
      await tester.pumpWidget(host(PaywallScreen(api: api), ent));
      expect(find.text('要用 Google Play／App Store 版先可以訂閱'), findsOneWidget);
      final sub = tester.widget<ButtonStyleButton>(find.descendant(
          of: find.byKey(const Key('paywall-subscribe')),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
      expect(sub.onPressed, isNull);
      // debug build 先有（release 用 kDebugMode 剷走）
      await tester.ensureVisible(find.byKey(const Key('debug-premium')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('debug-premium')));
      await tester.pump();
      expect(ent.isPremium, isTrue);
    });
  });

  group('鎖', () {
    testWidgets('冇 Premium：好友掣有鎖，撳開升級頁；有就開功能', (tester) async {
      final ent = EntitlementService(api);
      await tester.pumpWidget(host(
        Scaffold(
          body: OnlineFeatureButton(
            api: api,
            icon: Icons.people_outline,
            label: '好友',
            builder: (_) => const Scaffold(body: Text('好友頁')),
          ),
        ),
        ent,
      ));
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      await tester.tap(find.text('好友'));
      await tester.pumpAndSettle();
      expect(find.byType(PaywallScreen), findsOneWidget);
      expect(find.text('好友頁'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await ent.apply(const BillingStatus(premium: true));
      await tester.pump();
      expect(find.byIcon(Icons.lock_outline), findsNothing);
      await tester.tap(find.text('好友'));
      await tester.pumpAndSettle();
      expect(find.text('好友頁'), findsOneWidget);
    });
  });

  group('連結帳號', () {
    testWidgets('連結 Apple，解除 Google；最後一個登入方法唔可以解除', (tester) async {
      server.hasPassword = false; // Google 開嘅帳號
      server.identities.add({'provider': 'google', 'email': 'ming@gmail.com'});
      await tester.runAsync(() async {
        await net(() async {
          await tester.pumpWidget(MaterialApp(
            home: Scaffold(
              body: LinkedAccountsCard(api: api, social: FakeSocial()),
            ),
          ));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          expect(find.text('連結帳號'), findsOneWidget);
          expect(find.text('ming@gmail.com'), findsOneWidget);
          TextButton unlinkGoogle() =>
              tester.widget<TextButton>(find.descendant(
                  of: find.byKey(const Key('linked-google')),
                  matching: find.byType(TextButton)));
          expect(unlinkGoogle().onPressed, isNull, reason: '最後一個登入方法');

          await tester.tap(find.descendant(
              of: find.byKey(const Key('linked-apple')),
              matching: find.text('連結')));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          expect(server.bodies['POST /me/identities/apple'],
              {'identityToken': 'a-id-token', 'rawNonce': 'raw-n'});
          expect(find.text('apple@mail.com'), findsOneWidget);
          expect(unlinkGoogle().onPressed, isNotNull);

          await tester.tap(find.descendant(
              of: find.byKey(const Key('linked-google')),
              matching: find.text('解除')));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          expect(server.calls, contains('DELETE /me/identities/google'));
          expect(find.text('ming@gmail.com'), findsNothing);
        });
      });
    });

    testWidgets('登入頁：Google／Apple 掣（有設定先出），登入成功', (tester) async {
      api.me = null;
      var done = 0;
      await tester.runAsync(() async {
        await net(() async {
          await tester.pumpWidget(MaterialApp(
            home: LoginScreen(
                api: api, onDone: () => done++, social: FakeSocial()),
          ));
          await tester.pump();
          await tester.scrollUntilVisible(
              find.byKey(const Key('login-google')), 100,
              scrollable: find.byType(Scrollable).first);
          expect(find.byKey(const Key('login-apple')), findsOneWidget);
          expect(find.text('記住我'), findsOneWidget);
          await tester.ensureVisible(find.byKey(const Key('login-google')));
          await tester.pump();
          await tester.tap(find.byKey(const Key('login-google')));
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await tester.pump();
          expect(server.bodies['POST /auth/google'], {'idToken': 'g-id-token'});
          expect(done, 1);
          expect(api.me?.id, 'u1');
          expect(api.token, 'tg');
        });
      });
    });

    testWidgets('冇設定 client id：唔出 Google／Apple 掣', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: LoginScreen(
          api: api,
          onDone: () {},
          social: FakeSocial(google_: false, apple_: false),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const Key('login-google')), findsNothing);
      expect(find.byKey(const Key('login-apple')), findsNothing);
    });
  });

  group('窄畫面 320px', () {
    for (final scale in [1.0, 1.3]) {
      testWidgets('字 ${scale}x 升級頁 + 連結帳號 + 登入', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        server.identities.add({
          'provider': 'google',
          'email': 'a-very-long-email-address-for-testing@gmail.com',
        });
        Widget scaled(Widget w) => MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 640),
                textScaler: TextScaler.linear(scale),
              ),
              child: w,
            );
        final ent = EntitlementService(api);
        final flow =
            PurchaseFlow(billing: FakeBilling(), api: api, entitlements: ent);
        await tester.runAsync(() async {
          await net(() async {
            await flow.loadProduct();
            await tester.pumpWidget(
                host(scaled(PaywallScreen(api: api)), ent, flow: flow));
            await tester.pump();
            expect(tester.takeException(), isNull);

            await tester.pumpWidget(MaterialApp(
              home: scaled(Scaffold(
                body: LinkedAccountsCard(api: api, social: FakeSocial()),
              )),
            ));
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump();
            expect(find.text('連結帳號'), findsOneWidget);
            expect(tester.takeException(), isNull);

            api.me = null;
            await tester.pumpWidget(MaterialApp(
              home: scaled(
                  LoginScreen(api: api, onDone: () {}, social: FakeSocial())),
            ));
            await tester.pump();
            expect(tester.takeException(), isNull);
          });
        });
        flow.dispose();
      });
    }
  });
}
