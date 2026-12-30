import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/screens/annual_recap_screen.dart';
import 'package:mahjong_counter/stats/annual_recap.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:scoring/scoring.dart';

SessionRecord _rec(
  String id,
  DateTime at,
  Map<String, int> nets, {
  String title = '牌局',
  GameMode mode = GameMode.paoma,
}) {
  return SessionRecord(
    id: id,
    title: title,
    startedAt: at,
    settledAt: at.add(const Duration(hours: 2)),
    mode: mode,
    nets: nets,
    names: const {'me': '我', 'a': '阿明', 'b': '阿強', 'c': '阿花'},
    transfers: pairFlowsFromNets(nets),
  );
}

void main() {
  group('好友按年／按月對戰統計', () {
    test('HeadToHead.byYear 與 byMonth 正確分組計算', () {
      final records = [
        _rec('g1', DateTime(2025, 11, 10, 20), {'me': 100, 'a': -100}),
        _rec('g2', DateTime(2026, 1, 5, 20), {'me': -60, 'a': 60}),
        _rec('g3', DateTime(2026, 1, 18, 20), {'me': -40, 'a': 40}),
        _rec('g4', DateTime(2026, 3, 2, 20), {'me': 30, 'a': -30}),
      ];

      final h = headToHead('me', 'a', records);
      expect(h.games, 4);
      expect(h.net, 30); // 100 - 60 - 40 + 30

      final byYear = h.byYear;
      expect(byYear.map((p) => p.year), [2026, 2025]);
      expect(byYear[0].games, 3);
      expect(byYear[0].net, -70); // 2026 輸俾阿明 70
      expect(byYear[1].games, 1);
      expect(byYear[1].net, 100); // 2025 贏阿明 100

      final byMonth = h.byMonth;
      expect(byMonth.map((p) => p.key), ['2026-03', '2026-01', '2025-11']);
      expect(byMonth[0].net, 30);
      expect(byMonth[1].games, 2);
      expect(byMonth[1].net, -100);
      expect(byMonth[2].net, 100);

      expect(filterByPeriod(records, year: 2026, month: 1).length, 2);
      expect(filterByPeriod(records, year: 2025).length, 1);
    });
  });

  group('年度回顧（AnnualRecap）與元旦觸發', () {
    test('正確計算總贏、總輸、淨輸贏、年度之最與稱號', () {
      final records = [
        _rec('y25', DateTime(2025, 8, 1), {'me': -200, 'a': 200}, title: '去年局'),
        _rec('y26a', DateTime(2026, 2, 1), {'me': 120, 'a': -120}, title: '新年局'),
        _rec('y26b', DateTime(2026, 2, 14), {'me': 80, 'a': -80}, title: '情人節局'),
        _rec('y26c', DateTime(2026, 5, 1), {'me': -50, 'b': 50}, title: '勞動節局'),
        _rec('y26d', DateTime(2026, 9, 10), {'me': 150, 'a': -150}, title: '中秋局'),
        _rec('y26e', DateTime(2026, 12, 20), {'me': 100, 'a': -100}, title: '冬至局'),
      ];

      final recap = buildAnnualRecap('me', records, 2026);
      expect(recap.games, 5);
      expect(recap.wins, 4);
      expect(recap.losses, 1);
      expect(recap.totalWon, 450); // 120 + 80 + 150 + 100
      expect(recap.totalLost, 50);
      expect(recap.net, 400);
      expect(recap.award.title, '雀神降世');
      expect(recap.biggestWin?.session.title, '中秋局');
      expect(recap.biggestLoss?.session.title, '勞動節局');
      expect(recap.bestMonth?.label, '2026年2月');
      expect(recap.worstMonth?.label, '2026年5月');
      expect(recap.topDonor?.name, '阿明');
      expect(recap.topNemesis?.name, '阿強');
    });

    test('元旦觸發窗口只喺 1 月 1 日至 14 日對上一年生效', () {
      expect(
        pendingJan1RecapYear(DateTime(2027, 1, 1, 0, 5), [2026, 2025]),
        2026,
      );
      expect(
        pendingJan1RecapYear(
          DateTime(2027, 1, 1),
          [2026],
          seenYears: {2026},
        ),
        isNull,
      );
      expect(
        pendingJan1RecapYear(DateTime(2026, 12, 22), [2026, 2025]),
        isNull,
      );
      expect(
        pendingJan1RecapYear(DateTime(2027, 1, 15), [2026]),
        isNull,
      );
    });

    testWidgets('AnnualRecapScreen 顯示稱號、總贏、總輸並支援切換年份', (tester) async {
      final records = [
        _rec('y25', DateTime(2025, 11, 1), {'me': -300, 'a': 300}),
        _rec('y26a', DateTime(2026, 3, 1), {'me': 200, 'a': -200}),
        _rec('y26b', DateTime(2026, 6, 1), {'me': -50, 'b': 50}),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: AnnualRecapScreen(
            meId: 'me',
            records: records,
            initialYear: 2026,
            myName: 'Tony',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('2026 年度回顧'), findsOneWidget);
      expect(find.byKey(const Key('recap-award-title')), findsOneWidget);
      expect(find.text('全年總共贏咗'), findsOneWidget);
      expect(find.text('全年總共輸咗'), findsOneWidget);

      await tester.tap(find.byKey(const Key('recap-year-2025')));
      await tester.pumpAndSettle();
      expect(find.text('2025 年度回顧'), findsOneWidget);
    });
  });
}
