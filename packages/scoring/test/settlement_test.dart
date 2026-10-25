import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  test('規格例子：最大債務人付給最大債權人', () {
    final transfers = settle({
      'a': 100,
      'b': 30,
      'c': -80,
      'd': -50,
    });
    expect(transfers.length, 3);
    final sumToA = transfers
        .where((t) => t.toId == 'a')
        .fold<int>(0, (a, t) => a + t.amount);
    expect(sumToA, 100);
    expect(
      transfers.fold<int>(0, (a, t) => a + t.amount),
      130,
    );
  });

  test('四人其中一人獨贏，最多三筆', () {
    final transfers = settle({
      'you': 180,
      'ming': -120,
      'keung': -40,
      'mei': -20,
    });
    expect(transfers.length, 3);
    expect(transfers.every((t) => t.toId == 'you'), isTrue);
  });

  test('全部零則無轉帳', () {
    expect(settle({'a': 0, 'b': 0, 'c': 0, 'd': 0}), isEmpty);
  });

  test('合計不為零就擲錯', () {
    expect(() => settle({'a': 1, 'b': 0}), throwsStateError);
  });
}

void sessionTests() {
  // placeholder kept out of main on purpose
}
