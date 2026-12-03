import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('pokerRaiseTo enforces min 2×; Call/Raise update pot', () async {
    final path =
        '$inMemoryDatabasePath/poker-raise-${DateTime.now().microsecondsSinceEpoch}';
    final db = await AppDatabase.openAt(path);
    final repo = GameRepository(db);
    final players = [
      Player(id: 'a', name: 'A'),
      Player(id: 'b', name: 'B'),
      Player(id: 'c', name: 'C'),
    ];
    for (final p in players) {
      await repo.upsertPlayer(p);
    }
    final session = await repo.createSession(
      title: '德州raise',
      players: players,
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(
          mode: PokerMode.noChips,
          smallBlind: 1,
          bigBlind: 2,
          buyInChips: 1000,
          buyInMoney: 100,
        ),
      ),
    );
    final g = GameController(session, repo);
    g.mePlayerId = 'a';
    await g.ensurePokerState();
    await g.pokerStartHand();
    // Force acting seat to A (me)
    final st = g.pokerState!;
    st.actingIndex = 0;
    expect(st.currentBet, 2);
    expect(g.pokerMinRaiseTo, 4);
    expect(g.pokerCanRaise, isTrue);

    await g.pokerRaiseTo(3);
    expect(g.error, 'MIN_RAISE');
    g.error = null;

    await g.pokerRaiseTo(10);
    expect(g.error, isNull);
    expect(g.pokerState!.currentBet, 10);
    expect(g.pokerState!.pot, greaterThan(3));
    expect(g.pokerMinRaiseTo, 20);

    // Next actor faces call 10
    g.mePlayerId = g.players[g.pokerState!.actingIndex].id;
    final callNeed = g.pokerCallAmount;
    expect(callNeed, greaterThan(0));
  });

  test('readOnly participant sees min raise hint values', () {
    final session = GameSession(
      id: 'g1',
      title: '德州',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.noChips, bigBlind: 2),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final g = GameController.readOnly(session, mePlayerId: 'b');
    g.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 1,
      'handInProgress': true,
      'street': 'preflop',
      'pot': 12,
      'currentBet': 10,
      'lastRaiseSize': 8,
      'chips': {'a': 990, 'b': 1000},
      'moneyIn': {},
      'contributions': {'a': 10, 'b': 0},
      'folded': [],
      'stoodUp': [],
    });
    expect(g.pokerIsMyTurn, isTrue);
    expect(g.pokerMinRaiseTo, 20);
    expect(g.pokerCallAmount, 10);
    expect(g.pokerCanRaise, isTrue);
  });
}
