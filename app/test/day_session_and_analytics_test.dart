import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/day_session_repository.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/widgets/legal_notice.dart';
import 'package:mahjong_counter/widgets/mahjong_cross_layout.dart';
import 'package:mahjong_counter/widgets/poker_hud_view.dart';
import 'package:mahjong_counter/widgets/technical_analysis_view.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('DaySessionRepository (v13)', () {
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

    test('creates day session, starts HK/Paoma/Poker games, settles day', () async {
      final players = [
        const Player(id: 'p1', name: '阿東'),
        const Player(id: 'p2', name: '阿南'),
        const Player(id: 'p3', name: '阿西'),
        const Player(id: 'p4', name: '阿北'),
      ];
      final day = await dayRepo.create(
        title: '週末全日局',
        date: '2026-12-12',
        players: players,
      );
      expect(day.enabledModes, hasLength(3));

      await dayRepo.startGameInDay(
        day: day,
        mode: GameMode.hongKong,
        seatedPlayers: players,
      );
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
      expect(loaded!.games, hasLength(3));
      expect(loaded.games.map((g) => g.rules.mode).toSet(), {
        GameMode.hongKong,
        GameMode.paoma,
        GameMode.poker,
      });

      await dayRepo.settleDay(day.id);
      final settled = await dayRepo.load(day.id);
      expect(settled!.isSettled, isTrue);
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
                Expanded(child: TechnicalAnalysisView(report: report)),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('純屬私人社交計分'), findsOneWidget);
      expect(find.textContaining('上家勝率分析'), findsOneWidget);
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
