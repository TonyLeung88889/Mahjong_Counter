/// 德州撲克 52 張撲克牌模型、7 選 5 牌力評估、牌面濕度與聽牌分析。
class PokerCard {
  /// 牌面編碼 0..51：rank = id % 13 (0=2 .. 12=A)，suit = id ~/ 13 (0=♠,1=♥,2=♦,3=♣)
  static const List<String> rankChars = [
    '2', '3', '4', '5', '6', '7', '8', '9', 'T', 'J', 'Q', 'K', 'A',
  ];
  static const List<String> suitSymbols = ['♠', '♥', '♦', '♣'];
  static const List<String> suitChars = ['s', 'h', 'd', 'c'];

  static int rankOf(int id) => id % 13;
  static int suitOf(int id) => id ~/ 13;
  static bool isRed(int id) {
    final s = suitOf(id);
    return s == 1 || s == 2; // ♥ ♦
  }

  static int make(int rank, int suit) => suit * 13 + rank;

  static String rankLabel(int id) => rankChars[rankOf(id)];
  static String suitSymbol(int id) => suitSymbols[suitOf(id)];
  static String label(int id) => '${rankChars[rankOf(id)]}${suitSymbols[suitOf(id)]}';
  static String ascii(int id) => '${rankChars[rankOf(id)]}${suitChars[suitOf(id)]}';

  static List<int> fullDeck() => List<int>.generate(52, (i) => i);

  /// 兩張起手牌轉成 169 格標準類別（例如 'AA'、'AKs'、'QJo'）。
  static String handClassOf(int c1, int c2) {
    final r1 = rankOf(c1);
    final r2 = rankOf(c2);
    final s1 = suitOf(c1);
    final s2 = suitOf(c2);
    final hi = r1 >= r2 ? r1 : r2;
    final lo = r1 >= r2 ? r2 : r1;
    if (hi == lo) return '${rankChars[hi]}${rankChars[lo]}';
    return '${rankChars[hi]}${rankChars[lo]}${s1 == s2 ? 's' : 'o'}';
  }
}

enum HandRankCategory {
  highCard('高牌', 0),
  onePair('一對', 1),
  twoPair('兩對', 2),
  threeOfAKind('三條', 3),
  straight('順子', 4),
  flush('同花', 5),
  fullHouse('葫蘆', 6),
  fourOfAKind('四條', 7),
  straightFlush('同花順', 8);

  const HandRankCategory(this.label, this.rankValue);
  final String label;
  final int rankValue;
}

class EvaluatedHand implements Comparable<EvaluatedHand> {
  const EvaluatedHand({
    required this.category,
    required this.score,
    required this.detailLabel,
  });

  final HandRankCategory category;
  final int score;
  final String detailLabel;

  @override
  int compareTo(EvaluatedHand other) => score.compareTo(other.score);
}

