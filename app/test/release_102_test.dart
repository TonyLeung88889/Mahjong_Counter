// 1.0.2：牌局統計、全部／港麻／跑馬仔篩選、參與者直播（唯讀、輪詢、找數停）、
// 伺服器斷咗自動轉本機（/health）、刪除帳號。窄機 320px × 1.0／1.3 字唔爆。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/billing/entitlement_service.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/live/live_feed.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/screens/account_screen.dart';
import 'package:mahjong_counter/screens/friend_profile_screen.dart';
import 'package:mahjong_counter/screens/game_stats_screen.dart';
import 'package:mahjong_counter/screens/hand_ledger_screen.dart';
import 'package:mahjong_counter/screens/live_game_screen.dart';
import 'package:mahjong_counter/screens/profile_screen.dart';
import 'package:mahjong_counter/screens/table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/sync/sync_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/widgets/live_games_section.dart';
import 'package:mahjong_counter/widgets/format.dart';
import 'package:mahjong_counter/widgets/sync_status.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const me = Player(id: 'me', name: '陳大文 Christopher');
const a = Player(id: 'a', name: '歐陽小明明明明明');
const b = Player(id: 'b', name: 'Alexandra Wong');
const c = Player(id: 'c', name: '司徒嘉欣嘉欣');
const d = Player(id: 'd', name: '張家輝（替補）長名');
const user = {
  'id': 'u1',
  'username': 'ming',
  'displayName': '阿明',
  'emailVerified': true,
};

/// 一砲兩響 + 自摸 + 換人 + 流局。
GameSession sampleGame({String id = 'g1'}) {
  final s = GameSession(
    id: id,
    title: '星期五長名局',
    players: const [me, a, b, c],
    rules: const RuleSet(capFaan: 13, capMoney: 4096),
  );
  s.record(const HandDraft(
      type: HandType.discard,
      winnerIds: ['a', 'b'],
      discarderId: 'me',
      faan: 13));
  s.record(
      const HandDraft(type: HandType.selfDraw, winnerIds: ['c'], faan: 10));
  s.swap(seat: 3, incoming: d); // 阿 c 離場
  s.record(
      const HandDraft(type: HandType.selfDraw, winnerIds: ['d'], faan: 12));
  s.record(const HandDraft(type: HandType.draw, winnerIds: []));
  return s;
}

double scale = 1.0;

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 320, double height = 1400}) async {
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
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

String rowText(WidgetTester tester, String playerId) => tester
    .widgetList<Text>(find.descendant(
        of: find.byKey(Key('stats-$playerId')), matching: find.byType(Text)))
    .map((t) => t.data)
    .join('|');

/// 假伺服器：/health 開關、直播牌局、刪帳號。
class LiveServer {
  bool up = true;
  final calls = <String>[];
  Map<String, dynamic>? session;
  List<Map<String, dynamic>> live = [];
  bool deleted = false;
  final puts = <Map<String, dynamic>>[];

  MockClient get client => MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (!up) throw http.ClientException('Connection refused');
        http.Response ok(Object body) => http.Response(jsonEncode(body), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
        final path = req.url.path;
        if (path == '/health') return ok({'ok': true});
        if (path == '/me' && req.method == 'DELETE') {
          deleted = true;
          return ok({'deleted': true, 'manageSubscriptionInStore': true});
        }
        if (path == '/me') return ok(user);
        if (path == '/me/live-sessions') return ok({'sessions': live});
        if (path.startsWith('/sessions/') && req.method == 'GET') {
          return session == null
              ? http.Response(jsonEncode({'error': '搵唔到'}), 404,
                  headers: {'content-type': 'application/json; charset=utf-8'})
              : ok(session!);
        }
        if (req.method == 'PUT') {
          puts.add(jsonDecode(req.body) as Map<String, dynamic>);
          return ok({'ok': true});
        }
        if (path == '/me/sessions') return ok({'sessions': []});
        return http.Response('{}', 404);
      });
}

Map<String, dynamic> liveJson(GameSession g, {bool live = true, int v = 1}) => {
      'id': g.id,
      'title': g.title,
      'ownerName': '主持阿強',
      'live': live,
      'updatedAt': v,
      'players': [
        for (final s in g.standings().values)
          {'key': s.player.id, 'name': s.player.name, 'net': s.net},
      ],
      'game': encodeSession(g),
    };

