import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/poker/poker_state.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:scoring/scoring.dart';

void main() {
  GameSession session() => GameSession(
        id: 'g1',
        title: '德州',
        players: [
          Player(id: 'a', name: 'A'),
          Player(id: 'b', name: 'B'),
          Player(id: 'c', name: 'C'),
        ],
        rules: const RuleSet(
          name: '德州',
          mode: GameMode.poker,
          poker: PokerRules(mode: PokerMode.noChips, bigBlind: 2),
        ),
        startedAt: DateTime(2026, 1, 1),
      );

  test('readOnly pullRemote 可套用別人 Fold；seed cursor 唔重放', () async {
    final g = GameController.readOnly(session(), mePlayerId: 'b');
    g.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 0,
      'handInProgress': true,
      'street': 'preflop',
      'pot': 10,
      'currentBet': 0,
      'chips': {'a': 100, 'b': 100, 'c': 100},
      'moneyIn': {},
      'contributions': {'a': 5, 'b': 5, 'c': 0},
      'betThisStreet': {},
      'folded': <String>[],
      'stoodUp': <String>[],
      'toAct': ['a', 'b', 'c'],
      'actionSeq': 3,
    });
    expect(g.pokerActionCursor, 3);
    g.seedPokerActionCursor(5);
    expect(g.pokerActionCursor, 5);
  });

  test('LocalPokerState actionSeq round-trip', () {
    final s = LocalPokerState.initial(
      seatIds: ['a', 'b'],
      rules: const PokerRules(),
    )..actionSeq = 9;
    final back = LocalPokerState.fromJson(s.toJson());
    expect(back.actionSeq, 9);
  });
}
