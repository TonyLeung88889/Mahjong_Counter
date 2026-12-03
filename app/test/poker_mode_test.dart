import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:scoring/scoring.dart';

void main() {
  test('ModeFilter 含德州且可篩', () {
    expect(ModeFilter.poker.label, '德州');
    expect(ModeFilter.poker.wireValue, 'poker');
    final recs = [
      SessionRecord(
        id: '1',
        title: 'p',
        startedAt: DateTime(2026, 1, 1),
        nets: const {'me': 50, 'a': -50},
        names: const {'me': 'me', 'a': 'a'},
        mode: GameMode.poker,
      ),
      SessionRecord(
        id: '2',
        title: 'm',
        startedAt: DateTime(2026, 1, 2),
        nets: const {'me': 10, 'a': -10},
        names: const {'me': 'me', 'a': 'a'},
        mode: GameMode.hongKong,
      ),
    ];
    final poker = filterByMode(recs, ModeFilter.poker);
    expect(poker.length, 1);
    expect(poker.first.id, '1');
    expect(summarize('me', poker).net, 50);
  });
}