void main() {
  late GameRepository repo;
  late LiveServer server;
  late ApiClient api;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  Future<ApiClient> signedIn() async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(user),
    });
    final c = ApiClient(
      store: MemoryCredentialStore({
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }),
    );
    await c.load(online: false);
    return c;
  }

  setUp(() async {
    server = LiveServer();
    // 每個測試用自己嘅 DB（in-memory 預設共用同一個）
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
  });

  for (final k in [1.0, 1.3]) {
    group('字 ${k}x', () {
      setUp(() => scale = k);

      testWidgets('牌局統計：一砲多響、換人、流局；窄機唔爆', (tester) async {
        final g = sampleGame();
        await pumpAt(tester, GameStatsScreen(session: g));
        final stats = computeGameStats(g);
        final byId = {for (final p in stats.players) p.player.id: p};
        expect(byId['a']!.hu, 1);
        expect(byId['b']!.hu, 1);
        expect(byId['me']!.chong, 1, reason: '一砲兩響出銃只計一次');
        expect(byId['c']!.zimo, 1);
        expect(byId['c']!.swappedOut, isTrue);
        expect(byId['d']!.swappedIn, isTrue);
        expect(rowText(tester, 'c'), contains('離場'));
        expect(rowText(tester, 'd'), contains('中途入'));
        expect(rowText(tester, 'me'), contains(signedMoney(byId['me']!.net)));
        expect(find.text('${stats.hands} 鋪'), findsOneWidget);
        expect(find.text('流局 1'), findsOneWidget);
        // 淨額合計 0
        expect(stats.players.fold<int>(0, (s, p) => s + p.net), 0);
      });

      testWidgets('牌枱／流水入統計（窄機收入 ⋮）', (tester) async {
        late GameController game;
        await tester.runAsync(() async {
          final s = await repo.createSession(
              title: '今晚局',
              players: const [me, a, b, c],
              rules: const RuleSet());
          await repo.insertHand(
              s.id,
              s.record(const HandDraft(
                  type: HandType.selfDraw, winnerIds: ['a'], faan: 3)));
          game = GameController((await repo.loadSession(s.id))!, repo);
        });
        await pumpAt(
          tester,
          GameScope(
            controller: game,
            child: TableScreen(onExit: () {}, onDeleted: () {}),
          ),
          height: 900,
        );
        await tester.tap(find.byKey(const Key('table-more')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('統計').last);
        await tester.pumpAndSettle();
        expect(find.byType(GameStatsScreen), findsOneWidget);
        expect(rowText(tester, 'a'), contains('1'));
      });

      testWidgets('進行中牌局：唯讀、輪詢、流水／統計、找數後停', (tester) async {
        api = await signedIn();
        final host = sampleGame(id: 'live1');
        server.session = liveJson(host);
        await http.runWithClient(() async {
          await pumpAt(tester, LiveGameScreen(api: api, sessionId: 'live1'),
              height: 900);
          // 1.0.7：同枱主一樣嘅牌枱，唯讀
          expect(find.byKey(const Key('live-table')), findsOneWidget);
          expect(find.text('主持阿強 記分 · 你只可以睇'), findsOneWidget);
          expect(find.text('已打 ${host.hands.length} 鋪'), findsOneWidget);
          expect(find.byTooltip('刪除牌局'), findsNothing);
          expect(find.byKey(const Key('transfer-host')), findsNothing);
          expect(find.text('食糊'), findsNothing);

          // 主持記多一鋪 → 下次輪詢更新
          host.record(const HandDraft(
              type: HandType.discard,
              winnerIds: ['me'],
              discarderId: 'a',
              faan: 13));
          server.session = liveJson(host, v: 2);
          await tester.pump(liveGamePollInterval);
          await settle(tester);
          expect(find.text('已打 ${host.hands.length} 鋪'), findsOneWidget);

          // 流水：唯讀（冇還原）
          await tester.tap(find.byTooltip('流水'));
          await tester.pumpAndSettle();
          expect(find.byType(HandLedgerScreen), findsOneWidget);
          expect(find.byIcon(Icons.undo), findsNothing);
          await tester.tap(find.byTooltip('統計'));
          await tester.pumpAndSettle();
          expect(find.byType(GameStatsScreen), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
          await tester.pageBack();
          await tester.pumpAndSettle();

          // 找數：顯示已完場，唔再拉
          host
            ..status = SessionStatus.settled
            ..settledAt = DateTime.now();
          server.session = liveJson(host, live: false, v: 3);
          await tester.pump(liveGamePollInterval);
          await settle(tester);
          expect(find.text('主持阿強 記分 · 已找數'), findsOneWidget);
          final n =
              server.calls.where((c) => c == 'GET /sessions/live1').length;
          await tester.pump(liveGamePollInterval * 3);
          await settle(tester);
          expect(
              server.calls.where((c) => c == 'GET /sessions/live1').length, n);
        }, () => server.client);
      });
    });
  }

  test('冇權睇（404）：唔再輪詢', () async {
    api = await signedIn();
    await http.runWithClient(() async {
      final feed = LiveGameFeed(api, 'x', interval: const Duration(days: 1));
      await feed.refresh();
      expect(feed.gone, isTrue);
      feed.dispose();
    }, () => server.client);
  });

  group('進行中牌局清單：本機／未 Premium／斷線收埋', () {
    Future<(SyncController, EntitlementService)> setup(
        {required bool premium}) async {
      api = await signedIn();
      final ent = EntitlementService(api);
      await ent.apply(BillingStatus(premium: premium));
      final sync = SyncController(repo, api, entitlements: ent);
      return (sync, ent);
    }

    Widget section(SyncController sync) => Scaffold(
          body: SyncScope(
            controller: sync,
            child: Column(children: [LiveGamesSection(api: api)]),
          ),
        );

    testWidgets('Premium + 連到：顯示；斷線：收埋', (tester) async {
      await http.runWithClient(() async {
        late SyncController sync;
        await tester.runAsync(() async {
          (sync, _) = await setup(premium: true);
        });
        server.live = [liveJson(sampleGame(id: 'L1'))];
        await tester.runAsync(sync.kick);
        expect(sync.online, isTrue);
        await pumpAt(tester, section(sync), height: 800);
        expect(find.byKey(const Key('live-L1')), findsOneWidget);
        await tester.tap(find.byKey(const Key('live-L1')));
        await settle(tester);
        expect(find.byType(LiveGameScreen), findsOneWidget);
        await tester.pageBack();
        await settle(tester);

        server.up = false;
        await tester.runAsync(sync.kick);
        await settle(tester);
        expect(sync.online, isFalse);
        expect(find.byKey(const Key('live-games')), findsNothing);
        sync.dispose();
      }, () => server.client);
    });

    testWidgets('未 Premium：唔顯示、唔拉', (tester) async {
      await http.runWithClient(() async {
        late SyncController sync;
        await tester.runAsync(() async {
          (sync, _) = await setup(premium: false);
        });
        server.live = [liveJson(sampleGame(id: 'L1'))];
        await tester.runAsync(sync.kick);
        await pumpAt(tester, section(sync), height: 800);
        expect(find.byKey(const Key('live-games')), findsNothing);
        expect(server.calls, isNot(contains('GET /me/live-sessions')));
        sync.dispose();
      }, () => server.client);
    });

    testWidgets('本機模式（冇伺服器）：唔顯示', (tester) async {
      SharedPreferences.setMockInitialValues({});
      api = ApiClient(
          server: const ServerConfig(builtInUrl: '', allowCustom: false));
      final sync = SyncController(repo, api);
      await tester.runAsync(sync.kick);
      await pumpAt(tester, section(sync), height: 800);
      expect(find.byKey(const Key('live-games')), findsNothing);
      expect(server.calls, isEmpty);
      sync.dispose();
    });
  });

  test('伺服器斷咗：/health 唔通就轉本機（唔試上傳），返嚟自動轉返', () async {
    api = await signedIn();
    await http.runWithClient(() async {
      final s = await repo.createSession(
          title: '離線局', players: const [me, a, b, c], rules: const RuleSet());
      await repo.insertHand(
          s.id,
          s.record(const HandDraft(
              type: HandType.selfDraw, winnerIds: ['a'], faan: 3)));
      final sync = SyncController(repo, api);
      server.up = false;
      await sync.kick();
      expect(sync.state, SyncState.offline);
      expect(sync.online, isFalse);
      expect(server.calls, ['GET /health']);
      expect(syncStatusLabel(sync.state, sync.pending).$2,
          '離線（本機）· 未同步 ${sync.pending}');
      expect(SyncController.retryDelay(sync.failures),
          const Duration(seconds: 30));

      server.up = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(sync.state, SyncState.idle);
      expect(sync.online, isTrue);
      expect(server.calls, contains('PUT /sessions/${s.id}'));
      expect(syncStatusLabel(sync.state, sync.pending).$2, '已同步 ✓');
      sync.dispose();
    }, () => server.client);
  });

  test('上傳帶逐鋪資料（只有名，冇收款資料）', () async {
    api = await signedIn();
    await http.runWithClient(() async {
      await repo.upsertPlayer(const Player(id: 'me', name: '我'));
      final s = await repo.createSession(
          title: '有收款', players: const [me, a, b, c], rules: const RuleSet());
      await repo.insertHand(
          s.id,
          s.record(const HandDraft(
              type: HandType.selfDraw, winnerIds: ['a'], faan: 3)));
      final sync = SyncController(repo, api);
      await sync.kick();
      sync.dispose();
    }, () => server.client);
    final bodies = server.puts;
    expect(bodies, isNotEmpty);
    final game = bodies.first['game'] as Map<String, dynamic>;
    expect(decodeSession(game).hands, hasLength(1));
    expect(jsonEncode(bodies.first).contains('9123'), isFalse);
  });

  group('全部／港麻／跑馬仔', () {
    Future<void> seedModes() async {
      await repo.setMePlayerId(me.id);
      final hk = await repo.createSession(
          title: '港麻局', players: const [me, a, b, c], rules: const RuleSet());
      await repo.insertHand(
          hk.id,
          hk.record(const HandDraft(
              type: HandType.discard,
              winnerIds: ['me'],
              discarderId: 'a',
              faan: 3)));
      await repo.settleSession(hk);
      final pm = await repo.createSession(
          title: '跑馬局',
          players: const [me, a, b, c],
          rules: RuleSet(
              mode: GameMode.paoma, paoma: PaomaRules.forStake(50, horses: 8)));
      await repo.insertHand(
          pm.id,
          pm.record(const HandDraft(
              type: HandType.discard,
              winnerIds: ['a'],
              discarderId: 'me',
              faan: 3)));
      await repo.settleSession(pm);
    }

    for (final k in [1.0, 1.3]) {
      testWidgets('個人檔：總數／每場／每月跟篩選（${k}x）', (tester) async {
        scale = k;
        SharedPreferences.setMockInitialValues({});
        api = ApiClient();
        await tester.runAsync(seedModes);
        await pumpAt(tester, ProfileScreen(api: api, repo: repo), height: 2400);
        expect(find.text('港麻局'), findsOneWidget);
        expect(find.text('跑馬局'), findsOneWidget);
        await tester.tap(find.text('跑馬仔'));
        await tester.pump();
        expect(find.text('港麻局'), findsNothing);
        expect(find.text('跑馬局'), findsOneWidget);
        await tester.tap(find.text('清章'));
        await tester.pump();
        expect(find.text('港麻局'), findsOneWidget);
        expect(find.text('跑馬局'), findsNothing);
        await tester.tap(find.text('每月'));
        await tester.pump();
        await tester.tap(find.text('全部'));
        await tester.pump();
      });

      testWidgets('牌友：對戰紀錄跟篩選（${k}x）', (tester) async {
        scale = k;
        SharedPreferences.setMockInitialValues({});
        api = ApiClient();
        await tester.runAsync(seedModes);
        await pumpAt(
            tester,
            FriendProfileScreen(
                repo: repo, api: api, otherId: a.id, name: a.name),
            height: 2400);
        expect(find.text('港麻局'), findsOneWidget);
        expect(find.text('跑馬局'), findsOneWidget);
        await tester.tap(find.text('跑馬仔'));
        await tester.pump();
        expect(find.text('港麻局'), findsNothing);
        expect(find.text('跑馬局'), findsOneWidget);
      });
    }
  });

  group('刪除帳號', () {
    testWidgets('確認先刪；成功登出，提示去商店取消訂閱', (tester) async {
      api = await signedIn();
      await http.runWithClient(() async {
        await pumpAt(
            tester,
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AccountScreen(api: api, repo: repo),
                      ),
                    ),
                    child: const Text('開'),
                  ),
                ),
              ),
            ),
            height: 1600);
        await tester.tap(find.text('開'));
        await settle(tester);
        await tester.scrollUntilVisible(
            find.byKey(const Key('delete-account')), 200,
            scrollable: find.byType(Scrollable).first);
        await tester.tap(find.byKey(const Key('delete-account')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Google Play／App Store'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(server.deleted, isFalse);

        await tester.tap(find.byKey(const Key('delete-account')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm-delete-account')));
        await settle(tester);
        expect(server.deleted, isTrue);
        expect(api.me, isNull);
        expect(find.textContaining('帳號已刪除'), findsOneWidget);
        expect(find.byType(AccountScreen), findsNothing);
      }, () => server.client);
    });
  });
}
