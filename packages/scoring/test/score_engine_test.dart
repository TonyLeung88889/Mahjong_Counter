import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

final east = Player(id: 'e', name: '東');
final south = Player(id: 's', name: '南');
final west = Player(id: 'w', name: '西');
final north = Player(id: 'n', name: '北');
final four = [east, south, west, north];

void expectZeroSum(HandResult r) {
  expect(r.deltas.fold<int>(0, (a, d) => a + d.amount), 0);
}

void main() {
  group('全銃出銃', () {
    const engine = ScoreEngine(RuleSet.hongKongFull);

    test('3番出銃：出銃者付 8，食糊 +8', () {
      final r = engine.score(
        index: 1,
        players: four,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['e'],
          discarderId: 's',
          faan: 3,
        ),
      );
      expectZeroSum(r);
      expect(r.amountOf('e'), 8);
      expect(r.amountOf('s'), -8);
      expect(r.amountOf('w'), 0);
      expect(r.amountOf('n'), 0);
      expect(r.deltas.firstWhere((d) => d.playerId == 'e').hu, 1);
      expect(r.deltas.firstWhere((d) => d.playerId == 's').chong, 1);
      expect(r.deltas.firstWhere((d) => d.playerId == 'e').zimo, 0);
    });
  });

  group('半銃出銃', () {
    const engine = ScoreEngine(RuleSet.hongKongHalf);

    test('3番半銃：出銃付一半，其餘兩家分另一半', () {
      final r = engine.score(
        index: 1,
        players: four,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['e'],
          discarderId: 's',
          faan: 3,
        ),
      );
      expectZeroSum(r);
      expect(r.amountOf('e'), 8);
      expect(r.amountOf('s'), -4);
      expect(r.amountOf('w'), -2);
      expect(r.amountOf('n'), -2);
    });

    test('單數番值尾數由出銃者消化', () {
      // 番值曲線會按 capFaan → capMoney 等比放大，所以要將計價番同金額
      // 釘死喺 1番 = $5，番值先係單數。
      const rules = RuleSet(
        chongMode: ChongMode.half,
        faanMultipliers: [1, 5],
        capFaan: 1,
        capMoney: 5,
      );
      const oddEngine = ScoreEngine(rules);
      expect(rules.payoutForFaan(1), 5);
      final r = oddEngine.score(
        index: 1,
        players: four,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['e'],
          discarderId: 's',
          faan: 1,
        ),
      );
      expectZeroSum(r);
      expect(r.amountOf('e'), 5);
      // 公平份額：出銃 2.5，其餘兩家各 1.25。尾數全部歸出銃者。
      expect(r.amountOf('s'), -3);
      expect(r.amountOf('w'), -1);
      expect(r.amountOf('n'), -1);
    });
  });

  group('自摸', () {
    const engine = ScoreEngine(RuleSet.hongKongFull);

    test('自摸三家各付 1.5 倍（預設），食糊+1 自摸+1', () {
      final r = engine.score(
        index: 1,
        players: four,
        draft: const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['w'],
          faan: 3,
        ),
      );
      expectZeroSum(r);
      expect(r.amountOf('w'), 36);
      expect(r.amountOf('e'), -12);
      expect(r.amountOf('s'), -12);
      expect(r.amountOf('n'), -12);
      final w = r.deltas.firstWhere((d) => d.playerId == 'w');
      expect(w.hu, 1);
      expect(w.zimo, 1);
      expect(w.chong, 0);
    });

    test('包自摸由包家付三份', () {
      final r = engine.score(
        index: 1,
        players: four,
        draft: const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['w'],
          faan: 3,
          baoPlayerId: 'e',
        ),
      );
      expectZeroSum(r);
      expect(r.amountOf('w'), 36);
      expect(r.amountOf('e'), -36);
      expect(r.amountOf('s'), 0);
      expect(r.amountOf('n'), 0);
    });
  });

  group('自摸倍數（1.0.5）', () {
    const draft = HandDraft(type: HandType.selfDraw, winnerIds: ['w'], faan: 3);

    test('3番 \$32：每家俾 \$48，贏家收 \$144', () {
      const rules = RuleSet(capFaan: 10, capMoney: 512);
      expect(rules.payoutForFaan(3), 32);
      final r =
          const ScoreEngine(rules).score(index: 1, players: four, draft: draft);
      expectZeroSum(r);
      expect(r.amountOf('w'), 144);
      for (final id in ['e', 's', 'n']) {
        expect(r.amountOf(id), -48);
      }
    });

    test('1 倍／2 倍／自訂', () {
      for (final (m, each) in [(1.0, 32), (2.0, 64), (1.25, 40)]) {
        final rules =
            RuleSet(capFaan: 10, capMoney: 512, selfDrawMultiplier: m);
        expect(rules.selfDrawShare(3), each);
        expect(rules.payoutTable()[3].selfDrawEach, each);
      }
    });

    test('唔係整數就四捨五入到整蚊（.5 進位）', () {
      const rules = RuleSet(capMoney: 128); // 雞糊 \$1
      expect(rules.payoutForFaan(0), 1);
      expect(rules.selfDrawShare(0), 2); // 1.5 → 2
      const r2 = RuleSet(capMoney: 128, selfDrawMultiplier: 1.2);
      expect(r2.selfDrawShare(0), 1); // 1.2 → 1
    });

    test('舊牌局（冇寫倍數）照舊 1 倍；有寫就照寫', () {
      final old = RuleSet.fromJson({'capFaan': 10, 'capMoney': 128});
      expect(old.selfDrawMultiplier, 1.0);
      expect(old.zimoRuleVersion, 1);
      expect(old.selfDrawShare(3), 8);
      final oldInt = RuleSet.fromJson({'selfDrawMultiplier': 2});
      expect(oldInt.selfDrawMultiplier, 2.0);
      const fresh = RuleSet();
      final back = RuleSet.fromJson(fresh.toJson());
      expect(back.selfDrawMultiplier, 1.5);
      expect(back.zimoRuleVersion, currentZimoRuleVersion);
    });

    test('跑馬仔唔受影響', () {
      const r = RuleSet(mode: GameMode.paoma, selfDrawMultiplier: 2);
      final res = const ScoreEngine(r).score(
        index: 1,
        players: four,
        draft: const HandDraft(type: HandType.selfDraw, winnerIds: ['w']),
      );
      expect(res.amountOf('e'), -r.paoma.selfDrawEach(0));
    });

    test('倍數範圍', () {
      expect(
          const RuleSet(selfDrawMultiplier: 0.5).validateHongKong(), isNotNull);
      expect(
          const RuleSet(selfDrawMultiplier: 6).validateHongKong(), isNotNull);
      expect(const RuleSet().validateHongKong(), isNull);
    });
  });

  group('一炮多響', () {
    const engine = ScoreEngine(RuleSet.hongKongFull);

    test('兩家食糊，出銃計 1 次，兩家各計食糊 1', () {
      final r = engine.score(
        index: 1,
        players: four,
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['e', 'w'],
          discarderId: 's',
          faan: 3,
        ),
      );
      expectZeroSum(r);
      expect(r.amountOf('e'), 8);
      expect(r.amountOf('w'), 8);
      expect(r.amountOf('s'), -16);
      expect(r.deltas.firstWhere((d) => d.playerId == 's').chong, 1);
      expect(r.deltas.firstWhere((d) => d.playerId == 'e').hu, 1);
      expect(r.deltas.firstWhere((d) => d.playerId == 'w').hu, 1);
    });
  });

  group('流局', () {
    test('零金額零統計', () {
      const engine = ScoreEngine(RuleSet.hongKongFull);
      final r = engine.score(
        index: 2,
        players: four,
        draft: const HandDraft(type: HandType.draw, winnerIds: []),
      );
      expectZeroSum(r);
      for (final d in r.deltas) {
        expect(d.amount, 0);
        expect(d.hu + d.chong + d.zimo, 0);
      }
    });
  });

  group('封頂', () {
    test('10番128 時 3番係 8，13番按比例 384', () {
      const rules = RuleSet(capFaan: 10, capMoney: 128);
      expect(rules.payoutForFaan(3), 8);
      expect(rules.payoutForFaan(10), 128);
      expect(rules.payoutForFaan(13), 384);
    });

    test('10番256 時其他番自動加倍，13番 768', () {
      const rules = RuleSet(capFaan: 10, capMoney: 256);
      expect(rules.payoutForFaan(3), 16);
      expect(rules.payoutForFaan(10), 256);
      expect(rules.payoutForFaan(13), 768);
    });

    test('開封頂後 13番鎖死 256', () {
      const rules = RuleSet(capFaan: 10, capMoney: 256, capEnabled: true);
      expect(rules.payoutForFaan(13), 256);
    });
  });

  group('炸糊', () {
    test('賠三家爆番自摸', () {
      const rules = RuleSet(capFaan: 10, capMoney: 128, selfDrawMultiplier: 1);
      const engine = ScoreEngine(rules);
      final r = engine.score(
        index: 1,
        players: four,
        draft: const HandDraft(
          type: HandType.falseHu,
          winnerIds: [],
          discarderId: 'e',
        ),
      );
      expectZeroSum(r);
      expect(r.amountOf('e'), -384);
      expect(r.amountOf('s'), 128);
      expect(r.amountOf('w'), 128);
      expect(r.amountOf('n'), 128);
    });
  });
}
