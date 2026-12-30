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

  test('v1.0.65: 清章同跑馬仔補錄支援超過 4 人，雲端摘要匯入唔截斷第 5–12 人，全日局補錄邏輯同普通全日局一致',
      () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    final repo = GameRepository(db);
    final dayRepo = DaySessionRepository(db, repo);

    const p1 = Player(id: 'b1', name: '阿甲');
    const p2 = Player(id: 'b2', name: '阿乙');
    const p3 = Player(id: 'b3', name: '阿丙');
    const p4 = Player(id: 'b4', name: '阿丁');
    const p5 = Player(id: 'b5', name: '阿戊');
    const p6 = Player(id: 'b6', name: '阿己');

    // 1. 單場香港麻雀（清章）6 人補錄
    final hk6 = await repo.createDirectSettledSession(
      title: '6人清章補錄',
      players: const [p1, p2, p3, p4, p5, p6],
      nets: const {
        'b1': 200,
        'b2': 100,
        'b3': -50,
        'b4': -50,
        'b5': -100,
        'b6': -100,
      },
      mode: GameMode.hongKong,
      date: DateTime(2026, 11, 10, 20, 0),
    );
    final loadedHk6 = await repo.loadSession(hk6.id);
    expect(loadedHk6, isNotNull);
    expect(loadedHk6!.players.length, 6);
    expect(loadedHk6.nets()['b6'], -100);

    // 2. 雲端摘要匯入 6 人唔再截斷至 4 人
    await repo.importCloudStub({
      'id': 'stub-6-players',
      'title': '雲端6人跑馬補錄',
      'startedAt': DateTime(2026, 11, 11).millisecondsSinceEpoch,
      'settledAt': DateTime(2026, 11, 11, 2).millisecondsSinceEpoch,
      'players': [
        {'key': 'b1', 'name': '阿甲', 'net': 150},
        {'key': 'b2', 'name': '阿乙', 'net': 50},
        {'key': 'b3', 'name': '阿丙', 'net': -50},
        {'key': 'b4', 'name': '阿丁', 'net': -50},
        {'key': 'b5', 'name': '阿戊', 'net': -50},
        {'key': 'b6', 'name': '阿己', 'net': -50},
      ],
    });
    final loadedStub = await repo.loadSession('stub-6-players');
    expect(loadedStub, isNotNull);
    expect(loadedStub!.players.length, 6);

    // 3. 全日局補錄（過往日期 + 5 人開局 + 補錄 5 人清章 + 補錄 6 人跑馬仔自動加第 6 人 + 合併找數）
    final day = await dayRepo.create(
      title: '2026-11-15 全日局（補錄）',
      date: '2026-11-15',
      players: const [p1, p2, p3, p4, p5],
    );
    await dayRepo.recordDirectGameInDay(
      day: day,
      mode: GameMode.hongKong,
      players: const [p1, p2, p3, p4, p5],
      nets: const {'b1': 120, 'b2': -20, 'b3': -30, 'b4': -40, 'b5': -30},
      date: DateTime(2026, 11, 15, 16, 0),
    );
    final refreshedDay = (await dayRepo.load(day.id))!;
    await dayRepo.recordDirectGameInDay(
      day: refreshedDay,
      mode: GameMode.paoma,
      players: const [p1, p2, p3, p4, p5, p6],
      nets: const {
        'b1': -20,
        'b2': 100,
        'b3': -20,
        'b4': -20,
        'b5': -20,
        'b6': -20,
      },
      date: DateTime(2026, 11, 15, 20, 0),
    );
    await dayRepo.settleDay(day.id);
    final settledDay = (await dayRepo.load(day.id))!;
    expect(settledDay.isSettled, isTrue);
    expect(settledDay.games.length, 2);
    expect(settledDay.allParticipants.length, 6);
    final combined = settledDay.combinedNets();
    expect(combined['b1'], 100);
    expect(combined['b2'], 80);
    expect(combined['b6'], -20);
    expect(combined.values.fold<int>(0, (a, b) => a + b), 0);
  });

  test('v1.0.65: 清章同跑馬仔場邊候補名單持久化與換人後顯示已離場玩家正負數', () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    final repo = GameRepository(db);

    const p1 = Player(id: 't1', name: '東哥');
    const p2 = Player(id: 't2', name: '南妹');
    const p3 = Player(id: 't3', name: '西仔');
    const p4 = Player(id: 't4', name: '北叔');
    const p5 = Player(id: 't5', name: '候補五');

    final session = await repo.createSession(
      title: '清章場邊拖拉測試',
      players: const [p1, p2, p3, p4],
      rules: RuleSet.hongKongFull,
    );
    final ctrl1 = GameController(session, repo);
    final okAdd = await ctrl1.addBenchPlayer(p5);
    expect(okAdd, isTrue);
    await ctrl1.idle;
    expect(ctrl1.offTablePlayers.map((p) => p.id), ['t5']);

    // 打一鋪令東哥贏錢，再將候補五換入替東哥
    await ctrl1.record(
      const HandDraft(
        type: HandType.discard,
        winnerIds: ['t1'],
        discarderId: 't2',
        faan: 3,
      ),
    );
    final swapped = await ctrl1.swap(0, p5);
    expect(swapped, isTrue);
    await ctrl1.idle;

    // 場邊清單即時顯示已離場嘅東哥，且正負數大於 0
    expect(ctrl1.offTablePlayers.map((p) => p.id), contains('t1'));
    expect(ctrl1.standings['t1']!.net, greaterThan(0));

    // 重入牌局後場邊候補仍然保留
    final reloaded = (await repo.loadSession(session.id))!;
    final ctrl2 = GameController(reloaded, repo);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ctrl2.offTablePlayers.map((p) => p.id), contains('t1'));
  });

  test('v1.0.66: 全日局子場繼承全日局日期，結算後僅可改日期而不可改數據並自動入同步佇列', () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    final repo = GameRepository(db);
    final dayRepo = DaySessionRepository(db, repo);

    const p1 = Player(id: 'd1', name: '甲');
    const p2 = Player(id: 'd2', name: '乙');
    const p3 = Player(id: 'd3', name: '丙');
    const p4 = Player(id: 'd4', name: '丁');

    final day = await dayRepo.create(
      title: '2026-10-01 全日局',
      date: '2026-10-01',
      players: const [p1, p2, p3, p4],
    );
    final g1 = await dayRepo.startGameInDay(
      day: day,
      mode: GameMode.hongKong,
      seatedPlayers: const [p1, p2, p3, p4],
    );
    expect(g1.startedAt.year, 2026);
    expect(g1.startedAt.month, 10);
    expect(g1.startedAt.day, 1);

    final ctrl = GameController(g1, repo);
    await ctrl.record(
      const HandDraft(
        type: HandType.discard,
        winnerIds: ['d1'],
        discarderId: 'd2',
        faan: 3,
      ),
    );
    await ctrl.idle;
    final originalNets = ctrl.session.nets();

    await dayRepo.settleDay(day.id);
    final settledDay = (await dayRepo.load(day.id))!;
    expect(settledDay.isSettled, isTrue);
    expect(settledDay.games.first.settledAt?.month, 10);
    expect(settledDay.games.first.settledAt?.day, 1);

    // 結算後只修改日期
    await dayRepo.updateDate(day.id, '2026-10-05');
    final updatedDay = (await dayRepo.load(day.id))!;
    expect(updatedDay.date, '2026-10-05');
    expect(updatedDay.isSettled, isTrue);
    expect(updatedDay.games.first.startedAt.month, 10);
    expect(updatedDay.games.first.startedAt.day, 5);
    expect(updatedDay.games.first.settledAt?.month, 10);
    expect(updatedDay.games.first.settledAt?.day, 5);
    expect(updatedDay.games.first.nets(), originalNets);
    expect(await repo.pendingSyncCount(), greaterThan(0));
  });
}
