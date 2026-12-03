import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/poker/poker_state.dart';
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
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final path =
        '$inMemoryDatabasePath/poker-ff-${DateTime.now().microsecondsSinceEpoch}';
    final db = await AppDatabase.openAt(path);
    repo = GameRepository(db);
  });

  Future<GameController> boot() async {
    final players = [
      Player(id: 'a', name: 'Amy'),
      Player(id: 'b', name: 'Ben'),
      Player(id: 'c', name: 'Cara'),
    ];
    for (final p in players) {
      await repo.upsertPlayer(p);
    }
    final session = await repo.createSession(
      title: 'pk',
      players: players,
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(
          mode: PokerMode.noChips,
          buyInChips: 1000,
          buyInMoney: 100,
          smallBlind: 1,
          bigBlind: 2,
        ),
      ),
    );
    final game = GameController(session, repo);
    await game.ensurePokerState();
    game.mePlayerId = null;
    return game;
  }

  Future<void> asActing(GameController game, Future<void> Function() fn) async {
    final id = game.players[game.pokerState!.actingIndex].id;
    game.mePlayerId = id;
    await fn();
    game.mePlayerId = null;
  }

  test('fold-win awards pot, sets banner, advances ready for next hand', () async {
    final game = await boot();
    await game.pokerStartHand();
    expect(game.pokerState!.pot, 3); // 1+2
    expect(game.pokerState!.betThisStreet.isNotEmpty, isTrue);

    await asActing(game, () => game.pokerNext()); // call
    await asActing(game, () => game.pokerFoldActing());
    await asActing(game, () => game.pokerFoldActing());

    expect(game.pokerState!.handInProgress, isFalse);
    expect(game.lastPotAward, isNotNull);
    expect(game.lastPotAward!.autoFold, isTrue);
    expect(game.lastPotAward!.amount, greaterThan(0));
    expect(game.lastPotAward!.headline.contains('Fold'), isTrue);
    expect(game.pokerState!.pot, 0);
    // winner stack > start after blinds paid then pot returned
    final winId = game.lastPotAward!.winnerIds.first;
    expect(game.pokerState!.chips[winId]!, greaterThan(997));
  });

  test('betting round advances street when toAct empty', () async {
    final game = await boot();
    await game.pokerStartHand();
    expect(game.pokerState!.street, 'preflop');

    // 3 players: everyone checks/calls around until toAct empty
    // Preflop: SB=1 posted, BB=2 posted, currentBet=2
    // Acting is UTG (left of BB). Call/check until street advances.
    var guard = 0;
    while (game.pokerState!.handInProgress &&
        game.pokerState!.street == 'preflop' &&
        guard++ < 20) {
      final st = game.pokerState!;
      if (st.showdownReady) break;
      await asActing(game, () => game.pokerNext());
    }
    expect(game.pokerState!.street, 'flop');
    expect(game.pokerState!.currentBet, 0);
    expect(game.pokerState!.betThisStreet, isEmpty);
  });

  testWidgets('UI shows fold-win banner', (tester) async {
    final session = GameSession(
      id: 'g',
      title: '德州',
      players: [
        Player(id: 'a', name: 'Amy'),
        Player(id: 'b', name: 'Ben'),
        Player(id: 'c', name: 'Cara'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.noChips, bigBlind: 2),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final g = GameController.readOnly(session, mePlayerId: 'a');
    g.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 0,
      'handInProgress': false,
      'street': 'preflop',
      'pot': 0,
      'currentBet': 0,
      'chips': {'a': 1030, 'b': 980, 'c': 990},
      'moneyIn': {},
      'contributions': {},
      'folded': [],
      'stoodUp': [],
    });
    g.lastPotAward = const PokerPotAward(
      winnerIds: ['a'],
      winnerNames: ['Amy'],
      amount: 30,
      autoFold: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(controller: g, child: const PokerTableScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const Key('poker-fold-win-banner')), findsOneWidget);
    expect(find.textContaining('其餘 Fold'), findsWidgets);
    // snack may animate; banner is enough
  });
}
