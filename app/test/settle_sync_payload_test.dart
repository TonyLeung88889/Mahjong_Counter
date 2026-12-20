import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:mahjong_counter/sync/sync_service.dart';

void main() {
  test('找數上傳：settledAt + 比例分拆金額（整數用 int，小數用 double）', () {
    final nets = {'A': 100, 'B': 50, 'C': -90, 'D': -60};
    final transfers = pairFlowsFromNets(nets);
    final settledAt = DateTime.utc(2026, 10, 24, 8);
    final r = SessionRecord(
      id: 's1',
      title: '找數',
      startedAt: DateTime.utc(2026, 10, 24, 6),
      settledAt: settledAt,
      nets: nets,
      names: {for (final k in nets.keys) k: k},
      transfers: transfers,
    );
    final payload = uploadPayload(r, const {}, live: false);
    expect(payload['live'], isNull);
    expect(payload['settledAt'], settledAt.millisecondsSinceEpoch);

    // JSON round-trip：整數金額要係 int，唔好變 60.0 double（舊 server 會拒）
    final wire = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
    expect(wire['settledAt'], isA<int>());
    final amounts = [
      for (final t in (wire['transfers'] as List).cast<Map<String, dynamic>>())
        t['amount']
    ];
    expect(amounts, everyElement(isA<int>()));
    expect(amounts, containsAll([60, 30, 40, 20]));
  });

  test('除唔盡金額 JSON 保留 2 位小數', () {
    final nets = {'A': 100, 'B': 50, 'C': -100, 'D': -50};
    final r = SessionRecord(
      id: 's2',
      title: '小數',
      startedAt: DateTime.utc(2026, 10, 24),
      settledAt: DateTime.utc(2026, 10, 24, 1),
      nets: nets,
      names: {for (final k in nets.keys) k: k},
      transfers: pairFlowsFromNets(nets),
    );
    final wire =
        jsonDecode(jsonEncode(uploadPayload(r, const {}))) as Map<String, dynamic>;
    final amounts = {
      for (final t in (wire['transfers'] as List).cast<Map<String, dynamic>>())
        '${t['from']}→${t['to']}': t['amount']
    };
    expect(amounts['C→A'], 66.67);
    expect(amounts['C→B'], 33.33);
  });
}
