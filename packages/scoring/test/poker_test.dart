import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  group('rebuyConvert', () {
    const r = PokerRules(chipsPerBuyIn: 1000, buyInMoney: 100);
    test('籌碼 → 金額', () {
      final c = rebuyConvert(config: r, chips: 500);
      expect(c.chips, 500);
      expect(c.moneyCents, 5000);
    });
    test('金額 → 籌碼', () {
      final c = rebuyConvert(config: r, money: 200);
      expect(c.moneyCents, 20000);
      expect(c.chips, 2000);
    });
  });

  group('settleChipsNets', () {
    test('兩人對賭：籌碼守恒淨額合計 0', () {
      const r = PokerRules(chipsPerBuyIn: 1000, buyInMoney: 100);
      final nets = settleChipsNets(
        rules: r,
        finalChips: {'a': 1500, 'b': 500},
        moneyIn: {'a': 100, 'b': 100},
      );
      expect(nets['a'], 50); // 150 - 100
      expect(nets['b'], -50); // 50 - 100
      expect(nets.values.fold<int>(0, (s, v) => s + v), 0);
    });
  });

  group('pokerHandResult', () {
    test('彩池贏家平分、其他人攤', () {
      final h = pokerHandResult(
        index: 1,
        seatIds: const ['a', 'b', 'c'],
        winnerIds: const ['a'],
        pot: 90,
      );
      expect(h.type, HandType.poker);
      expect(h.amountOf('a'), 90);
      expect(h.amountOf('b') + h.amountOf('c'), -90);
      expect(
        h.deltas.map((d) => d.amount).fold<int>(0, (s, v) => s + v),
        0,
      );
    });
  });

  group('PokerHandFlow', () {
    test('蓋牌跳過、結束轉 Button', () {
      final f = PokerHandFlow(seatIds: const ['a', 'b', 'c'], buttonIndex: 0);
      expect(f.buttonId, 'a');
      expect(f.actingId, 'b');
      f.fold('b');
      expect(f.actingId, 'c');
      f.endHandRotateButton();
      expect(f.buttonId, 'b');
      expect(f.folded, isEmpty);
    });
  });

  group('setButton', () {
    test('手動設 Button 之後順移從新位開始', () {
      final f = PokerHandFlow(seatIds: const ['a', 'b', 'c', 'd'], buttonIndex: 0);
      f.setButton(2); // c
      expect(f.buttonId, 'c');
      expect(f.actingId, 'd');
      f.endHandRotateButton();
      expect(f.buttonId, 'd');
    });

    test('無效座位 throw', () {
      final f = PokerHandFlow(seatIds: const ['a', 'b'], buttonIndex: 0);
      expect(() => f.setButton(-1), throwsA(isA<PokerEngineException>()));
      expect(() => f.setButton(2), throwsA(isA<PokerEngineException>()));
    });
  });
}

