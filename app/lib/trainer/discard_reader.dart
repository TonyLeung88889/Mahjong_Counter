import 'mahjong_tile.dart';

/// 單一推算叫糊組合（例如「五萬／八萬（兩面估算）約 36%」或「白（生張單釣／雙碰）約 18%」）。
class WaitProbabilityBucket {
  const WaitProbabilityBucket({
    required this.tiles,
    required this.category,
    required this.percent,
    required this.reason,
  });

  final List<int> tiles;
  final String category; // 例如「兩面估算」、「單釣／雙碰」、「生張番子」
  final int percent;
  final String reason;

  String get title {
    final names = tiles.map(MahjongTile.nameOf).join('／');
    return '$names（$category）';
  }
}

/// 僅基於「公開可見資訊」（該家牌河 + 副露 + 場上所有已見牌 + 玩家手牌）嘅讀牌分析結果。
class OpponentReadingAnalysis {
  const OpponentReadingAnalysis({
    required this.seat,
    required this.playerName,
    required this.suspectedStyle,
    required this.targetSuit,
    required this.clues,
    required this.waitEstimates,
  });

  final int seat;
  final String playerName;
  final String suspectedStyle; // 例如「高機率 索子混一色／清一色」
  final TileSuit? targetSuit;
  final List<String> clues;
  final List<WaitProbabilityBucket> waitEstimates;
}

/// 公開資訊讀牌分析與叫糊機率推算器（絕不偷看對手暗牌）。
/// 透過牌河棄張分佈、副露花色、生張熟張、壁（4 張已見）與筋（Suji）推算對手叫糊方向與機率。
class DiscardReader {
  const DiscardReader._();

