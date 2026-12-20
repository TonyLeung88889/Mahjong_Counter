import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/screens/ledger_screen.dart';
import 'package:mahjong_counter/stats/session_stats.dart';

void main() {
  test('buildLedgerRowsFromRecords 合併雲端已找數牌局，兩邊帳號金額大小相同正負相反', () {
    final shared = SessionRecord(
      id: 's1',
      title: '共同局',
      groupId: 'g1',
      groupName: '重測圈',
      startedAt: DateTime(2026, 12, 13),
      settledAt: DateTime(2026, 12, 13, 1),
      nets: const {'uA': 12, 'uB': -12},
      names: const {'uA': '@1234', 'uB': 'claude_test_mj'},
      transfers: const [TransferRecord(fromId: 'uB', toId: 'uA', amount: 12)],
      remote: true,
    );

    final rowsA = buildLedgerRowsFromRecords(
      myId: 'uA',
      records: [shared],
    );
    final rowsB = buildLedgerRowsFromRecords(
      myId: 'uB',
      records: [shared],
    );

    expect(rowsA, hasLength(2));
    expect(rowsB, hasLength(2));
    expect(rowsA.firstWhere((r) => r.groupId == '').netFromMyView, 12);
    expect(rowsB.firstWhere((r) => r.groupId == '').netFromMyView, -12);
    expect(rowsA.firstWhere((r) => r.groupId == 'g1').groupLabel, '重測圈');
    expect(rowsB.firstWhere((r) => r.groupId == 'g1').netFromMyView, -12);
  });
}
