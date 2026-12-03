
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:scoring/scoring.dart';

void main() {
  group('pokerIsMyTurn / live participant', () {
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
            poker: PokerRules(mode: PokerMode.noChips),
          ),
          startedAt: DateTime(2026, 1, 1),
        );

    Map<String, dynamic> snap({required int acting}) => {
          'buttonIndex': 0,
          'actingIndex': acting,
          'handInProgress': true,
          'street': 'preflop',
          'pot': 0,
          'currentBet': 0,
          'chips': {'a': 0, 'b': 0, 'c': 0},
          'moneyIn': {},
          'contributions': {},
          'folded': [],
          'stoodUp': [],
        };

    test('readOnly 輪到自己 → pokerIsMyTurn true；計分仍 locked', () {
      final g = GameController.readOnly(session(), mePlayerId: 'b');
      g.applyPokerSnapshot(snap(acting: 1));
      expect(g.pokerIsMyTurn, isTrue);
      expect(g.locked, isTrue);
      expect(g.session.isSettled, isFalse);
    });

    test('readOnly 輪到別人 → 等待名', () {
      final g = GameController.readOnly(session(), mePlayerId: 'b');
      g.applyPokerSnapshot(snap(acting: 0));
      expect(g.pokerIsMyTurn, isFalse);
      expect(g.pokerWaitingForName, 'A');
    });
  });
}
