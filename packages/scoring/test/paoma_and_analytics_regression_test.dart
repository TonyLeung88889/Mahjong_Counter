import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  const players = [
    Player(id: 'a', name: '東'),
    Player(id: 'b', name: '南'),
    Player(id: 'c', name: '西'),
    Player(id: 'd', name: '北'),
  ];

  group('跑馬仔自摸先有馬', () {
    test('出銃即使帶 horses > 0 都唔計馬，亦清零 hand.horses', () {
      const rules = RuleSet(name: '跑馬仔', mode: GameMode.paoma);
      final engine = ScoreEngine(rules);

      final discardHand = engine.score(
        index: 1,
        players: players,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['a'],
          discarderId: 'b',
          horses: 3,
        ),
      );
      expect(discardHand.horses, 0);
      expect(
          discardHand.deltas.firstWhere((d) => d.playerId == 'a').amount, 20);
      expect(
          discardHand.deltas.firstWhere((d) => d.playerId == 'b').amount, -20);
      expect(rules.paoma.discardPayout(3), 20);
    });

    test('自摸照計中馬：每中一馬每家多俾一個大', () {
      const rules = RuleSet(name: '跑馬仔', mode: GameMode.paoma);
      final engine = ScoreEngine(rules);

      final zimoHand = engine.score(
        index: 1,
        players: players,
        draft: const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['a'],
          horses: 2,
        ),
      );
      expect(zimoHand.horses, 2);
      // 每家 = 20 + 2*20 = 60；三家共 180
      expect(
          zimoHand.deltas.firstWhere((d) => d.playerId == 'a').amount, 180);
      expect(
          zimoHand.deltas.firstWhere((d) => d.playerId == 'b').amount, -60);
    });
  });

  group('技術分析多稱號', () {
    test('清章滿貫連勝零出銃會獲得多個稱號徽章', () {
      final session = GameSession(
        id: 's1',
        players: players,
        rules: const RuleSet(),
      );
      // 玩家 a 連續 3 鋪 10 番自摸，0 出銃
      for (var i = 0; i < 3; i++) {
        session.record(
          const HandDraft(
            type: HandType.selfDraw,
            winnerIds: ['a'],
            faan: 10,
          ),
        );
      }
      final report = analyzeSessions([session]);
      final a = report.byId('a')!;
      expect(a.titles, contains('連勝推土機'));
      expect(a.titles, contains('零出銃鐵壁'));
      expect(a.titles, contains('滿貫爆棚王'));
      // 樣本少於 10 鋪時，風格定位唔應直接判定為高門檻稱號（如攻守兼備雀聖／無雙雀神）
      expect(a.styleTag, '初試啼聲（樣本偏少）');
    });
  });
}