class PokerHandEvaluator {
  /// 評估 5–7 張牌嘅最佳 5 張牌力（如少於 5 張，則按現有牌估計牌力）。
  static EvaluatedHand evaluate(List<int> cards) {
    if (cards.isEmpty) {
      return const EvaluatedHand(
        category: HandRankCategory.highCard,
        score: 0,
        detailLabel: '未發牌',
      );
    }
    if (cards.length < 5) {
      return _evaluatePartial(cards);
    }

    final rankCounts = List<int>.filled(13, 0);
    final suitBuckets = List.generate(4, (_) => <int>[]);
    for (final c in cards) {
      final r = PokerCard.rankOf(c);
      final s = PokerCard.suitOf(c);
      rankCounts[r]++;
      suitBuckets[s].add(r);
    }

    // 1. 檢查同花 & 同花順
    int? flushSuit;
    for (var s = 0; s < 4; s++) {
      if (suitBuckets[s].length >= 5) {
        flushSuit = s;
        break;
      }
    }
    if (flushSuit != null) {
      final suitedRanks = suitBuckets[flushSuit]..sort((a, b) => b.compareTo(a));
      final sfHigh = _highestStraight(suitedRanks.toSet());
      if (sfHigh != null) {
        final isRoyal = sfHigh == 12;
        return EvaluatedHand(
          category: HandRankCategory.straightFlush,
          score: _pack(HandRankCategory.straightFlush.rankValue, [sfHigh]),
          detailLabel: isRoyal
              ? '皇家同花順'
              : '同花順（${PokerCard.rankChars[sfHigh]}高）',
        );
      }
    }

    // 分組：四條、三條、對子、單張（由高到低）
    final quads = <int>[];
    final trips = <int>[];
    final pairs = <int>[];
    final singles = <int>[];
    for (var r = 12; r >= 0; r--) {
      switch (rankCounts[r]) {
        case 4:
          quads.add(r);
        case 3:
          trips.add(r);
        case 2:
          pairs.add(r);
        case 1:
          singles.add(r);
      }
    }

    // 2. 四條
    if (quads.isNotEmpty) {
      final q = quads.first;
      int kicker = 0;
      for (var r = 12; r >= 0; r--) {
        if (r != q && rankCounts[r] > 0) {
          kicker = r;
          break;
        }
      }
      return EvaluatedHand(
        category: HandRankCategory.fourOfAKind,
        score: _pack(HandRankCategory.fourOfAKind.rankValue, [q, kicker]),
        detailLabel: '四條 ${PokerCard.rankChars[q]}',
      );
    }

    // 3. 葫蘆
    if (trips.isNotEmpty && (trips.length >= 2 || pairs.isNotEmpty)) {
      final t = trips.first;
      final p = trips.length >= 2 ? trips[1] : pairs.first;
      return EvaluatedHand(
        category: HandRankCategory.fullHouse,
        score: _pack(HandRankCategory.fullHouse.rankValue, [t, p]),
        detailLabel:
            '葫蘆 ${PokerCard.rankChars[t]}滿${PokerCard.rankChars[p]}',
      );
    }

    // 4. 同花
    if (flushSuit != null) {
      final top5 = (suitBuckets[flushSuit]..sort((a, b) => b.compareTo(a)))
          .take(5)
          .toList();
      return EvaluatedHand(
        category: HandRankCategory.flush,
        score: _pack(HandRankCategory.flush.rankValue, top5),
        detailLabel: '同花（${PokerCard.rankChars[top5.first]}高）',
      );
    }

    // 5. 順子
    final uniqueRanks = <int>{
      for (var r = 0; r < 13; r++)
        if (rankCounts[r] > 0) r,
    };
    final straightHigh = _highestStraight(uniqueRanks);
    if (straightHigh != null) {
      return EvaluatedHand(
        category: HandRankCategory.straight,
        score: _pack(HandRankCategory.straight.rankValue, [straightHigh]),
        detailLabel: '順子（${PokerCard.rankChars[straightHigh]}高）',
      );
    }

    // 6. 三條
    if (trips.isNotEmpty) {
      final t = trips.first;
      final kickers = <int>[
        for (var r = 12; r >= 0; r--)
          if (r != t && rankCounts[r] > 0) r,
      ].take(2).toList();
      return EvaluatedHand(
        category: HandRankCategory.threeOfAKind,
        score: _pack(HandRankCategory.threeOfAKind.rankValue, [t, ...kickers]),
        detailLabel: '三條 ${PokerCard.rankChars[t]}',
      );
    }

    // 7. 兩對
    if (pairs.length >= 2) {
      final p1 = pairs[0];
      final p2 = pairs[1];
      int kicker = 0;
      for (var r = 12; r >= 0; r--) {
        if (r != p1 && r != p2 && rankCounts[r] > 0) {
          kicker = r;
          break;
        }
      }
      return EvaluatedHand(
        category: HandRankCategory.twoPair,
        score: _pack(HandRankCategory.twoPair.rankValue, [p1, p2, kicker]),
        detailLabel:
            '兩對 ${PokerCard.rankChars[p1]}＆${PokerCard.rankChars[p2]}',
      );
    }

    // 8. 一對
    if (pairs.length == 1) {
      final p = pairs.first;
      final kickers = singles.take(3).toList();
      return EvaluatedHand(
        category: HandRankCategory.onePair,
        score: _pack(HandRankCategory.onePair.rankValue, [p, ...kickers]),
        detailLabel: '一對 ${PokerCard.rankChars[p]}',
      );
    }

    // 9. 高牌
    final top5 = singles.take(5).toList();
    return EvaluatedHand(
      category: HandRankCategory.highCard,
      score: _pack(HandRankCategory.highCard.rankValue, top5),
      detailLabel: '${PokerCard.rankChars[top5.first]} 高牌',
    );
  }

  static EvaluatedHand _evaluatePartial(List<int> cards) {
    final ranks = cards.map(PokerCard.rankOf).toList()
      ..sort((a, b) => b.compareTo(a));
    if (ranks.length == 2 && ranks[0] == ranks[1]) {
      return EvaluatedHand(
        category: HandRankCategory.onePair,
        score: _pack(HandRankCategory.onePair.rankValue, [ranks[0]]),
        detailLabel: '口袋對 ${PokerCard.rankChars[ranks[0]]}${PokerCard.rankChars[ranks[0]]}',
      );
    }
    return EvaluatedHand(
      category: HandRankCategory.highCard,
      score: _pack(HandRankCategory.highCard.rankValue, ranks),
      detailLabel: '${PokerCard.rankChars[ranks.first]} 高牌',
    );
  }

