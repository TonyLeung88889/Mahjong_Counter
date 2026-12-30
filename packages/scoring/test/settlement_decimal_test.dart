import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  group('Decimal zero-error scaled settlement', () {
    test('÷5 keeps exact symmetric decimals (+16/0/-8/-8 -> +3.2/0/-1.6/-1.6)',
        () {
      final raw = {'a': 16, 'b': 0, 'c': -8, 'd': -8};
      final adjusted = adjustSessionNetsDecimal(raw, scale: 0.2);

      expect(adjusted['a'], closeTo(3.2, 1e-9));
      expect(adjusted['b'], closeTo(0.0, 1e-9));
      expect(adjusted['c'], closeTo(-1.6, 1e-9));
      expect(adjusted['d'], closeTo(-1.6, 1e-9));

      // Strict symmetry & zero-sum
      expect(adjusted['c'], equals(adjusted['d']));
      final sum = adjusted.values.fold<double>(0.0, (s, v) => s + v);
      expect(sum, closeTo(0.0, 1e-9));

      final transfers = settleDecimal(adjusted);
      expect(transfers.length, 2);
      expect(transfers.every((t) => t.toId == 'a'), isTrue);
      expect(transfers.every((t) => (t.amount - 1.6).abs() < 1e-9), isTrue);

      final text = formatDecimalSettlementText(
        title: '測試找數',
        players: const [
          Player(id: 'a', name: 'A'),
          Player(id: 'b', name: 'B'),
          Player(id: 'c', name: 'C'),
          Player(id: 'd', name: 'D'),
        ],
        transfers: transfers,
      );
      expect(text, contains('C → A  \$1.6'));
      expect(text, contains('D → A  \$1.6'));
      expect(text, isNot(contains('\$1.60')));
    });

    test('whole numbers format without decimals while 2-decimal values stay exact',
        () {
      expect(formatDecimalAmount(120), '120');
      expect(formatDecimalAmount(120.0), '120');
      expect(formatDecimalAmount(3.2), '3.2');
      expect(formatDecimalAmount(3.33), '3.33');
    });

    test('capAbs scales proportionally and preserves exact zero-sum in cents',
        () {
      final raw = {'a': 300, 'b': -100, 'c': -100, 'd': -100};
      final adjusted = adjustSessionNetsDecimal(raw, capAbs: 100);
      expect(adjusted['a'], closeTo(100.0, 1e-9));
      final sumCents = adjusted.values
          .fold<int>(0, (s, v) => s + (v * 100).round());
      expect(sumCents, 0);
      final transfers = settleDecimal(adjusted);
      final totalTransferredCents = transfers.fold<int>(
        0,
        (s, t) => s + (t.amount * 100).round(),
      );
      expect(totalTransferredCents, 10000);
    });
  });
}
