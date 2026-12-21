import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/day_session_repository.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/stats/analytics_service.dart';
import 'package:mahjong_counter/widgets/legal_notice.dart';
import 'package:mahjong_counter/widgets/mahjong_cross_layout.dart';
import 'package:mahjong_counter/widgets/poker_hud_view.dart';
import 'package:mahjong_counter/widgets/technical_analysis_view.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('DaySessionRepository (v14 — Friend Groups, Stats, Delete & Sync)', () {
    late AppDatabase appDb;
    late GameRepository gameRepo;
    late DaySessionRepository dayRepo;

    setUp(() async {
      appDb = await AppDatabase.openAt(inMemoryDatabasePath);
      gameRepo = GameRepository(appDb);
      dayRepo = DaySessionRepository(appDb, gameRepo);
    });

    tearDown(() async {
      await appDb.db.close();
    });

    test(
        'propagates friend group & linked accounts, auto-settles into stats/ledger/analytics/sync',
        () async {
      final group = await gameRepo.createGroup('大學同學');
      final players = [
        const Player(id: 'p1', name: '阿東'),
        const Player(id: 'p2', name: '阿南'),
        const Player(id: 'p3', name: '阿西'),
        const Player(id: 'p4', name: '阿北'),
      ];
      for (final p in players) {
        await gameRepo.upsertPlayer(p);
      }
      await gameRepo.setMePlayerId('p1');
      await gameRepo.linkAccount('p1', 'acc_me');
      await gameRepo.linkAccount('p2', 'acc_friend_south');

      final day = await dayRepo.create(
        title: '週末全日局',
        date: '2026-12-12',
        players: players,
        groupId: group.id,
      );
      expect(day.groupId, group.id);
      expect(day.enabledModes, hasLength(3));

      final hkSession = await dayRepo.startGameInDay(
        day: day,
        mode: GameMode.hongKong,
        seatedPlayers: players,
      );
      expect(hkSession.groupId, group.id);

      // 記一鋪清章自摸，寫入 DB
      final hand = hkSession.record(
        const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['p1'],
          faan: 3,
        ),
      );
      await gameRepo.insertHand(hkSession.id, hand);

      await dayRepo.startGameInDay(
        day: day,
        mode: GameMode.paoma,
        seatedPlayers: players,
      );
      await dayRepo.startGameInDay(
        day: day,
        mode: GameMode.poker,
        seatedPlayers: players,
      );

      final loaded = await dayRepo.load(day.id);
      expect(loaded, isNotNull);
      expect(loaded!.groupId, group.id);
      expect(loaded.games, hasLength(3));
      expect(loaded.games.map((g) => g.rules.mode).toSet(), {
        GameMode.hongKong,
        GameMode.paoma,
        GameMode.poker,
      });

      // 結算全日局應自動找數所有未結子場，並計入戰績、好友對帳、圈子帳本、全局技術分析與待同步佇列
      await dayRepo.settleDay(day.id);
      // 冪等回歸測試：重複呼叫 settleDay 與 settleSession 唔會令對帳重複計算
      await dayRepo.settleDay(day.id);
      await gameRepo.settleSession(hkSession);

      final settled = await dayRepo.load(day.id);
      expect(settled!.isSettled, isTrue);
      expect(settled.games.every((g) => g.isSettled), isTrue);

      final records = await gameRepo.settledRecords();
      expect(records, hasLength(3));
      expect(records.every((r) => r.groupId == group.id), isTrue);

      final ledger = await gameRepo.ledgerFor('p1');
      final groupRow =
          ledger.firstWhere((r) => r.otherId == 'p2' && r.groupId == group.id);
      // 全日局 3 場已找數子局（含 0 轉帳場）皆計入同場場數，重複 settle 唔會疊加
      expect(groupRow.gamesCount, 3);
      expect(ledger.any((r) => r.otherId == 'p2' && r.groupId == ''), isTrue);

      final pairGames = await gameRepo.pairGameBalances(
        groupId: group.id,
        gameType: GameMode.hongKong.name,
      );
      expect(pairGames, isNotEmpty);

      final analytics = await AnalyticsService(gameRepo).analyzeAll();
      expect(analytics.totalHands, 1);
      expect(analytics.players.any((m) => m.playerId == 'p1' && m.huCount == 1),
          isTrue);

      final unsynced = await gameRepo.unsyncedSettledIds();
      expect(unsynced, contains(hkSession.id));

      // 驗證刪除單場子牌局：還原對帳並寫入雲端 tombstone
      await dayRepo.deleteGameFromDay(day.id, hkSession.id);
      final afterChildDelete = await dayRepo.load(day.id);
      expect(afterChildDelete!.games, hasLength(2));
      final tombstones = await gameRepo.tombstonedIds();
      expect(tombstones, contains(hkSession.id));

      // 驗證連同所有場次刪除全日局：餘下 2 場亦寫入 tombstone
      final remainingIds = [for (final g in afterChildDelete.games) g.id];
      await dayRepo.deleteDay(day.id, deleteChildGames: true);
      expect(await dayRepo.load(day.id), isNull);
      final allTombstones = await gameRepo.tombstonedIds();
      for (final sid in remainingIds) {
        expect(allTombstones, contains(sid));
      }
    });

    test('sanitizes malicious groupId and rejects duplicate players', () async {
      final players = [
        const Player(id: 'a', name: 'A'),
        const Player(id: 'b', name: 'B'),
        const Player(id: 'c', name: 'C'),
        const Player(id: 'd', name: 'D'),
      ];
      final day = await dayRepo.create(
        title: '安全測試',
        date: '2026-12-12',
        players: players,
        groupId: "'; DROP TABLE day_sessions; --",
      );
      expect(day.groupId, isNull);

      expect(
        () => dayRepo.create(
          title: '重複玩家測試',
          date: '2026-12-12',
          players: const [
            Player(id: 'dup', name: 'A'),
            Player(id: 'dup', name: 'B'),
            Player(id: 'c', name: 'C'),
            Player(id: 'd', name: 'D'),
          ],
        ),
        throwsArgumentError,
      );
    });
  });

  group('MahjongCrossGrid & MahjongCrossSeatBoard', () {
    testWidgets('renders 320px width at 1.3x text scale without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 568),
              textScaler: TextScaler.linear(1.3),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(8),
                child: MahjongCrossSeatBoard(
                  seatNames: const ['超級長名東位', '超級長名南位', '超級長名西位', '超級長名北位'],
                  onRotatePerspective: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('自家'), findsOneWidget);
      expect(find.textContaining('上家'), findsOneWidget);
      expect(find.textContaining('對家'), findsOneWidget);
      expect(find.textContaining('下家'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('TechnicalAnalysisView, PokerHudView & LegalNoticeBanner', () {
    testWidgets('renders analytics report and legal notice banner',
        (tester) async {
      final players = [
        const Player(id: 'e', name: '阿東'),
        const Player(id: 's', name: '阿南'),
        const Player(id: 'w', name: '阿西'),
        const Player(id: 'n', name: '阿北'),
      ];
      final session = GameSession(
        id: 's1',
        title: '測試清章',
        players: players,
        rules: RuleSet.hongKongFull,
      );
      session.record(
        const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['e'],
          faan: 3,
        ),
      );

      final report = analyzeSessions([session]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const LegalNoticeBanner(compact: true),
                Expanded(
                  child: SingleChildScrollView(
                    child: TechnicalAnalysisView(report: report),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('親友社交計分'), findsOneWidget);
      expect(find.textContaining('上家坐誰勝率最高'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders PokerHudView cleanly for poker report',
        (tester) async {
      final players = [
        const Player(id: 'p1', name: 'Alice'),
        const Player(id: 'p2', name: 'Bob'),
      ];
      final session = GameSession(
        id: 'pk1',
        title: '測試德州',
        players: players,
        rules: RuleSet.pokerDefault,
      );
      final report = analyzePokerSessions([session]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PokerHudView(report: report),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Smart HUD'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
