import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  test('重放 + Undo 之後總分同統計一致', () {
    final session = GameSession(
      id: 'g1',
      players: const [
        Player(id: 'you', name: '你'),
        Player(id: 'ming', name: '阿明'),
        Player(id: 'keung', name: '阿強'),
        Player(id: 'mei', name: '阿美'),
      ],
    );

    session.record(const HandDraft(
      type: HandType.discard,
      winnerIds: ['you'],
      discarderId: 'ming',
      faan: 3,
    ));
    session.record(const HandDraft(
      type: HandType.selfDraw,
      winnerIds: ['mei'],
      faan: 2,
    ));

    var s = session.standings();
    expect(s['you']!.net, 8 - 2); // 2番 \$4 自摸共收 1.5×= \$6 → 每家 \$2
    expect(s['mei']!.zimo, 1);
    expect(s['ming']!.chong, 1);
    expect(session.nets().values.fold<int>(0, (a, b) => a + b), 0);

    session.undo();
    s = session.standings();
    expect(s['mei']!.zimo, 0);
    expect(s['you']!.net, 8);
    expect(s['ming']!.net, -8);
  });

  test('找數文字含轉帳方向', () {
    final session = GameSession(
      id: 'g2',
      title: '大學同學',
      players: const [
        Player(id: 'you', name: '你'),
        Player(id: 'ming', name: '阿明'),
        Player(id: 'keung', name: '阿強'),
        Player(id: 'mei', name: '阿美'),
      ],
    );
    session.record(const HandDraft(
      type: HandType.discard,
      winnerIds: ['you'],
      discarderId: 'ming',
      faan: 5,
    ));
    final text = session.settlementText();
    expect(text, contains('阿明 → 你'));
    expect(text, contains('淨額加總 = 0'));
  });
}