  static OpponentReadingAnalysis analyzeOpponent({
    required int seat,
    required String playerName,
    required List<int> discards,
    required List<Meld> melds,
    required List<int> visibleCounts,
  }) {
    final discardBySuit = <TileSuit, int>{
      TileSuit.wan: 0,
      TileSuit.tong: 0,
      TileSuit.suo: 0,
      TileSuit.honor: 0,
    };
    for (final t in discards) {
      final s = MahjongTile.suitOf(t);
      discardBySuit[s] = (discardBySuit[s] ?? 0) + 1;
    }

    final meldSuits = <TileSuit>{
      for (final m in melds)
        if (m.suit != TileSuit.honor) m.suit,
    };
    final meldHasHonor = melds.any((m) => m.suit == TileSuit.honor);
    final pongCount = melds.where((m) => m.type != MeldType.chow).length;
    final chowCount = melds.where((m) => m.type == MeldType.chow).length;

    final clues = <String>[];
    TileSuit? targetSuit;
    var suspectedStyle = '未明朗（正常推進中）';

    // 1. 染手（清一色／混一色）偵測
    if (meldSuits.length == 1) {
      final s = meldSuits.first;
      final sDiscards = discardBySuit[s] ?? 0;
      final otherDiscards = discards.length - sDiscards - (discardBySuit[TileSuit.honor] ?? 0);
      if (otherDiscards >= 2 || melds.length >= 2) {
        targetSuit = s;
        final isFull = !meldHasHonor && (discardBySuit[TileSuit.honor] ?? 0) >= 2;
        suspectedStyle = isFull
            ? '高機率：${MahjongTile.suitLabel(s)}清一色'
            : '高機率：${MahjongTile.suitLabel(s)}混一色';
        clues.add(
          '副露全屬${MahjongTile.suitLabel(s)}${meldHasHonor ? '與番子' : ''}，牌河幾乎無切${MahjongTile.suitLabel(s)}（只切 $sDiscards 張），典型染手信號。',
        );
      }
    } else if (meldSuits.isEmpty && discards.length >= 4) {
      // 未副露但牌河明顯只切另外兩門數牌
      final suits = const [TileSuit.wan, TileSuit.tong, TileSuit.suo];
      TileSuit? rarest;
      var minD = 999;
      for (final s in suits) {
        final c = discardBySuit[s] ?? 0;
        if (c < minD) {
          minD = c;
          rarest = s;
        }
      }
      final otherSuitsDiscards = suits
          .where((s) => s != rarest)
          .fold<int>(0, (sum, s) => sum + (discardBySuit[s] ?? 0));
      if (rarest != null && minD == 0 && otherSuitsDiscards >= 4) {
        targetSuit = rarest;
        suspectedStyle = '疑似染手：${MahjongTile.suitLabel(rarest)}混一色／清一色';
        clues.add(
          '已打 $otherSuitsDiscards 張其他兩門數牌，但一張${MahjongTile.suitLabel(rarest)}都未切，高度警戒${MahjongTile.suitLabel(rarest)}染手。',
        );
      }
    }

    // 2. 對對糊偵測
    if (pongCount >= 2 && chowCount == 0) {
      if (targetSuit == null) {
        suspectedStyle = '高機率：對對糊';
      } else {
        suspectedStyle = '$suspectedStyle（兼防對對糊）';
      }
      clues.add('已有 $pongCount 組碰牌且零上牌，提防對對糊生張雙碰／單釣。');
    }

    // 3. 番子警戒（混一色或未切字牌）
    final liveHonors = <int>[
      for (var t = 27; t < 34; t++)
        if (visibleCounts[t] <= 1 && !discards.contains(t)) t,
    ];
    if (liveHonors.isNotEmpty && (targetSuit != null || pongCount >= 1)) {
      final sample = liveHonors.take(4).map(MahjongTile.nameOf).join('、');
      clues.add('場上仍有生張番子未見（$sample 等），小心對對／混一色單釣或雙碰番子。');
    }

    if (clues.isEmpty) {
      clues.add(
        discards.isEmpty
            ? '暫未有棄牌線索，先觀察頭 3–4 巡切牌順序。'
            : '牌河分佈平均（萬 ${discardBySuit[TileSuit.wan]} / 筒 ${discardBySuit[TileSuit.tong]} / 索 ${discardBySuit[TileSuit.suo]} / 字 ${discardBySuit[TileSuit.honor]}），留意邊張與生張。',
      );
    }

    // 4. 計算各候選牌張風險權重（僅用公開資訊）
    final ownDiscardSet = discards.toSet();
    final tileWeights = List<double>.filled(MahjongTile.totalKinds, 0.0);

    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      final rem = 4 - visibleCounts[t];
      if (rem <= 0) continue; // 絕張唔可能再叫
      if (ownDiscardSet.contains(t)) continue; // 現物（振聽／自己打過）

      final suit = MahjongTile.suitOf(t);
      var w = rem.toDouble();

      // 花色權重（染手時極大提高目標花色權重）
      if (targetSuit != null) {
        if (suit == targetSuit) {
          w *= 6.0;
        } else if (suit == TileSuit.honor && !suspectedStyle.contains('清一色')) {
          w *= 2.8;
        } else {
          w *= 0.15;
        }
      } else if (pongCount >= 2 && chowCount == 0) {
        // 對對糊：剩 2 張以上嘅生張優先
        w *= (rem >= 2 ? 2.4 : 0.6);
      }

      // 筋（Suji）與壁（Kabe）微調（僅對數牌，且非極端清一色時降權）
      if (!MahjongTile.isHonor(t)) {
        final rank = t % 9; // 0..8
        final base = (t ~/ 9) * 9;
        // 筋：若對手打過 4，則 1/7 兩面風險略降；打過 5，則 2/8 略降
        final hasSujiLeft = rank >= 3 && ownDiscardSet.contains(base + rank - 3);
        final hasSujiRight = rank <= 5 && ownDiscardSet.contains(base + rank + 3);
        if ((rank == 0 || rank == 1 || rank == 2) && hasSujiRight) {
          w *= 0.65;
        } else if ((rank == 6 || rank == 7 || rank == 8) && hasSujiLeft) {
          w *= 0.65;
        } else if (hasSujiLeft && hasSujiRight) {
          w *= 0.55;
        }
        // 壁（Kabe）：例如 4 張 7 全部已見，則 8/9 唔可能來自 67/78 順子
        if (rank >= 7 && visibleCounts[base + 6] >= 4) w *= 0.45;
        if (rank <= 1 && visibleCounts[base + 2] >= 4) w *= 0.45;

        // 中張（3..7）通常較容易形成兩面搭子
        if (rank >= 2 && rank <= 6) w *= 1.25;
      }

      tileWeights[t] = w;
    }

