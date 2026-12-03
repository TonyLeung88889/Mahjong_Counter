import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  test('原貌轉帳加總＝各人淨額；可比精簡多筆', () {
    final players = [
      for (final e in [('a', 'A'), ('b', 'B'), ('c', 'C'), ('d', 'D')])
        Player(id: e.$1, name: e.$2),
    ];
    final s = GameSession(
      id: 't',
      title: 't',
      players: players,
      rules: const RuleSet(
        selfDrawMultiplier: defaultSelfDrawMultiplier,
        zimoRuleVersion: currentZimoRuleVersion,
      ),
      startedAt: DateTime.utc(2024),
    );
    s.record(HandDraft(
      type: HandType.discard,
      winnerIds: ['a'],
      discarderId: 'b',
      faan: 3,
    ));
    s.record(HandDraft(
      type: HandType.discard,
      winnerIds: ['c'],
      discarderId: 'a',
      faan: 5,
    ));
    final nets = s.nets();
    final original = s.originalSettlement();
    final compact = s.settlement();
    expect(original, isNotEmpty);
    // 原貌可多過精簡（兩鋪分開）
    expect(original.length >= compact.length, isTrue);

    final realized = {for (final id in nets.keys) id: 0};
    for (final t in original) {
      realized[t.fromId] = (realized[t.fromId] ?? 0) - t.amount;
      realized[t.toId] = (realized[t.toId] ?? 0) + t.amount;
    }
    expect(realized, nets);
    expect(nets.values.fold<int>(0, (a, b) => a + b), 0);
  });
}
