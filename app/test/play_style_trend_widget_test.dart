import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/stats/play_style.dart';
import 'package:mahjong_counter/widgets/play_style_card.dart';

PlayStyleStats emptyStats() => PlayStyleStats(
      games: 0,
      firsts: 0,
      seconds: 0,
      wins: 0,
      losses: 0,
      evens: 0,
      net: 0,
      winSum: 0,
      lossSum: 0,
      hu: 0,
      zimo: 0,
      chong: 0,
      handCount: 0,
      dealerHands: 0,
      dealerWins: 0,
      recentPlacements: const [],
    );

PlayStyleStats withPlacements() => PlayStyleStats(
      games: 5,
      firsts: 2,
      seconds: 1,
      wins: 3,
      losses: 2,
      evens: 0,
      net: 10,
      winSum: 40,
      lossSum: -30,
      hu: 2,
      zimo: 1,
      chong: 1,
      handCount: 12,
      dealerHands: 3,
      dealerWins: 1,
      recentPlacements: const [1, 3, 2, 4, 1],
    );

void main() {
  testWidgets('空戰績都顯示最近走势圖框同 1位～4位', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlayStyleCard(stats: emptyStats()),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('play-style-trend')), findsOneWidget);
    expect(find.textContaining('最近走势'), findsOneWidget);
    expect(find.text('1位'), findsOneWidget);
    expect(find.text('4位'), findsOneWidget);
    final box = tester.renderObject<RenderBox>(
      find.byKey(const Key('play-style-trend')),
    );
    expect(box.size.height, greaterThanOrEqualTo(190));
  });

  testWidgets('有名次時折線圖在攻防棒之上且夠高', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlayStyleCard(stats: withPlacements()),
          ),
        ),
      ),
    );
    final trend = tester.getTopLeft(find.byKey(const Key('play-style-trend')));
    final bars = tester.getTopLeft(find.byKey(const Key('play-style-bars')));
    expect(trend.dy, lessThan(bars.dy),
        reason: '最近走势折線必須在攻防棒之上，先唔會被紅綠棒搶眼');
    final box = tester.renderObject<RenderBox>(
      find.byKey(const Key('play-style-trend')),
    );
    expect(box.size.height, greaterThanOrEqualTo(190));
    expect(find.text('1位'), findsOneWidget);
    expect(find.text('2位'), findsOneWidget);
    expect(find.text('3位'), findsOneWidget);
    expect(find.text('4位'), findsOneWidget);
    // 唔應該再見到舊嘅「一位」標籤（已改 1位 雀魂風）
    expect(find.text('一位'), findsNothing);
  });

  test('parseRecentPlacements 由 API JSON 讀最多 5 個', () {
    expect(parseRecentPlacements([1, 2, 3, 4, 1, 2]), [1, 2, 3, 4, 1]);
    expect(parseRecentPlacements(null), isEmpty);
    expect(parseRecentPlacements(['2', 0, 5]), [2, 4]);
  });
}
