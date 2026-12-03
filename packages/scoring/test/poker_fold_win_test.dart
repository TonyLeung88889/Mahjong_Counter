import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  test('soleSurvivorId when everyone else folded', () {
    expect(
      soleSurvivorId(
        seatIds: ['a', 'b', 'c'],
        folded: {'b', 'c'},
      ),
      'a',
    );
    expect(
      soleSurvivorId(
        seatIds: ['a', 'b', 'c'],
        folded: {'c'},
      ),
      isNull,
    );
  });

  test('settlePokerHandPerPots assigns each side pot separately', () {
    final contrib = {'a': 50, 'b': 100, 'c': 100};
    final pots = buildSidePots(contribution: contrib, folded: {});
    expect(pots.length, greaterThanOrEqualTo(2));
    final r = settlePokerHandPerPots(
      contribution: contrib,
      folded: {},
      winnersPerPot: [
        ['a'], // main
        ['b', 'c'], // side split
      ],
      seatOrder: ['a', 'b', 'c'],
      buttonIndex: 0,
    );
    expect(r.payouts['a'], greaterThan(0));
    expect((r.payouts['b'] ?? 0) + (r.payouts['c'] ?? 0), greaterThan(0));
  });

  test('pokerHandResult uses tracked contribution not manual pot', () {
    final h = pokerHandResult(
      index: 1,
      seatIds: ['a', 'b', 'c'],
      winnerIds: ['a'],
      contribution: {'a': 10, 'b': 20, 'c': 20},
      folded: {'b', 'c'},
      buttonIndex: 0,
    );
    expect(h.deltas.where((d) => d.playerId == 'a').first.amount, 40);
    expect(h.deltas.where((d) => d.playerId == 'b').first.amount, -20);
  });
}
