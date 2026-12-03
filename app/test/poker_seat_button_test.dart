import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:scoring/scoring.dart';

void main() {
  group('德州同一帳號唔可以坐兩個位', () {
    test('duplicateSeatError 用 accountId', () {
      final a = Candidate(name: 'Alice', playerId: 'p1', accountId: 'u1');
      final a2 = Candidate(name: 'AlicePhone', playerId: 'p2', accountId: 'u1');
      final err = duplicateSeatError(
        [a, a2, null, null],
        ['Alice', 'AlicePhone', 'Bob', 'Carol'],
      );
      expect(err, contains('唔可以坐兩個位'));
    });

    test('唔同帳號 OK', () {
      final a = Candidate(name: 'Alice', playerId: 'p1', accountId: 'u1');
      final b = Candidate(name: 'Bob', playerId: 'p2', accountId: 'u2');
      expect(
        duplicateSeatError([a, b, null, null], ['Alice', 'Bob', 'C', 'D']),
        isNull,
      );
    });
  });

  group('encodeSession poker snapshot', () {
    test('帶 poker 編碼同讀出', () {
      final s = GameSession(
        id: 'g1',
        title: '德州',
        players: [
          Player(id: 'a', name: 'A'),
          Player(id: 'b', name: 'B'),
        ],
        rules: RuleSet.pokerDefault,
        startedAt: DateTime(2026, 1, 1),
      );
      final enc = encodeSession(s, poker: {'buttonIndex': 1, 'handInProgress': false});
      expect(enc['poker']['buttonIndex'], 1);
      expect(pokerSnapshotFromEncoded(enc)!['buttonIndex'], 1);
      // decode 仍然正常
      final back = decodeSession(enc);
      expect(back.id, 'g1');
      expect(back.rules.isPoker, isTrue);
    });
  });
}
