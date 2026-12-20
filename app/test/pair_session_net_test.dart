import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/stats/session_stats.dart';

void main() {
  group('pairFlowsFromNets §5.8.1', () {
    test('A+100 B+50 C-90 D-60 → 比例分拆', () {
      final t = pairFlowsFromNets({'A': 100, 'B': 50, 'C': -90, 'D': -60});
      num between(String a, String b) {
        for (final x in t) {
          if (x.fromId == a && x.toId == b) return x.amount;
          if (x.fromId == b && x.toId == a) return -x.amount;
        }
        return 0;
      }

      expect(between('C', 'A'), 60);
      expect(between('C', 'B'), 30);
      expect(between('D', 'A'), 40);
      expect(between('D', 'B'), 20);
      // 贏家之間唔互轉
      expect(between('A', 'B'), 0);
    });

    test('除唔盡 → 2 位小數', () {
      final t = pairFlowsFromNets({'A': 100, 'B': 50, 'C': -100, 'D': -50});
      num paid(String from, String to) {
        for (final x in t) {
          if (x.fromId == from && x.toId == to) return x.amount;
        }
        return 0;
      }

      expect(paid('C', 'A'), 66.67);
      expect(paid('C', 'B'), 33.33);
      expect(paid('D', 'A'), 33.33);
      expect(paid('D', 'B'), 16.67);
    });

    test('單一贏家全收', () {
      final t = pairFlowsFromNets({'A': 80, 'B': -30, 'C': -50});
      expect(t, hasLength(2));
      expect(
        t.where((x) => x.fromId == 'B' && x.toId == 'A').single.amount,
        30,
      );
      expect(
        t.where((x) => x.fromId == 'C' && x.toId == 'A').single.amount,
        50,
      );
    });
  });
}
