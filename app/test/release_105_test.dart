// 1.0.5：撳掣即時反應（轉圈、防連撳、輕震）、樂觀記分、刪除牌局（tombstone
// outbox）、剷走 PayMe／FPS（DB v5 遷移）、開枱冇朋友都見到入口、
// 港麻自摸倍數、Premium 頁買完自動繼續。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/billing/entitlement_service.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/screens/add_friend_screen.dart';
import 'package:mahjong_counter/screens/email_screens.dart';
import 'package:mahjong_counter/screens/login_screen.dart';
import 'package:mahjong_counter/screens/paywall_screen.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/sync/sync_controller.dart';
import 'package:mahjong_counter/sync/sync_service.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/widgets/busy_button.dart';
import 'package:mahjong_counter/widgets/player_picker.dart';
import 'package:mahjong_counter/widgets/premium_lock.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_friend_server.dart';

const server = ServerConfig(builtInUrl: 'https://mj.test', allowCustom: false);

Map<String, dynamic> me({bool verified = true}) => {
      'id': 'u1',
      'username': 'ming',
      'displayName': '阿明',
      'email': verified ? 'ming@example.com' : null,
      'emailVerified': verified,
    };

/// 可以「卡住」嘅假伺服器：[gate] 未 complete 之前所有回應都等。
class GatedServer {
  final calls = <String>[];
  Completer<void>? gate;
  final deleteStatus = <String, int>{};
  final putStatus = <String, int>{};
  bool offline = false;

  int count(String key) => calls.where((c) => c == key).length;

  MockClient get client => MockClient((req) async {
        final key = '${req.method} ${req.url.path}';
        calls.add(key);
        if (gate != null) await gate!.future;
        if (offline) throw http.ClientException('offline');
        http.Response res(Object b, [int s = 200]) =>
            http.Response(jsonEncode(b), s,
                headers: {'content-type': 'application/json; charset=utf-8'});
        if (key == 'GET /health') return res({'ok': true});
        if (key == 'POST /login') return res({'token': 't', 'user': me()});
        if (key == 'POST /register') {
          return res({'token': 't', 'user': me(verified: false)});
        }
        if (key == 'POST /me/email/verify') return res({'user': me()});
        if (key == 'GET /me') return res(me());
        if (key == 'GET /me/sessions') {
          return res({
            'sessions': [
              {
                'id': 'gone-1',
                'title': 'x',
                'startedAt': 0,
                'settledAt': 1,
                'players': [],
              },
            ],
          });
        }
        if (req.method == 'DELETE') {
          final id = req.url.pathSegments.last;
          final s = deleteStatus[id] ?? 200;
          return res(s == 200 ? {'ok': true} : {'error': 'x'}, s);
        }
        if (req.method == 'PUT') {
          final id = req.url.pathSegments.last;
          final s = putStatus[id] ?? 200;
          return res(s == 200 ? {'ok': true} : {'error': 'x'}, s);
        }
        return res({});
      });
}

double scale = 1.0;

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 320, double height = 900, EntitlementService? ent}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  Widget app = MaterialApp(
    theme: buildTheme(),
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: home,
  );
  if (ent != null) app = PremiumScope(service: ent, child: app);
  await tester.pumpWidget(app);
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

const players4 = [
  Player(id: 'a', name: '阿明'),
  Player(id: 'b', name: '阿強'),
  Player(id: 'c', name: '阿珍'),
  Player(id: 'd', name: '阿芬'),
];

