import 'dart:convert';

import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

const you = Player(id: 'you', name: '你');
const ming = Player(id: 'ming', name: '阿明');
const keung = Player(id: 'keung', name: '阿強');
const mei = Player(id: 'mei', name: '阿美');
const tony = Player(id: 'tony', name: 'Tony');

void main() {
  test('來回：鋪、換人、槓／追豬、統計同找數一樣，唔帶收款資料', () {
    final s = GameSession(
      id: 's1',
      title: '星期五',
      players: const [you, ming, keung, mei],
      rules: RuleSet(
          mode: GameMode.paoma, paoma: PaomaRules.forStake(50, horses: 8)),
    );
    s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['ming', 'keung'],
        discarderId: 'you',
        faan: 3));
    s.recordExtra(kind: ExtraKind.kongConcealed, actorId: 'ming');
    s.swap(seat: 1, incoming: tony);
    s.record(
        const HandDraft(type: HandType.selfDraw, winnerIds: ['tony'], faan: 4));
    s.recordExtra(kind: ExtraKind.chasePig, actorId: 'you');

    final wire = jsonEncode(encodeSession(s));
    expect(wire.contains('9123'), isFalse);
    final back = decodeSession(jsonDecode(wire) as Map<String, dynamic>);

    expect(back.hands, hasLength(2));
    expect(back.swaps.single.incoming.name, 'Tony');
    expect(back.extras, hasLength(2));
    expect(back.players.map((p) => p.id), ['you', 'tony', 'keung', 'mei']);
    expect(back.timeline().length, s.timeline().length);
    for (final p in s.participants) {
      expect(back.standings()[p.id]!.net, s.standings()[p.id]!.net);
    }
    final a = computeGameStats(s), b = computeGameStats(back);
    for (var i = 0; i < a.players.length; i++) {
      final x = a.players[i], y = b.players[i];
      expect([
        y.player.id,
        y.hu,
        y.zimo,
        y.chong,
        y.net,
        y.swappedIn,
        y.swappedOut
      ], [
        x.player.id,
        x.hu,
        x.zimo,
        x.chong,
        x.net,
        x.swappedIn,
        x.swappedOut
      ]);
    }
    expect(back.rules.mode, GameMode.paoma);
  });

  test('唔識嘅版本／壞資料 → FormatException', () {
    expect(() => decodeSession({'v': 99}), throwsFormatException);
    expect(() => decodeSession({'v': 1, 'id': 3}), throwsFormatException);
  });
}