    // 5. 聚合為人類易讀嘅機率分組（兩面 1-4 / 2-5 / 3-6 / 4-7 / 5-8 / 6-9 + 生張單釣／雙碰）
    final buckets = <_RawBucket>[];
    final usedInRyanmen = <int>{};

    // 優先組合成對嘅兩面線（例如 五萬／八萬）
    final candidateSuits = targetSuit != null
        ? [targetSuit]
        : const [TileSuit.wan, TileSuit.tong, TileSuit.suo];

    if (!(pongCount >= 2 && chowCount == 0)) {
      for (final s in candidateSuits) {
        final base = switch (s) {
          TileSuit.wan => 0,
          TileSuit.tong => 9,
          TileSuit.suo => 18,
          TileSuit.honor => 27,
          TileSuit.flower => 34,
        };
        // 兩面組合：(1,4), (2,5), (3,6), (4,7), (5,8), (6,9) -> index 0..5 with +3
        final pairs = <(int, int, double)>[];
        for (var r = 0; r <= 5; r++) {
          final a = base + r;
          final b = base + r + 3;
          if (tileWeights[a] > 0 && tileWeights[b] > 0) {
            pairs.add((a, b, tileWeights[a] + tileWeights[b]));
          }
        }
        pairs.sort((x, y) => y.$3.compareTo(x.$3));
        for (final p in pairs.take(3)) {
          if (usedInRyanmen.contains(p.$1) || usedInRyanmen.contains(p.$2)) {
            continue;
          }
          usedInRyanmen.add(p.$1);
          usedInRyanmen.add(p.$2);
          final remA = 4 - visibleCounts[p.$1];
          final remB = 4 - visibleCounts[p.$2];
          buckets.add(_RawBucket(
            tiles: [p.$1, p.$2],
            category: '兩面估算',
            weight: p.$3 * 1.15,
            reason:
                '兩面筋線（剩 $remA＋$remB＝${remA + remB} 張活牌），未見切過相關現物。',
          ));
        }
      }
    }

    // 加入生張番子／單釣／雙碰候選
    final singleCandidates = <int>[
      for (var t = 0; t < MahjongTile.totalKinds; t++)
        if (tileWeights[t] > 0 && !usedInRyanmen.contains(t)) t,
    ]..sort((a, b) => tileWeights[b].compareTo(tileWeights[a]));

    for (final t in singleCandidates.take(3)) {
      final rem = 4 - visibleCounts[t];
      final isHonor = MahjongTile.isHonor(t);
      buckets.add(_RawBucket(
        tiles: [t],
        category: isHonor ? '生張番子／單釣' : '單釣／雙碰估算',
        weight: tileWeights[t],
        reason: isHonor
            ? '生張番子（剩 $rem 張），混一色或對對糊常留作將眼或雙碰。'
            : '剩 $rem 張活牌，提防單釣、嵌張或雙碰。',
      ));
    }

    buckets.sort((a, b) => b.weight.compareTo(a.weight));
    final top = buckets.take(4).toList();
    final totalW = top.fold<double>(0.0, (s, b) => s + b.weight);

    final estimates = <WaitProbabilityBucket>[];
    if (totalW > 0) {
      var remainingPct = 100;
      for (var i = 0; i < top.length; i++) {
        final b = top[i];
        final pct = i == top.length - 1
            ? remainingPct
            : ((b.weight / totalW) * 100).round().clamp(1, remainingPct);
        remainingPct -= pct;
        estimates.add(WaitProbabilityBucket(
          tiles: b.tiles,
          category: b.category,
          percent: pct,
          reason: b.reason,
        ));
      }
    }

    return OpponentReadingAnalysis(
      seat: seat,
      playerName: playerName,
      suspectedStyle: suspectedStyle,
      targetSuit: targetSuit,
      clues: clues,
      waitEstimates: estimates,
    );
  }
}

class _RawBucket {
  const _RawBucket({
    required this.tiles,
    required this.category,
    required this.weight,
    required this.reason,
  });

  final List<int> tiles;
  final String category;
  final double weight;
  final String reason;
}