void main() {
  late GatedServer fake;
  late GameRepository repo;
  final haptics = <String>[];

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    fake = GatedServer();
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
    haptics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add(call.arguments as String);
      }
      return null;
    });
  });

  Future<ApiClient> client({bool loggedIn = true, bool verified = true}) async {
    SharedPreferences.setMockInitialValues({
      if (loggedIn) 'me_cache': jsonEncode(me(verified: verified)),
    });
    final c = ApiClient(
      store: MemoryCredentialStore(loggedIn
          ? {
              'auth_token': 't1',
              'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
            }
          : {}),
      server: server,
    );
    await c.load(online: false);
    return c;
  }

  group('BusyButton', () {
    testWidgets('撳落同一個 frame 轉圈兼停用；連撳只做一次；主要掣輕震', (tester) async {
      final done = Completer<void>();
      var n = 0;
      await pumpAt(
        tester,
        Scaffold(
          body: BusyButton(
            key: const Key('b'),
            onPressed: () {
              n += 1;
              return done.future;
            },
            label: const Text('做'),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('b')));
      await tester.pump();
      expect(find.byKey(busySpinnerKey), findsOneWidget);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      await tester.tap(find.byKey(const Key('b')), warnIfMissed: false);
      await tester.pump();
      expect(n, 1);
      done.complete();
      await tester.pump();
      expect(find.byKey(busySpinnerKey), findsNothing);
      await tester.tap(find.byKey(const Key('b')));
      await tester.pump();
      expect(n, 2);
    });

    testWidgets('confirm 取消就唔做、唔轉圈', (tester) async {
      var n = 0;
      await pumpAt(
        tester,
        Scaffold(
          body: BusyButton(
            key: const Key('b'),
            confirm: () async => false,
            onPressed: () async => n += 1,
            label: const Text('刪'),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('b')));
      await tester.pump();
      expect(n, 0);
      expect(find.byKey(busySpinnerKey), findsNothing);
    });
  });

  group('撳掣即時轉圈 + 防連撳', () {
    testWidgets('登入', (tester) async {
      final api = await client(loggedIn: false);
      fake.gate = Completer();
      await http.runWithClient(() async {
        await pumpAt(tester, LoginScreen(api: api, onDone: () {}));
        await tester.enterText(
            find.byKey(const Key('login-identifier')), 'ming');
        await tester.enterText(find.widgetWithText(TextField, '密碼'), 'pw12');
        await tester.ensureVisible(find.byKey(const Key('login-submit')));
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.byKey(busySpinnerKey), findsOneWidget);
        await tester.tap(find.byKey(const Key('login-submit')),
            warnIfMissed: false);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        expect(fake.count('POST /login'), 1);
        fake.gate!.complete();
        await settle(tester);
      }, () => fake.client);
    });

    testWidgets('註冊', (tester) async {
      final api = await client(loggedIn: false);
      fake.gate = Completer();
      await http.runWithClient(() async {
        await pumpAt(tester, LoginScreen(api: api, onDone: () {}),
            height: 1400);
        await tester.tap(find.text('未有帳號？去註冊'));
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login-identifier')), 'ming');
        await tester.enterText(
            find.widgetWithText(TextField, '電郵'), 'm@example.com');
        await tester.enterText(find.widgetWithText(TextField, '密碼'), 'pw12');
        await tester.tap(find.byKey(const Key('login-submit')));
        await tester.pump();
        expect(find.byKey(busySpinnerKey), findsOneWidget);
        await tester.tap(find.byKey(const Key('login-submit')),
            warnIfMissed: false);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        expect(fake.count('POST /register'), 1);
        fake.gate!.complete();
        await settle(tester);
      }, () => fake.client);
    });

    testWidgets('驗證碼（包括鍵盤 Enter 都唔會重複送）', (tester) async {
      final api = await client(verified: false);
      fake.gate = Completer();
      await http.runWithClient(() async {
        await pumpAt(
            tester, EmailCodeScreen(api: api, email: 'ming@example.com'));
        await tester.enterText(find.byKey(const Key('email-code')), '123456');
        await tester.tap(find.byKey(const Key('verify-email')));
        await tester.pump();
        expect(find.byKey(busySpinnerKey), findsOneWidget);
        await tester.tap(find.byKey(const Key('verify-email')),
            warnIfMissed: false);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        expect(fake.count('POST /me/email/verify'), 1);
        fake.gate!.complete();
        await settle(tester);
      }, () => fake.client);
    });

    testWidgets('加好友', (tester) async {
      final friends = FakeFriendServer();
      SharedPreferences.setMockInitialValues({
        'server_url': 'https://mj.test',
        'me_cache': jsonEncode(fakeUser('u1', 'ming', '阿明')),
      });
      final api = ApiClient(store: MemoryCredentialStore({'auth_token': 't1'}));
      await api.load(online: false);
      await http.runWithClient(() async {
        await pumpAt(
            tester, AddFriendScreen(api: api, avatarOf: (_) async => null),
            width: 390, height: 1800);
        friends.hang = true;
        final add = find
            .descendant(
              of: find
                  .ancestor(
                      of: find.text('梁朝偉'),
                      matching: find.byWidgetPredicate(
                          (w) => w is SizedBox && w.width == 152))
                  .first,
              matching: find.text('加好友'),
            )
            .first;
        await tester.tap(add);
        await tester.pump();
        expect(find.byKey(busySpinnerKey), findsWidgets);
        expect(haptics, isNotEmpty);
        await tester.tap(add, warnIfMissed: false);
        await tester.pump();
        expect(
            friends.calls.where((c) => c.contains('/friends/request')).length,
            1);
        // 等請求逾時，收拾 timer
        await tester.pump(const Duration(minutes: 1));
      }, () => friends.client);
    });

    testWidgets('開始記分：轉圈、連撳只開一場', (tester) async {
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}),
          height: 2400);
      await tester.ensureVisible(find.byKey(const Key('start-game')));
      await tester.tap(find.byKey(const Key('start-game')));
      await tester.pump();
      expect(find.byKey(busySpinnerKey), findsOneWidget);
      await tester.tap(find.byKey(const Key('start-game')),
          warnIfMissed: false);
      await settle(tester);
      final n = await tester.runAsync(() => repo.listSessions());
      expect(n!.length, 1);
    });

    test('同步：撳「同步」即刻變「同步中」，唔使等網絡', () async {
      final api = await client();
      fake.gate = Completer();
      await http.runWithClient(() async {
        final sync = SyncController(repo, api);
        expect(sync.enabled, isTrue);
        final f = sync.syncNow();
        expect(sync.state, SyncState.syncing);
        fake.gate!.complete();
        await f;
        sync.dispose();
      }, () => fake.client);
    });
  });

  group('樂觀記分', () {
    test('記鋪／Undo 即刻更新畫面，寫磁碟喺背後排隊', () async {
      final s = await repo.createSession(
          title: 't', players: players4, rules: const RuleSet());
      final game = GameController(s, repo);
      var notified = 0;
      game.addListener(() => notified += 1);
      final f = game.record(const HandDraft(
          type: HandType.discard, winnerIds: ['a'], discarderId: 'b', faan: 3));
      // 未 await：記憶體同畫面已經更新
      expect(game.hands.length, 1);
      expect(notified, 1);
      final u = game.undo();
      expect(game.hands, isEmpty);
      await Future.wait([f, u]);
      await game.idle;
      final saved = await repo.loadSession(s.id);
      expect(saved!.hands, isEmpty, reason: '寫入次序保持（記完先 Undo）');
    });
  });

  group('刪除牌局', () {
    Future<GameSession> settledGame() async {
      final s = await repo.createSession(
          title: '錯開', players: players4, rules: const RuleSet());
      s.record(const HandDraft(
          type: HandType.discard, winnerIds: ['a'], discarderId: 'b', faan: 3));
      await repo.insertHand(s.id, s.hands.last);
      await repo.settleSession(s);
      return s;
    }

    test('本機即刻刪、對帳還原、tombstone 排隊；同步推 DELETE 後清走', () async {
      final s = await settledGame();
      expect((await repo.ledgerFor('a')).single.netFromMyView, 8);
      await repo.deleteSession(s.id);
      expect(await repo.listSessions(), isEmpty);
      expect(await repo.ledgerFor('a'), isEmpty, reason: '對帳數字還原');
      expect(await repo.tombstonedIds(), {s.id});
      expect(await repo.pendingSyncCount(), 1);

      final api = await client();
      await http.runWithClient(() async {
        // 離線：留低下次再推
        fake.offline = true;
        await SyncService(repo, api).syncDetailed();
        expect(await repo.tombstonedIds(), {s.id});
        fake.offline = false;
        await SyncService(repo, api).syncDetailed();
        expect(fake.count('DELETE /sessions/${s.id}'), 2);
        expect(await repo.tombstonedIds(), isEmpty);
      }, () => fake.client);
    });

    test('唔係枱主（403）／伺服器冇（404）：本機刪咗就算，唔會卡住', () async {
      await repo.deleteSession('x1');
      await repo.deleteSession('x2');
      fake.deleteStatus['x1'] = 403;
      fake.deleteStatus['x2'] = 404;
      final api = await client();
      await http.runWithClient(() async {
        await SyncService(repo, api).syncDetailed();
      }, () => fake.client);
      expect(await repo.tombstonedIds(), isEmpty);
    });

    test('伺服器話已刪（410）：本機都刪，唔再上傳；已刪嘅唔會由伺服器清單出返嚟', () async {
      final s = await repo.createSession(
          title: 't', players: players4, rules: const RuleSet());
      fake.putStatus[s.id] = 410;
      final api = await client();
      await repo.deleteSession('gone-1');
      fake.deleteStatus['gone-1'] = 500; // 未推到：仲喺 outbox
      await http.runWithClient(() async {
        await SyncService(repo, api).syncDetailed();
        expect(await repo.loadSession(s.id), isNull);
        final remote = await SyncService(repo, api).remoteRecords();
        expect(remote.where((r) => r.id == 'gone-1'), isEmpty);
      }, () => fake.client);
    });
  });

  group('DB v5', () {
    test('舊 v4：剷走 players／accounts 嘅 payme／fps，資料、頭像、連結照留', () async {
      final dir = await Directory.systemTemp.createTemp('mj105');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/old.sqlite';
      final old = await openDatabase(path, version: 4, onCreate: (db, _) async {
        await db.execute('CREATE TABLE players (id TEXT PRIMARY KEY, '
            'name TEXT NOT NULL, payme TEXT, fps TEXT, created_at INTEGER NOT NULL'
            ', avatar BLOB, account_id TEXT)');
        await db.execute('CREATE TABLE accounts (id TEXT PRIMARY KEY, '
            'handle TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL, '
            'pin_hash TEXT NOT NULL, payme TEXT, fps TEXT, '
            'created_at INTEGER NOT NULL)');
        await db.insert('players', {
          'id': 'p1',
          'name': '阿明',
          'payme': '9123',
          'fps': '1',
          'created_at': 1,
          'avatar': Uint8List.fromList([1, 2, 3]),
          'account_id': 'u9',
        });
        await db.insert('accounts', {
          'id': 'a1',
          'handle': 'h',
          'display_name': 'H',
          'pin_hash': 'x',
          'payme': '1',
          'created_at': 1,
        });
      });
      await old.close();
      final db = await AppDatabase.openAt(path);
      addTearDown(db.db.close);
      // 而家 schema 係最新 version（含 v5 剷 payme／fps、v6 圈子圖示、v7 預設玩法等）
      expect(await db.db.getVersion(), AppDatabase.schemaVersion);
      for (final t in ['players', 'accounts']) {
        final cols = [
          for (final c in await db.db.rawQuery('PRAGMA table_info($t)'))
            c['name']
        ];
        expect(cols, isNot(contains('payme')));
        expect(cols, isNot(contains('fps')));
      }
      final groupCols = {
        for (final c in await db.db.rawQuery('PRAGMA table_info(groups)'))
          c['name']
      };
      expect(groupCols, contains('rules_json'));
      final p = (await db.db.query('players')).single;
      expect(p['name'], '阿明');
      expect(p['account_id'], 'u9');
      expect(p['avatar'], [1, 2, 3]);
      expect((await db.db.query('accounts')).single['handle'], 'h');
      expect(await db.db.query('session_tombstones'), isEmpty);
    });

    test('Player／RemoteUser 唔再有收款資料；舊 JSON 帶 payme 都照讀', () {
      final p = Player.fromJson({'id': 'x', 'name': 'X', 'payme': '1'});
      expect(p.toJson().keys, ['id', 'name']);
      final u = RemoteUser.fromJson(
          {'id': 'x', 'username': 'x', 'payme': '1', 'fps': '2'});
      expect(u.toJson().containsKey('payme'), isFalse);
    });
  });

  group('開枱', () {
    for (final s in [1.0, 1.3]) {
      testWidgets('冇朋友：顯示「未有朋友」同「去好友」掣（${s}x 320px）', (tester) async {
        scale = s;
        addTearDown(() => scale = 1.0);
        final api = await client();
        await pumpAt(
            tester, SetupScreen(repo: repo, api: api, onStarted: () {}),
            height: 2400);
        expect(find.byKey(const ValueKey('no-friends')), findsOneWidget);
        expect(find.text(noFriendsLabel), findsOneWidget);
        expect(find.byKey(const ValueKey('setup-add-friend')), findsOneWidget);
        expect(find.text(addFriendLabel), findsOneWidget);
        expect(find.text('你可能認識'), findsNothing,
            reason: '推薦好友唔可以喺開枱頁');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('冇伺服器：照顯示「未有朋友」，冇「去好友」掣', (tester) async {
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}),
          height: 2400);
      expect(find.text(noFriendsLabel), findsOneWidget);
      expect(find.byKey(const ValueKey('setup-add-friend')), findsNothing);
    });

    testWidgets('自摸倍數：固定 1.5 倍；開枱唔再揀；番數表跟住', (tester) async {
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}),
          height: 3000);
      expect(find.byKey(const ValueKey('zimo-x1.5')), findsNothing);
      expect(find.byKey(const ValueKey('zimo-x2.0')), findsNothing);
      expect(find.byKey(const ValueKey('zimo-custom')), findsNothing);
      expect(find.textContaining('自摸共收'), findsWidgets);
      // 預設 10番 \$128：3番出銃 \$8 → 共收 \$12，每家 \$4
      expect(find.text('\$4'), findsWidgets);
      expect(find.text('\$12'), findsWidgets);
    });
  });

  group('Premium', () {
    testWidgets('撳鎖住功能 → Premium 頁；伺服器確認買咗就自動返去開功能', (tester) async {
      final api = await client();
      final ent = EntitlementService(api);
      await pumpAt(
        tester,
        Scaffold(
          body: OnlineFeatureButton(
            api: api,
            icon: Icons.people_outline,
            label: '好友',
            builder: (_) => const Scaffold(body: Text('好友頁')),
          ),
        ),
        ent: ent,
      );
      await tester.tap(find.text('好友'));
      await tester.pumpAndSettle();
      expect(find.byType(PaywallScreen), findsOneWidget);
      await ent.apply(const BillingStatus(premium: true));
      await tester.pumpAndSettle();
      expect(find.byType(PaywallScreen), findsNothing);
      expect(find.text('好友頁'), findsOneWidget);
    });

    testWidgets('免費用戶見到「解鎖 Premium」；伺服器話免費開放就唔見', (tester) async {
      final api = await client();
      final ent = EntitlementService(api);
      await pumpAt(tester, Scaffold(body: UnlockPremiumButton(api: api)),
          ent: ent);
      expect(find.text(unlockPremiumLabel), findsOneWidget);
      await ent.apply(BillingStatus.fromJson(
          {'premium': true, 'required': false, 'graceDays': 3}));
      await tester.pump();
      expect(find.text(unlockPremiumLabel), findsNothing);
      expect(ent.freeForAll, isTrue);
    });

    test('權益快取太舊就唔當 Premium（等伺服器再確認）', () async {
      final api = await client();
      var now = DateTime(2026, 1, 1);
      final ent = EntitlementService(api, clock: () => now);
      await ent.apply(const BillingStatus(premium: true));
      expect(ent.isPremium, isTrue);
      now = now.add(EntitlementService.revalidateAfter);
      expect(ent.needsRevalidate, isTrue);
      now = now.add(EntitlementService.cacheMaxAge);
      expect(ent.isPremium, isFalse);
    });
  });
}
