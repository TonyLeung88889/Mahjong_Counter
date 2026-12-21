import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/day_session_repository.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/live/host_control.dart';
import 'package:mahjong_counter/screens/ledger_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/stats/csv_export.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:mahjong_counter/widgets/poker_hud_view.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  test('P0: 合併未連結本機玩家去已連結好友時，kv 入面 poker_state 同 paoma_rotation 同步替換 playerId',
      () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    final repo = GameRepository(db);

    const me = Player(id: 'p-me', name: 'A');
    const existingFriend = Player(id: 'p-friend-linked', name: 'B');
    const localTemp = Player(id: 'p-local-temp', name: '補連德州1220U');
    await repo.upsertPlayer(me);
    await repo.upsertPlayer(existingFriend);
    await repo.upsertPlayer(localTemp);
    await repo.linkAccount(existingFriend.id, 'acc-b',
        markSessionsPending: false);

    final session = await repo.createSession(
      title: '已結德州1220U',
      players: const [me, localTemp],
      rules: RuleSet.pokerDefault,
    );
    await repo.savePokerState(
      session.id,
      jsonEncode({
        'chips': {'p-me': 1100, 'p-local-temp': 900},
        'moneyIn': {'p-me': 100, 'p-local-temp': 100},
        'folded': ['p-local-temp'],
      }),
    );
    await repo.savePaomaRotation(
      session.id,
      jsonEncode({
        'enabled': true,
        'waitingQueue': [
          {'id': 'p-local-temp', 'name': '補連德州1220U'},
        ],
      }),
    );
    final extra = session.recordSettleAdjust({'p-me': 10, 'p-local-temp': -10});
    await repo.insertExtra(session.id, extra);
    await repo.settleSession(session);

    await repo.linkAccount(localTemp.id, 'acc-b', displayName: 'B');

    final pokerRaw = await repo.getKv('poker_state:${session.id}');
    expect(pokerRaw, isNotNull);
    expect(pokerRaw, isNot(contains('p-local-temp')));
    final pokerMap = jsonDecode(pokerRaw!) as Map<String, dynamic>;
    expect((pokerMap['chips'] as Map)['p-friend-linked'], 900);
    expect((pokerMap['moneyIn'] as Map)['p-friend-linked'], 100);
    expect(pokerMap['folded'], ['p-friend-linked']);

    final paomaRaw = await repo.getKv('paoma_rotation:${session.id}');
    expect(paomaRaw, isNotNull);
    expect(paomaRaw, isNot(contains('p-local-temp')));
    expect(paomaRaw, contains('p-friend-linked'));
  });

  test('P1a + P1b: buildLedgerRowsFromRecords 計足全部同場已找數場數，同名玩家自動加局名後綴分辨',
      () {
    final s1 = SessionRecord(
      id: 's1',
      title: '同贏無轉帳局',
      startedAt: DateTime(2026, 12, 1),
      settledAt: DateTime(2026, 12, 1, 2),
      nets: const {'me': 10, 'b': 20, 'c': -30},
      names: const {'me': '我', 'b': '阿強', 'c': '玩家3'},
      transfers: const [
        TransferRecord(fromId: 'c', toId: 'me', amount: 10),
        TransferRecord(fromId: 'c', toId: 'b', amount: 20),
      ],
    );
    final s2 = SessionRecord(
      id: 's2',
      title: '有轉帳局',
      startedAt: DateTime(2026, 12, 2),
      settledAt: DateTime(2026, 12, 2, 2),
      nets: const {'me': 15, 'b': -15},
      names: const {'me': '我', 'b': '阿強'},
      transfers: const [
        TransferRecord(fromId: 'b', toId: 'me', amount: 15),
      ],
    );
    final s3 = SessionRecord(
      id: 's3',
      title: '清章測試局',
      startedAt: DateTime(2026, 12, 3),
      settledAt: DateTime(2026, 12, 3, 2),
      nets: const {'me': -5, 'c2': 5},
      names: const {'me': '我', 'c2': '玩家3'},
      transfers: const [
        TransferRecord(fromId: 'me', toId: 'c2', amount: 5),
      ],
    );

    final rows = buildLedgerRowsFromRecords(
      myId: 'me',
      records: [s1, s2, s3],
    );

    final rowB = rows.firstWhere((r) => r.otherId == 'b' && r.groupId == '');
    expect(rowB.gamesCount, 2, reason: '同贏無直接轉帳嗰場都要計入同場場數');
    expect(rowB.netFromMyView, 15);

    final rowC1 = rows.firstWhere((r) => r.otherId == 'c' && r.groupId == '');
    final rowC2 = rows.firstWhere((r) => r.otherId == 'c2' && r.groupId == '');
    expect(rowC1.otherName, '玩家3（同贏無轉帳局）');
    expect(rowC2.otherName, '玩家3（清章測試局）');
  });

  test('P1b: friendBalancesToCsv 同名 placeholder 自動加最近局名後綴分辨', () {
    final csv = friendBalancesToCsv([
      FriendBalance(otherId: 'p-1', name: '玩家2')
        ..games = 1
        ..net = 40
        ..lastPlayed = DateTime(2026, 12, 1)
        ..latestSessionTitle = '週五清章局',
      FriendBalance(otherId: 'p-2', name: '玩家2')
        ..games = 2
        ..net = -20
        ..lastPlayed = DateTime(2026, 12, 2)
        ..latestSessionTitle = '週六德州局',
      FriendBalance(otherId: 'p-3', name: '唯一名')
        ..games = 3
        ..net = 100
        ..lastPlayed = DateTime(2026, 12, 3)
        ..latestSessionTitle = '公司局',
    ]);
    expect(csv, contains('玩家2（週五清章局）'));
    expect(csv, contains('玩家2（週六德州局）'));
    expect(csv, contains('唯一名,3,100.00'));
    expect(csv, isNot(contains('唯一名（公司局）')));
  });

  test('跑馬仔重入牌桌時 GameController 自動載入已儲存嘅輪換開關與候補隊列', () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    final repo = GameRepository(db);
    const p1 = Player(id: 'p1', name: '東');
    const p2 = Player(id: 'p2', name: '南');
    const p3 = Player(id: 'p3', name: '西');
    const p4 = Player(id: 'p4', name: '北');
    const p5 = Player(id: 'p5', name: '候補E');
    final session = await repo.createSession(
      title: '跑馬輪換重入測試',
      players: const [p1, p2, p3, p4],
      rules: RuleSet.paomaDefault,
    );
    final ctrl1 = GameController(session, repo);
    await ctrl1.ensurePaomaRotation(initialBench: const [p5], enabled: true);
    await ctrl1.idle;

    final reloaded = await repo.loadSession(session.id);
    expect(reloaded, isNotNull);
    final ctrl2 = GameController(reloaded!, repo);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ctrl2.paomaRotation, isNotNull);
    expect(ctrl2.paomaRotation!.enabled, isTrue);
    expect(ctrl2.paomaRotation!.waitingQueue.map((p) => p.id), ['p5']);
  });

  test('雲端匯入牌局（importHostedGame／importCloudStub）同舊場回填保留 groupId 供圈名搜尋',
      () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    final repo = GameRepository(db);
    final g = await repo.createGroup('銅鑼灣雀友圈');

    const p1 = Player(id: 'pa', name: 'A');
    const p2 = Player(id: 'pb', name: 'B');
    const p3 = Player(id: 'pc', name: 'C');
    const p4 = Player(id: 'pd', name: 'D');
    final src = GameSession(
      id: 'cloud-sess-1',
      title: '雲端圈局',
      players: const [p1, p2, p3, p4],
      rules: RuleSet.hongKongFull,
      groupId: g.id,
    );
    await importHostedGame(
      repo,
      encodeSession(src),
      const [
        {'key': 'pa', 'name': 'A'},
        {'key': 'pb', 'name': 'B'},
        {'key': 'pc', 'name': 'C'},
        {'key': 'pd', 'name': 'D'},
      ],
      markSynced: true,
      groupId: g.id,
    );

    await repo.importCloudStub({
      'id': 'cloud-stub-2',
      'title': '雲端摘要局',
      'groupId': g.id,
      'startedAt': DateTime(2026, 12, 10).millisecondsSinceEpoch,
      'settledAt': DateTime(2026, 12, 10, 2).millisecondsSinceEpoch,
      'players': [
        {'key': 'pa', 'name': 'A', 'net': 10},
        {'key': 'pb', 'name': 'B', 'net': -10},
      ],
    });

    final oldStub = GameSession(
      id: 'cloud-old-3',
      title: '舊版無圈id局',
      players: const [p1, p2, p3, p4],
      rules: RuleSet.hongKongFull,
    );
    await repo.importSession(oldStub, markSynced: true);
    await repo.backfillSessionGroupId('cloud-old-3', g.id);

    final list = await repo.listSessions();
    final byId = {for (final s in list) s.id: s};
    expect(byId['cloud-sess-1']?.groupName, '銅鑼灣雀友圈');
    expect(byId['cloud-stub-2']?.groupName, '銅鑼灣雀友圈');
    expect(byId['cloud-old-3']?.groupName, '銅鑼灣雀友圈');
  });

  testWidgets('PokerHudView: 淨額為 0 時顯示 0 而唔係 +0', (tester) async {
    const report = PokerAnalyticsReport(
      sessionCount: 1,
      totalHands: 1,
      trackedHands: 1,
      players: [
        PokerHudStats(
          playerId: 'p1',
          playerName: '阿零',
          handsTotal: 1,
          trackedHands: 1,
          totalNetChips: 0,
          bbPer100: 0,
          showdownNetChips: 0,
          nonShowdownNetChips: 0,
          vpip: 0.5,
          pfr: 0.25,
          ats: null,
          threeBet: null,
          cBet: null,
          foldToCBet: null,
          callCBet: null,
          raiseCBet: null,
          wtsd: null,
          wmsd: null,
          taf: null,
          archetype: '樣本累積中',
          positions: [
            PokerPositionStats(
              position: 'BTN',
              hands: 1,
              netChips: 0,
              bbPer100: 0,
              vpip: 0.5,
              pfr: 0.25,
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: PokerHudView(report: report)),
        ),
      ),
    );
    expect(find.textContaining('淨額 0'), findsOneWidget);
    expect(find.textContaining('+0'), findsNothing);
    expect(find.textContaining('藍線（攤牌）0'), findsOneWidget);
    expect(find.textContaining('紅線（非攤牌）0'), findsOneWidget);
    expect(find.text('BTN: 0 (1手)'), findsOneWidget);
  });

  test('v1.0.64: 全日臨時加人同德州中途加人阻擋同名玩家重複入局', () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    final repo = GameRepository(db);
    final dayRepo = DaySessionRepository(db, repo);

    const p1 = Player(id: 'p1', name: '玩家1');
    const p2 = Player(id: 'p2', name: '玩家2');
    const p3 = Player(id: 'p3', name: '玩家3');
    const p4 = Player(id: 'p4', name: '玩家4');
    const dupP4 = Player(id: 'p4-dup', name: '玩家4');

    final day = await dayRepo.create(
      title: '全日防重複測試',
      date: '2026-12-21',
      players: const [p1, p2, p3, p4],
    );
    await expectLater(
      () => dayRepo.addPlayerToDay(day.id, dupP4),
      throwsArgumentError,
    );
    final reloadedDay = await dayRepo.load(day.id);
    expect(reloadedDay?.players.length, 4);

    final poker = await repo.createSession(
      title: '德州防重複測試',
      players: const [p1, p2],
      rules: RuleSet.pokerDefault,
    );
    final ctrl = GameController(poker, repo);
    final added = await ctrl.pokerAddPlayer(const Player(id: 'p2-dup', name: '玩家2'));
    expect(added, isFalse);
    expect(ctrl.error, contains('已經喺枱上'));
    expect(ctrl.players.length, 2);
  });
}
