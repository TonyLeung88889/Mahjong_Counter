import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  const players = [
    Player(id: 'a', name: '東'),
    Player(id: 'b', name: '南'),
    Player(id: 'c', name: '西'),
    Player(id: 'd', name: '北'),
  ];

  group('一炮多響（港式標準：出銃者全包所有贏家，旁家唔使俾錢）', () {
    test(r'半銃 3番（10番 $256 封頂，$16/家）：一炮兩響由出銃者全包 $32，旁家 $0', () {
      const rules = RuleSet(
        chongMode: ChongMode.half,
        capFaan: 10,
        capMoney: 256,
        minFaan: 3,
      );
      final res = const ScoreEngine(rules).score(
        index: 1,
        players: players,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['b', 'c'],
          discarderId: 'a',
          faan: 3,
        ),
      );
      final byId = {for (final d in res.deltas) d.playerId: d.amount};
      expect(byId['a'], -32);
      expect(byId['b'], 16);
      expect(byId['c'], 16);
      expect(byId['d'], 0);
      expect(byId.values.fold<int>(0, (x, y) => x + y), 0);
    });

    test(r'全銃 3番（10番 $256 封頂，$16/家）：一炮兩響由出銃者全包 $32，旁家 $0', () {
      const rules = RuleSet(
        chongMode: ChongMode.full,
        capFaan: 10,
        capMoney: 256,
        minFaan: 3,
      );
      final res = const ScoreEngine(rules).score(
        index: 1,
        players: players,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['b', 'c'],
          discarderId: 'a',
          faan: 3,
        ),
      );
      final byId = {for (final d in res.deltas) d.playerId: d.amount};
      expect(byId['a'], -32);
      expect(byId['b'], 16);
      expect(byId['c'], 16);
      expect(byId['d'], 0);
    });

    test('半銃單人食糊仍然維持半銃分擔（出銃一半、另外兩家平分一半）', () {
      const rules = RuleSet(
        chongMode: ChongMode.half,
        capFaan: 10,
        capMoney: 256,
        minFaan: 3,
      );
      final res = const ScoreEngine(rules).score(
        index: 1,
        players: players,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['b'],
          discarderId: 'a',
          faan: 3,
        ),
      );
      final byId = {for (final d in res.deltas) d.playerId: d.amount};
      expect(byId['a'], -8);
      expect(byId['b'], 16);
      expect(byId['c'], -4);
      expect(byId['d'], -4);
    });
  });
}
