import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/stats/play_style.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:scoring/scoring.dart';

SessionRecord rec(
  String id,
  DateTime at,
  Map<String, int> nets, {
  GameMode? mode,
  Map<String, PlayerCounts>? counts,
  int handCount = 0,
}) =>
    SessionRecord(
      id: id,
      title: '局$id',
      startedAt: at,
      nets: nets,
      names: {for (final k in nets.keys) k: k},
      mode: mode,
      counts: counts ?? const {},
      handCount: handCount,
    );

void main() {
  group('placementOf', () {
    test('淨額最高一位；同分同名次', () {
      expect(placementOf('a', {'a': 100, 'b': 50, 'c': -50, 'd': -100}), 1);
      expect(placementOf('b', {'a': 100, 'b': 50, 'c': -50, 'd': -100}), 2);
      expect(placementOf('c', {'a': 100, 'b': 50, 'c': -50, 'd': -100}), 3);
      // 同分：兩個第一，下一位係第三
      expect(placementOf('a', {'a': 10, 'b': 10, 'c': 0, 'd': -20}), 1);
      expect(placementOf('b', {'a': 10, 'b': 10, 'c': 0, 'd': -20}), 1);
      expect(placementOf('c', {'a': 10, 'b': 10, 'c': 0, 'd': -20}), 3);
    });
  });

  group('playStyleOf', () {
    final records = [
      rec(
        '1',
        DateTime(2026, 1, 1),
        {'me': 80, 'a': 20, 'b': -40, 'c': -60},
        mode: GameMode.hongKong,
        counts: {
          // ScoreEngine 記自摸時 hu 與 zimo 同時 +1（共 3 糊，其中 2 次自摸）
          'me': const PlayerCounts(
            hu: 3,
            zimo: 2,
            chong: 1,
            dealerHands: 4,
            dealerWins: 2,
          ),
        },
        handCount: 10,
      ),
      rec(
        '2',
        DateTime(2026, 1, 2),
        {'me': -30, 'a': 10, 'b': 10, 'c': 10},
        mode: GameMode.hongKong,
        counts: {
          'me': const PlayerCounts(hu: 1, zimo: 1, chong: 2, dealerHands: 2, dealerWins: 0),
        },
        handCount: 8,
      ),
      rec(
        '3',
        DateTime(2026, 1, 3),
        {'me': 50, 'a': -10, 'b': -20, 'c': -20},
        mode: GameMode.paoma,
        counts: {
          'me': const PlayerCounts(hu: 2, zimo: 0, chong: 0, dealerHands: 3, dealerWins: 1),
        },
        handCount: 6,
      ),
    ];

    test('全部模式：名次率、勝率、賺蝕、平均、自摸出銃連莊', () {
      final s = playStyleOf('me', records);
      expect(s.games, 3);
      expect(s.firsts, 2); // 1 同 3
      expect(s.seconds, 0);
      expect(s.wins, 2);
      expect(s.losses, 1);
      expect(s.net, 100);
      expect(s.firstRate, closeTo(2 / 3, 1e-9));
      expect(s.winRate, closeTo(2 / 3, 1e-9));
      expect(s.avgWin, 65); // (80+50)/2
      expect(s.avgLoss, -30);
      expect(s.zimoRate, closeTo(3 / 6, 1e-9)); // zimo 3 / hu 6（hu 已含自摸）
      expect(s.chongRate, closeTo(3 / 24, 1e-9));
      expect(s.dealerContinueRate, closeTo(3 / 9, 1e-9));
      expect(s.recentPlacements.length, 3);
      // 新→舊：場3一位、場2四位（-30 最低）、場1一位
      expect(s.recentPlacements, [1, 4, 1]);
      expect(s.styleLabel, isNot(equals('未有戰績')));
    });

    test('清章／跑馬仔分開計', () {
      final hk = playStyleOf('me', filterByMode(records, ModeFilter.hongKong));
      final pm = playStyleOf('me', filterByMode(records, ModeFilter.paoma));
      expect(ModeFilter.hongKong.label, '清章');
      expect(ModeFilter.paoma.label, '跑馬仔');
      expect(hk.games, 2);
      expect(hk.net, 50);
      expect(pm.games, 1);
      expect(pm.net, 50);
      expect(pm.firsts, 1);
    });

    test('冇牌局', () {
      final s = playStyleOf('me', const []);
      expect(s.games, 0);
      expect(s.styleLabel, '未有戰績');
      expect(s.attack, 0);
      expect(s.defense, 0);
      expect(s.firstRate, 0);
      expect(s.winRate, 0);
      expect(s.net, 0);
      expect(s.zimoRate, isNull);
      expect(s.chongRate, isNull);
      expect(s.recentPlacements, isEmpty);
    });

    test('最近走势最多五場', () {
      final many = [
        for (var i = 0; i < 8; i++)
          rec(
            'g$i',
            DateTime(2026, 1, i + 1),
            {'me': 100 - i * 10, 'a': i * 5, 'b': -20, 'c': -30},
            mode: GameMode.hongKong,
          ),
      ];
      final s = playStyleOf('me', many);
      expect(s.games, 8);
      expect(s.recentPlacements, hasLength(5));
      // 新→舊：最新五場（1/8 … 1/4）
      expect(s.recentPlacements.first, placementOf('me', many.last.nets));
    });
  });

  group('reconstructDealerStats', () {
    test('莊家贏就連莊；唔贏就轉下家', () {
      // seats: E S W N
      final r = reconstructDealerStats(
        seatIds: const ['e', 's', 'w', 'n'],
        hands: const [
          ['e'], // 莊 e 贏 → 連莊
          ['s'], // 莊 e 輸 → 轉 s
          ['s'], // 莊 s 贏 → 連莊
          [], // 流局 → 轉 w
          ['n'], // 莊 w 輸 → 轉 n（呢鋪之後先到 n，唔計入）
        ],
      );
      expect(r.dealerHands['e'], 2);
      expect(r.dealerWins['e'], 1);
      expect(r.dealerHands['s'], 2);
      expect(r.dealerWins['s'], 1);
      expect(r.dealerHands['w'], 1);
      expect(r.dealerWins['w'] ?? 0, 0);
      expect(r.dealerHands['n'], isNull);
    });
  });
}