  static int? _highestStraight(Set<int> ranks) {
    for (var high = 12; high >= 4; high--) {
      if (ranks.contains(high) &&
          ranks.contains(high - 1) &&
          ranks.contains(high - 2) &&
          ranks.contains(high - 3) &&
          ranks.contains(high - 4)) {
        return high;
      }
    }
    // A-2-3-4-5 輪子順
    if (ranks.contains(12) &&
        ranks.contains(0) &&
        ranks.contains(1) &&
        ranks.contains(2) &&
        ranks.contains(3)) {
      return 3; // 5 高順
    }
    return null;
  }

  static int _pack(int cat, List<int> tiebreakers) {
    var score = cat;
    for (var i = 0; i < 5; i++) {
      final v = i < tiebreakers.length ? tiebreakers[i] : 0;
      score = (score << 4) | (v & 0xF);
    }
    return score;
  }

  /// 描述玩家相對於公共牌嘅牌力語意（例如「頂對頂踢腳」、「超對」、「中對」）。
  static String relativeStrengthLabel(List<int> hole, List<int> board) {
    if (hole.length < 2) return '';
    if (board.isEmpty) {
      final cls = PokerCard.handClassOf(hole[0], hole[1]);
      if (PokerCard.rankOf(hole[0]) == PokerCard.rankOf(hole[1])) {
        final r = PokerCard.rankOf(hole[0]);
        if (r >= 9) return '大口袋對 $cls';
        if (r >= 5) return '中口袋對 $cls';
        return '小口袋對 $cls';
      }
      return '起手牌 $cls';
    }
    final eval = evaluate([...hole, ...board]);
    if (eval.category.rankValue >= HandRankCategory.twoPair.rankValue) {
      return eval.detailLabel;
    }
    if (eval.category == HandRankCategory.onePair) {
      final boardRanks = board.map(PokerCard.rankOf).toList()
        ..sort((a, b) => b.compareTo(a));
      final h1 = PokerCard.rankOf(hole[0]);
      final h2 = PokerCard.rankOf(hole[1]);
      if (h1 == h2) {
        if (h1 > boardRanks.first) return '超對 ${PokerCard.rankChars[h1]}${PokerCard.rankChars[h1]}';
        if (h1 > boardRanks.last) return '口袋中對';
        return '口袋底對';
      }
      if (h1 == boardRanks.first || h2 == boardRanks.first) {
        final kicker = h1 == boardRanks.first ? h2 : h1;
        return kicker >= 10 ? '頂對強踢腳' : '頂對';
      }
      if (boardRanks.length >= 2 &&
          (h1 == boardRanks[1] || h2 == boardRanks[1])) {
        return '中對';
      }
      return '底對／公共對';
    }
    return eval.detailLabel;
  }
}

class BoardTexture {
  const BoardTexture({
    required this.isPaired,
    required this.isMonotone,
    required this.isTwoTone,
    required this.isConnected,
    required this.wetnessScore,
    required this.summary,
  });

  final bool isPaired;
  final bool isMonotone;
  final bool isTwoTone;
  final bool isConnected;
  /// 0.0 (極乾燥) .. 1.0 (極濕潤)
  final double wetnessScore;
  final String summary;

  static BoardTexture analyze(List<int> board) {
    if (board.isEmpty) {
      return const BoardTexture(
        isPaired: false,
        isMonotone: false,
        isTwoTone: false,
        isConnected: false,
        wetnessScore: 0.0,
        summary: '翻牌前（位置與範圍優勢主導）',
      );
    }
    final suitCounts = List<int>.filled(4, 0);
    final rankCounts = List<int>.filled(13, 0);
    for (final c in board) {
      suitCounts[PokerCard.suitOf(c)]++;
      rankCounts[PokerCard.rankOf(c)]++;
    }
    final maxSuit = suitCounts.reduce((a, b) => a > b ? a : b);
    final isPaired = rankCounts.any((c) => c >= 2);
    final isMonotone = maxSuit >= 3;
    final isTwoTone = maxSuit == 2;

    final sortedUnique = <int>[
      for (var r = 0; r < 13; r++)
        if (rankCounts[r] > 0) r,
    ];
    var connectedPairs = 0;
    for (var i = 1; i < sortedUnique.length; i++) {
      if (sortedUnique[i] - sortedUnique[i - 1] <= 2) connectedPairs++;
    }
    final isConnected = connectedPairs >= 2;

    var wet = 0.2;
    if (isMonotone) wet += 0.45;
    if (isTwoTone) wet += 0.22;
    if (isConnected) wet += 0.30;
    if (isPaired) wet -= 0.12;
    wet = wet.clamp(0.05, 1.0);

    final tags = <String>[];
    if (isMonotone) {
      tags.add('單色濕牌面');
    } else if (isTwoTone) {
      tags.add('兩色有同花聽牌');
    } else {
      tags.add('彩虹面');
    }
    if (isConnected) tags.add('連張順面');
    if (isPaired) tags.add('公對面');
    final level = wet >= 0.65
        ? '極濕潤'
        : (wet >= 0.4 ? '中等濕潤' : '乾燥牌面');

    return BoardTexture(
      isPaired: isPaired,
      isMonotone: isMonotone,
      isTwoTone: isTwoTone,
      isConnected: isConnected,
      wetnessScore: wet,
      summary: '$level（${tags.join('・')}）',
    );
  }
}

