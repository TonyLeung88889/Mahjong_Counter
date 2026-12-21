import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/day_session_repository.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/screens/record_hand_sheet.dart';
import 'package:mahjong_counter/screens/table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('v1.0.60 persistence & controller features', () {
    late AppDatabase appDb;
    late GameRepository gameRepo;
    late DaySessionRepository dayRepo;

    const p1 = Player(id: 'p1', name: '阿東');
    const p2 = Player(id: 'p2', name: '阿南');
    const p3 = Player(id: 'p3', name: '阿西');
    const p4 = Player(id: 'p4', name: '阿北');
    const p5 = Player(id: 'p5', name: '阿五');

    setUp(() async {
      appDb = await AppDatabase.openAt(
        '$inMemoryDatabasePath/v1060-unit-${DateTime.now().microsecondsSinceEpoch}',
      );
      gameRepo = GameRepository(appDb);
      dayRepo = DaySessionRepository(appDb, gameRepo);
    });

    tearDown(() async {
      await appDb.db.close();
    });

    test('editHand updates prior hand in SQLite and reloads with exact totals',
        () async {
      final session = await gameRepo.createSession(
        title: '改鋪持久化測試',
        players: const [p1, p2, p3, p4],
        rules: RuleSet.hongKongFull,
      );
      final ctrl = GameController(session, gameRepo);
      await ctrl.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['p1'],
        discarderId: 'p2',
        faan: 3,
      ));
      await ctrl.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['p3'],
        faan: 3,
      ));
      await ctrl.idle;

      // 原地更正第 1 鋪改為阿北出銃比阿東 4 番
      final ok = await ctrl.editHand(
        1,
        const HandDraft(
          type: HandType.discard,
          winnerIds: ['p1'],
          discarderId: 'p4',
          faan: 4,
        ),
      );
      expect(ok, isTrue);
      await ctrl.idle;

      final reloaded = await gameRepo.loadSession(session.id);
      expect(reloaded, isNotNull);
      expect(reloaded!.hands, hasLength(2));
      expect(reloaded.hands.first.discarderId, 'p4');
      expect(reloaded.hands.first.faan, 4);
      expect(reloaded.standings()['p2']!.chong, 0);
      expect(reloaded.standings()['p4']!.chong, 1);
    });

    test('pokerAddPlayer adds new seat live and syncs to DaySession', () async {
      final day = await dayRepo.create(
        title: '多人全日局',
        date: '2026-12-20',
        players: const [p1, p2, p3, p4],
      );
      final pokerSession = await dayRepo.startGameInDay(
        day: day,
        mode: GameMode.poker,
        seatedPlayers: const [p1, p2, p3, p4],
      );
      final ctrl = GameController(pokerSession, gameRepo);
      await ctrl.ensurePokerState();

      final added = await ctrl.pokerAddPlayer(
        p5,
        buyInChips: 2000,
        buyInMoney: 200,
      );
      expect(added, isTrue);
      await ctrl.idle;

      await dayRepo.addPlayerToDay(day.id, p5);

      final reloadedPoker = await gameRepo.loadSession(pokerSession.id);
      expect(reloadedPoker!.players.map((p) => p.id), contains('p5'));
      expect(ctrl.pokerState!.chips['p5'], 2000);
      expect(ctrl.pokerState!.moneyIn['p5'], 200);

      final reloadedDay = await dayRepo.load(day.id);
      expect(reloadedDay!.players.map((p) => p.id), contains('p5'));
    });

    test('direct settled result entry works for standalone & DaySession',
        () async {
      final pastDate = DateTime(2026, 11, 15, 21, 0);
      final standalone = await gameRepo.createDirectSettledSession(
        title: '舊清章補錄',
        players: const [p1, p2, p3, p4],
        nets: const {'p1': 300, 'p2': -100, 'p3': -100, 'p4': -100},
        mode: GameMode.hongKong,
        date: pastDate,
      );
      expect(standalone.isSettled, isTrue);
      expect(standalone.standings()['p1']!.net, 300);

      final day = await dayRepo.create(
        title: '過往全日局補錄',
        date: '2026-11-15',
        players: const [p1, p2, p3, p4],
      );
      final child = await dayRepo.recordDirectGameInDay(
        day: day,
        mode: GameMode.poker,
        players: const [p1, p2, p3, p4],
        nets: const {'p1': -200, 'p2': 200, 'p3': 0, 'p4': 0},
        date: pastDate,
      );
      expect(child.isSettled, isTrue);

      final loadedDay = await dayRepo.load(day.id);
      expect(loadedDay!.games, hasLength(1));
      expect(loadedDay.games.first.standings()['p2']!.net, 200);

      final records = await gameRepo.settledRecords();
      expect(records.length, greaterThanOrEqualTo(2));
    });
  });

  group('RecordHandSheet winner-attribution regression guard', () {
    testWidgets(
        'tapping A then B then switching to 自摸 credits B (latest tapped) and shows payout preview',
        (tester) async {
      tester.view.physicalSize = const Size(420, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late AppDatabase appDb;
      late GameController ctrl;
      await tester.runAsync(() async {
        appDb = await AppDatabase.openAt(
          '$inMemoryDatabasePath/v1060-w1-${DateTime.now().microsecondsSinceEpoch}',
        );
        final gameRepo = GameRepository(appDb);
        final session = await gameRepo.createSession(
          title: '食糊防誤算測試',
          players: const [
            Player(id: 'a', name: '阿甲'),
            Player(id: 'b', name: '阿乙'),
            Player(id: 'c', name: '阿丙'),
            Player(id: 'd', name: '阿丁'),
          ],
          rules: RuleSet.hongKongFull,
        );
        ctrl = GameController(session, gameRepo);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showRecordHandSheet(ctx, ctrl),
                  child: const Text('開單'),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        await tester.tap(find.text('開單'));
        await _settle(tester);

        // 先揀阿甲，再揀阿乙（模擬多響揀咗兩人），再切換自摸 → 應保留最後點選嘅阿乙
        await tester.tap(find.byKey(const Key('record-winner-a')));
        await _settle(tester);
        await tester.tap(find.byKey(const Key('record-winner-b')));
        await _settle(tester);
        await tester.tap(find.widgetWithText(SwitchListTile, '2. 自摸'));
        await _settle(tester);

        // 即時試算預覽應顯示阿乙為贏家（正數）
        final preview = find.byKey(const Key('record-payout-preview'));
        expect(preview, findsOneWidget);
        expect(
          find.descendant(of: preview, matching: find.textContaining('阿乙')),
          findsOneWidget,
        );

        final submit = find.byKey(const Key('record-submit'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await _settle(tester);
        await tester.runAsync(() => ctrl.idle);

        expect(ctrl.hands, hasLength(1));
        expect(ctrl.hands.first.winnerIds, ['b']);
        expect(ctrl.standings['b']!.net, greaterThan(0));
        expect(ctrl.standings['a']!.net, lessThan(0));
      } finally {
        await tester.runAsync(() => appDb.db.close());
      }
    });

    testWidgets(
        'tapping a seat card opens quick win/kong/chase-pig/swap sheet for that player',
        (tester) async {
      tester.view.physicalSize = const Size(420, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late AppDatabase appDb;
      late GameController ctrl;
      await tester.runAsync(() async {
        appDb = await AppDatabase.openAt(
          '$inMemoryDatabasePath/v1060-w2-${DateTime.now().microsecondsSinceEpoch}',
        );
        final gameRepo = GameRepository(appDb);
        final session = await gameRepo.createSession(
          title: '跑馬仔點卡記帳測試',
          players: const [
            Player(id: 'e', name: '阿東'),
            Player(id: 's', name: '阿南'),
            Player(id: 'w', name: '阿西'),
            Player(id: 'n', name: '阿北'),
          ],
          rules: RuleSet.paomaDefault,
        );
        ctrl = GameController(session, gameRepo);
      });

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: GameScope(
              controller: ctrl,
              child: TableScreen(onExit: () {}),
            ),
          ),
        );
        await _settle(tester);

        // 1. 點「阿東」座位卡 → 彈出阿東快捷選單 → 點「暗槓」即刻加分
        await tester.tap(find.byKey(const ValueKey('seat-card-0')));
        await _settle(tester);
        expect(find.byKey(const Key('seat-quick-sheet-e')), findsOneWidget);
        final concealedBtn = find.byKey(const Key('quick-kong-concealed-e'));
        await tester.ensureVisible(concealedBtn);
        await tester.tap(concealedBtn);
        await _settle(tester);
        await tester.runAsync(() => ctrl.idle);
        expect(ctrl.standings['e']!.net, greaterThan(0));
        final afterKong = ctrl.standings['e']!.net;

        // 2. 再點「阿東」座位卡 → 點「阿東 被追豬」→ 扣錢俾三家
        await tester.tap(find.byKey(const ValueKey('seat-card-0')));
        await _settle(tester);
        final chaseBtn = find.byKey(const Key('quick-chase-pig-e'));
        await tester.ensureVisible(chaseBtn);
        await tester.tap(chaseBtn);
        await _settle(tester);
        await tester.runAsync(() => ctrl.idle);
        expect(ctrl.standings['e']!.net, lessThan(afterKong));

        // 3. 再點「阿東」座位卡 → 點「阿南 出銃」→ 打開已預填阿東食糊、阿南出銃嘅記鋪單 → 入數
        await tester.tap(find.byKey(const ValueKey('seat-card-0')));
        await _settle(tester);
        final discardFromSouth = find.byKey(const Key('quick-discard-from-s'));
        await tester.ensureVisible(discardFromSouth);
        await tester.tap(discardFromSouth);
        await _settle(tester);
        final submit = find.byKey(const Key('record-submit'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await _settle(tester);
        await tester.runAsync(() => ctrl.idle);
        expect(ctrl.hands, hasLength(1));
        expect(ctrl.hands.first.winnerIds, ['e']);
        expect(ctrl.hands.first.discarderId, 's');

        // 4. 點座位卡右上角 ⇄ 圖示 → 直接開換人單
        await tester.tap(find.byKey(const ValueKey('seat-swap-0')));
        await _settle(tester);
        expect(find.textContaining('換人'), findsWidgets);
      } finally {
        await tester.runAsync(() => appDb.db.close());
      }
    });
  });
}
