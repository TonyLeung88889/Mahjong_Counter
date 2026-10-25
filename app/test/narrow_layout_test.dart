// 窄機（320px，iPhone SE 闊度）+ 大字（1.3×）唔可以有任何 overflow。
// Flutter 一 overflow 就會報 FlutterError，測試會直接 fail。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/friend_balances_screen.dart';
import 'package:mahjong_counter/screens/extra_sheet.dart';
import 'package:mahjong_counter/screens/friends_screen.dart';
import 'package:mahjong_counter/screens/hand_ledger_screen.dart';
import 'package:mahjong_counter/screens/profile_screen.dart';
import 'package:mahjong_counter/screens/record_hand_sheet.dart';
import 'package:mahjong_counter/screens/settlement_screen.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/screens/swap_sheet.dart';
import 'package:mahjong_counter/screens/table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// 長名 + 大銀碼，最易爆
const me = Player(id: 'me', name: '陳大文 Christopher');
const a = Player(id: 'a', name: '歐陽小明明明明明');
const b = Player(id: 'b', name: 'Alexandra Wong');
const c = Player(id: 'c', name: '司徒嘉欣嘉欣');
const d = Player(id: 'd', name: '張家輝（替補）長名');

late GameRepository repo;
late ApiClient api;

Future<String> seed() async {
  final db = await AppDatabase.openAt(inMemoryDatabasePath);
  repo = GameRepository(db);
  for (final p in [me, a, b, c, d]) {
    await repo.upsertPlayer(p);
  }
  await repo.setMePlayerId(me.id);
  final g = await repo.createGroup('大學同學會（長名分類）');
  await repo.setPlayerGroups(a.id, {g.id});
  await repo.setPlayerGroups(b.id, {g.id});
  const rules = RuleSet(capFaan: 13, capMoney: 4096);
  // 一場已找數（俾個人檔／對賬用）
  final done = await repo.createSession(
      title: '大學同學會週末通宵長局', players: const [me, a, b, c], rules: rules);
  for (var i = 0; i < 6; i++) {
    await repo.insertHand(
        done.id,
        done.record(HandDraft(
            type: HandType.discard,
            winnerIds: [i.isEven ? 'me' : 'a'],
            discarderId: 'b',
            faan: 13)));
  }
  await repo.settleSession(done);
  // 進行中：13番大數 + 換人（5 個人）
  final s = await repo.createSession(
      title: '今晚長名局', players: const [me, a, b, c], rules: rules);
  await repo.insertHand(
      s.id,
      s.record(const HandDraft(
          type: HandType.selfDraw, winnerIds: ['c'], faan: 13)));
  await repo.insertHand(
      s.id,
      s.record(const HandDraft(
          type: HandType.discard,
          winnerIds: ['a'],
          discarderId: 'me',
          faan: 13)));
  await repo.insertSwap(s.id, s.swap(seat: 2, incoming: d));
  await repo.insertHand(
      s.id,
      s.record(const HandDraft(
          type: HandType.selfDraw, winnerIds: ['d'], faan: 12)));
  await repo.insertHand(
      s.id, s.record(const HandDraft(type: HandType.draw, winnerIds: [])));
  return s.id;
}

double scale = 1.3;

Future<void> pumpNarrow(WidgetTester tester, Widget home,
    {double height = 3200}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(320, height);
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

/// 等 sqflite 嘅真 IO 做完再 pump。
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  for (final k in [1.0, 1.3]) {
    group('字 ${k}x', () {
      setUp(() => scale = k);
      _cases();
    });
  }
}

void _cases() {
  late String liveId;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    api = ApiClient();
  });

  Future<GameController> live(WidgetTester tester) async {
    late GameController g;
    await tester.runAsync(() async {
      liveId = await seed();
      g = GameController((await repo.loadSession(liveId))!, repo);
    });
    return g;
  }

  testWidgets('開枱（港式 + 跑馬仔）', (tester) async {
    await tester.runAsync(seed);
    await pumpNarrow(
        tester, SetupScreen(repo: repo, api: api, onStarted: () {}),
        height: 4200);
    expect(find.text('幾多番封頂'), findsOneWidget);
    // 番數表只去到封頂（預設 10番）
    expect(find.text('11番'), findsNothing);
    await tester.tap(find.text('跑馬仔'));
    await settle(tester);
  });

  testWidgets('牌枱 + 換人 + 記鋪', (tester) async {
    final g = await live(tester);
    await pumpNarrow(
        tester,
        GameScope(
            controller: g, child: TableScreen(onExit: () {}, onDeleted: () {})),
        height: 1400);
    final ctx = tester.element(find.byType(TableScreen));
    showSwapSheet(ctx, g, seat: 1);
    await settle(tester);
    Navigator.of(ctx).pop();
    await settle(tester);
    showRecordHandSheet(ctx, g);
    await settle(tester);
  });

  testWidgets('流水 + 找數（5 人）', (tester) async {
    final g = await live(tester);
    await pumpNarrow(
        tester, GameScope(controller: g, child: const HandLedgerScreen()));
    // 撳第 1 鋪睇詳情（詳情 sheet 入面都唔可以爆）
    await tester.tap(find.text('1').first);
    await settle(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await settle(tester);
    await pumpNarrow(
        tester, GameScope(controller: g, child: const SettlementScreen()));
  });

  testWidgets('跑馬仔牌枱 + 槓／豬（568 高）', (tester) async {
    late GameController g;
    await tester.runAsync(() async {
      await seed();
      final s = await repo.createSession(
          title: '跑馬仔長名局',
          players: const [me, a, b, c],
          rules: RuleSet(
              name: '跑馬仔',
              mode: GameMode.paoma,
              paoma: PaomaRules.forStake(50, horses: 8)));
      await repo.insertHand(
          s.id,
          s.record(const HandDraft(
              type: HandType.selfDraw, winnerIds: ['a'], horses: 8)));
      g = GameController((await repo.loadSession(s.id))!, repo);
      await g.recordExtra(ExtraKind.kongConcealed, 'b');
    });
    for (final h in [568.0, 1400.0]) {
      await pumpNarrow(
          tester,
          GameScope(
              controller: g,
              child: TableScreen(onExit: () {}, onDeleted: () {})),
          height: h);
    }
    final ctx = tester.element(find.byType(TableScreen));
    showExtraSheet(ctx, g);
    await settle(tester);
    Navigator.of(ctx).pop();
    await settle(tester);
    showRecordHandSheet(ctx, g);
    await settle(tester);
    await pumpNarrow(
        tester, GameScope(controller: g, child: const HandLedgerScreen()),
        height: 568);
  });

  testWidgets('個人檔／月／年、對賬、好友', (tester) async {
    await tester.runAsync(seed);
    for (final v in RecordView.values) {
      await pumpNarrow(
          tester, ProfileScreen(api: api, repo: repo, initialView: v));
    }
    await pumpNarrow(tester, FriendBalancesScreen(repo: repo, api: api));
    await pumpNarrow(tester, FriendsScreen(api: api, repo: repo));
  });
}
