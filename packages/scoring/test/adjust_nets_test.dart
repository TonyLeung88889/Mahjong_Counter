import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  test('÷2 keeps sum 0', () {
    final a = adjustSessionNets(
      {'a': 100, 'b': -40, 'c': -30, 'd': -30},
      scale: 0.5,
    );
    expect(a.values.reduce((x, y) => x + y), 0);
    expect(a['a'], 50);
  });

  test('cap scales proportionally', () {
    final b = adjustSessionNets(
      {'a': 200, 'b': -100, 'c': -50, 'd': -50},
      scale: 1,
      capAbs: 100,
    );
    expect(b.values.reduce((x, y) => x + y), 0);
    expect(b.values.map((v) => v.abs()).reduce((x, y) => x > y ? x : y),
        lessThanOrEqualTo(100));
    expect(b['a'], 100);
  });
}
