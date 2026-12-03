import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

final east = Player(id: 'e', name: '東');
final south = Player(id: 's', name: '南');
final west = Player(id: 'w', name: '西');
final north = Player(id: 'n', name: '北');
final four = [east, south, west, north];

void expectNetsZeroSum(GameSession s) {
  expect(s.nets().values.fold<int>(0, (a, b) => a + b) + s.jackpotPool, 0);
}

void main() {
  group('G-P1-03 Jackpot', () {
    test('關／缺欄＝現況基線（同 hongKongFull）', () {
      final off = GameSession(
        id: 'off',
        players: four,
        rules: const RuleSet(jackpotEnabled: false),
      );
      final legacy = GameSession(
        id: 'legacy',
        players: four,
        rules: RuleSet.fromJson({'capMoney': 128, 'chongMode': 'full'}),
      );
      expect(legacy.rules.jackpotEnabled, isFalse);

      for (final s in [off, legacy]) {
        final r = s.record(const HandDraft(
          type: HandType.discard,
          winnerIds: ['e'],
          discarderId: 's',
          faan: 3,
        ));
        expect(r.jackpotInject, 0);
        expect(r.jackpotAward, 0);
        expect(r.amountOf('e'), 8);
        expect(r.amountOf('s'), -8);
        expect(s.jackpotPool, 0);
        expect(s.nets().values.fold<int>(0, (a, b) => a + b), 0);
      }
    });

    test('開：注入＋食糊派發零和；獎池歸零', () {
      final s = GameSession(
        id: 'on',
        players: four,
        rules: const RuleSet(jackpotEnabled: true, baseUnit: 1),
      );
      final r = s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['e'],
        discarderId: 's',
        faan: 3,
      ));
      // ante 1×4＝4 注入，即派 4 畀東
      expect(r.jackpotInject, 4);
      expect(r.jackpotAward, 4);
      expect(r.jackpotPoolAfter, 0);
      expect(s.jackpotPool, 0);
      // 計分 8 + 獎池淨 +3（收 4 − 付 1）
      expect(r.amountOf('e'), 8 + 3);
      expect(r.amountOf('s'), -8 - 1);
      expect(r.amountOf('w'), -1);
      expect(r.amountOf('n'), -1);
      expect(s.nets().values.fold<int>(0, (a, b) => a + b), 0);
      expectNetsZeroSum(s);
    });

    test('開：流局只注入唔派；找數退回後零和', () {
      final s = GameSession(
        id: 'draw',
        players: four,
        rules: const RuleSet(jackpotEnabled: true, baseUnit: 2),
      );
      final r = s.record(const HandDraft(
        type: HandType.draw,
        winnerIds: [],
      ));
      expect(r.jackpotInject, 8);
      expect(r.jackpotAward, 0);
      expect(r.jackpotPoolAfter, 8);
      expect(s.jackpotPool, 8);
      expect(r.amountOf('e'), -2);
      expect(s.nets().values.fold<int>(0, (a, b) => a + b), -8);
      expectNetsZeroSum(s);

      final refund = s.refundJackpotPool();
      expect(refund, isNotNull);
      expect(refund!.kind, ExtraKind.jackpotRefund);
      expect(s.jackpotPool, 0);
      expect(s.nets().values.fold<int>(0, (a, b) => a + b), 0);
    });

    test('一炮多響：獎池平分', () {
      final s = GameSession(
        id: 'multi',
        players: four,
        rules: const RuleSet(jackpotEnabled: true, baseUnit: 1),
      );
      // 先流局積池
      s.record(const HandDraft(type: HandType.draw, winnerIds: []));
      expect(s.jackpotPool, 4);
      final r = s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['e', 'w'],
        discarderId: 's',
        faan: 3,
      ));
      // prev 4 + inject 4 = 8 派兩人
      expect(r.jackpotInject, 4);
      expect(r.jackpotAward, 8);
      expect(r.jackpotPoolAfter, 0);
      expect(s.jackpotPool, 0);
      expect(s.nets().values.fold<int>(0, (a, b) => a + b), 0);
    });

    test('Undo 還原獎池', () {
      final s = GameSession(
        id: 'undo',
        players: four,
        rules: const RuleSet(jackpotEnabled: true),
      );
      s.record(const HandDraft(type: HandType.draw, winnerIds: []));
      expect(s.jackpotPool, 4);
      s.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['e'],
        faan: 3,
      ));
      expect(s.jackpotPool, 0);
      s.undo();
      expect(s.jackpotPool, 4);
      s.undo();
      expect(s.jackpotPool, 0);
      expect(s.hands, isEmpty);
    });

    test('rules_json round-trip', () {
      const r = RuleSet(
        jackpotEnabled: true,
        jackpotAntePerHand: 5,
        falseHuBao: true,
      );
      final back = RuleSet.fromJson(r.toJson());
      expect(back.jackpotEnabled, isTrue);
      expect(back.jackpotAntePerHand, 5);
      expect(back.effectiveJackpotAnte, 5);
      expect(RuleSet.fromJson({'mode': 'paoma'}).jackpotEnabled, isFalse);
      expect(
        RuleSet.fromJson({'mode': 'paoma', 'jackpotEnabled': true})
            .jackpotEnabled,
        isFalse,
      );
      expect(
        RuleSet.fromJson({'mode': 'poker', 'jackpotEnabled': true})
            .jackpotEnabled,
        isFalse,
      );
    });

    test('開場後 lockJackpotAfterStart 拒偷改', () {
      const prior = RuleSet(jackpotEnabled: true, jackpotAntePerHand: 2);
      const flipped = RuleSet(jackpotEnabled: false);
      final locked = RuleSet.lockJackpotAfterStart(prior, flipped);
      expect(locked.jackpotEnabled, isTrue);
      expect(locked.jackpotAntePerHand, 2);
      expect(prior.sameJackpotLock(flipped), isFalse);
      expect(prior.sameJackpotLock(locked), isTrue);
    });

    test('GameSession.rules 係 final：中途唔能換 RuleSet 參考', () {
      final s = GameSession(
        id: 'lock',
        players: four,
        rules: const RuleSet(jackpotEnabled: true),
      );
      expect(s.rules.jackpotEnabled, isTrue);
      // 記鋪跟開枱 rules；關咗嘅引擎唔會套用
      s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['e'],
        discarderId: 's',
        faan: 3,
      ));
      expect(s.hands.last.jackpotInject, greaterThan(0));
    });
  });
}
