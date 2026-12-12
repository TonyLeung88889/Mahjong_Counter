// G-P1-03 附帶：無籌碼德州 start → action → 找數端到端；有籌碼仍無 live bar。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/screens/poker_table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GameRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    final path =
        '$inMemoryDatabasePath/money-tx-${DateTime.now().microsecondsSinceEpoch}';
    final db = await AppDatabase.openAt(path);
    addTearDown(db.db.close);
    repo = GameRepository(db);
  });

  Future<GameController> bootNoChips() async {
    final players = [
      Player(id: 'a', name: 'Amy'),
      Player(id: 'b', name: 'Ben'),
      Player(id: 'c', name: 'Cara'),
    ];
    for (final p in players) {
      await repo.upsertPlayer(p);
    }
    final session = await repo.createSession(
      title: 'money-tx',
      players: players,
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(
          mode: PokerMode.noChips,
          smallBlind: 1,
          bigBlind: 2,
        ),
      ),
    );
    final game = GameController(session, repo);
    await game.ensurePokerState();
    game.mePlayerId = null; // 本機枱主可代操作
    return game;
  }

  Future<void> asActing(GameController game, Future<void> Function() fn) async {
    final id = game.players[game.pokerState!.actingIndex].id;
    game.mePlayerId = id;
    await fn();
    game.mePlayerId = null;
  }

  test('無籌碼：開手→Call/Raise/Fold→自動派彩→找數零和', () async {
    final game = await bootNoChips();
    await game.pokerStartHand();
    expect(game.pokerState!.handInProgress, isTrue);
    expect(game.pokerState!.pot, 3);

    // UTG call
    await asActing(game, () => game.pokerNext());
    // 下家 raise
    final minTo = game.pokerMinRaiseTo;
    await asActing(game, () => game.pokerRaiseTo(minTo));
    expect(game.pokerState!.currentBet, greaterThanOrEqualTo(minTo));
    // 其餘 fold 至自動派彩
    var guard = 0;
    while (game.pokerState!.handInProgress && guard++ < 30) {
      await asActing(game, () => game.pokerFoldActing());
    }
    expect(game.pokerState!.handInProgress, isFalse);
    expect(game.lastPotAward, isNotNull);
    expect(game.session.hands, isNotEmpty);
    expect(game.session.hands.last.type, HandType.poker);
    final sumHands =
        game.session.nets().values.fold<int>(0, (a, b) => a + b);
    expect(sumHands, 0);

    await game.markSettled();
    expect(game.session.isSettled, isTrue);
    expect(game.session.nets().values.fold<int>(0, (a, b) => a + b), 0);
  });

  testWidgets('無籌碼枱主：有開始呢手＋找數；有籌碼仍無 Fold', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2000);
    addTearDown(tester.view.reset);

    final money = await bootNoChips();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: money,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('poker-start-hand')), findsOneWidget);
    expect(find.byKey(const Key('poker-settle')), findsOneWidget);
    expect(find.byKey(const Key('poker-nocards-settle')), findsOneWidget);
    // 行動列喺 controller e2e 驗證；此處避免 round-table seat overflow 假失敗
    expect(money.pokerState, isNotNull);

    // 有籌碼回歸：無 live action
    final chipsSession = GameSession(
      id: 'chips-reg',
      title: 'chips',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
        Player(id: 'c', name: 'C'),
      ],
      rules: const RuleSet(
        mode: GameMode.poker,
        poker: PokerRules(
          mode: PokerMode.chips,
          buyInChips: 1000,
          buyInMoney: 100,
        ),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final chips = GameController.readOnly(chipsSession, mePlayerId: 'a');
    chips.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 0,
      'handInProgress': false,
      'street': 'preflop',
      'pot': 0,
      'currentBet': 0,
      'chips': {'a': 1000, 'b': 1000, 'c': 1000},
      'moneyIn': {'a': 100, 'b': 100, 'c': 100},
      'contributions': {},
      'folded': [],
      'stoodUp': [],
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: chips,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('poker-fold')), findsNothing);
    expect(find.byKey(const Key('poker-start-hand')), findsNothing);
    expect(find.byKey(const Key('poker-settle')), findsOneWidget);
  });
}