class DrawProfile {
  const DrawProfile({
    required this.hasFlushDraw,
    required this.hasNutFlushDraw,
    required this.hasOesd,
    required this.hasGutshot,
    required this.outs,
    required this.label,
  });

  final bool hasFlushDraw;
  final bool hasNutFlushDraw;
  final bool hasOesd;
  final bool hasGutshot;
  final int outs;
  final String label;

  bool get hasStrongDraw => hasFlushDraw || hasOesd;
  bool get hasAnyDraw => hasFlushDraw || hasOesd || hasGutshot;

  static DrawProfile analyze(List<int> hole, List<int> board) {
    if (hole.length < 2 || board.length < 3 || board.length >= 5) {
      return const DrawProfile(
        hasFlushDraw: false,
        hasNutFlushDraw: false,
        hasOesd: false,
        hasGutshot: false,
        outs: 0,
        label: '',
      );
    }
    final all = [...hole, ...board];
    final suitCounts = List<int>.filled(4, 0);
    for (final c in all) {
      suitCounts[PokerCard.suitOf(c)]++;
    }
    var hasFd = false;
    var hasNutFd = false;
    for (var s = 0; s < 4; s++) {
      if (suitCounts[s] == 4 &&
          hole.any((c) => PokerCard.suitOf(c) == s)) {
        hasFd = true;
        if (hole.any((c) => PokerCard.suitOf(c) == s && PokerCard.rankOf(c) == 12)) {
          hasNutFd = true;
        }
      }
    }

    // 順子聽牌檢查（枚舉餘下 rank 睇有幾多個 rank 可湊成順子）
    final curRanks = all.map(PokerCard.rankOf).toSet();
    final alreadyStraight =
        PokerHandEvaluator.evaluate(all).category.rankValue >=
            HandRankCategory.straight.rankValue;
    var straightOutsRanks = 0;
    if (!alreadyStraight) {
      for (var r = 0; r < 13; r++) {
        if (curRanks.contains(r)) continue;
        final test = {...curRanks, r};
        if (_hasStraight(test)) straightOutsRanks++;
      }
    }
    final hasOesd = straightOutsRanks >= 2;
    final hasGutshot = straightOutsRanks == 1;

    var outs = 0;
    if (hasFd) outs += 9;
    if (hasOesd) outs += 8;
    if (hasGutshot) outs += 4;
    if (hasFd && (hasOesd || hasGutshot)) outs -= 2; // 扣除重疊

    final parts = <String>[];
    if (hasNutFd) {
      parts.add('堅果同花聽牌');
    } else if (hasFd) {
      parts.add('同花聽牌');
    }
    if (hasOesd) {
      parts.add('兩頭順聽牌');
    } else if (hasGutshot) {
      parts.add('卡順聽牌');
    }

    return DrawProfile(
      hasFlushDraw: hasFd,
      hasNutFlushDraw: hasNutFd,
      hasOesd: hasOesd,
      hasGutshot: hasGutshot,
      outs: outs,
      label: parts.join('＋'),
    );
  }

  static bool _hasStraight(Set<int> ranks) {
    for (var high = 12; high >= 4; high--) {
      if (ranks.contains(high) &&
          ranks.contains(high - 1) &&
          ranks.contains(high - 2) &&
          ranks.contains(high - 3) &&
          ranks.contains(high - 4)) {
        return true;
      }
    }
    return ranks.contains(12) &&
        ranks.contains(0) &&
        ranks.contains(1) &&
        ranks.contains(2) &&
        ranks.contains(3);
  }
}
