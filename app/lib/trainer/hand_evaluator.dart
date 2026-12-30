import 'mahjong_tile.dart';

/// 叫糊形狀分類（用於復盤講解「點解咁叫」與轉張原則）。
enum WaitShape {
  ryanmen, // 兩面（例如 45 聽 3/6）
  shanpon, // 雙碰（兩對聽刻）
  kanchan, // 嵌張（例如 46 聽 5）
  penchan, // 邊張（例如 12 聽 3、89 聽 7）
  tanki, // 單釣（聽將眼）
  special, // 特殊牌型（如十三么）
}

extension WaitShapeLabel on WaitShape {
  String get label => switch (this) {
        WaitShape.ryanmen => '兩面',
        WaitShape.shanpon => '雙碰',
        WaitShape.kanchan => '嵌張',
        WaitShape.penchan => '邊張',
        WaitShape.tanki => '單釣',
        WaitShape.special => '特殊',
      };

  /// 聽牌形質量評分（兩面最易食糊，單釣／邊張／嵌張次之）。
  int get qualityScore => switch (this) {
        WaitShape.ryanmen => 5,
        WaitShape.shanpon => 3,
        WaitShape.kanchan => 2,
        WaitShape.penchan => 2,
        WaitShape.tanki => 1,
        WaitShape.special => 4,
      };
}

class WaitInfo {
  const WaitInfo({
    required this.tile,
    required this.shape,
    required this.faan,
    required this.yakuNames,
  });

  final int tile;
  final WaitShape shape;
  final int faan;
  final List<String> yakuNames;
}

class HkHandScore {
  const HkHandScore({
    required this.faan,
    required this.yakuNames,
  });

  final int faan;
  final List<String> yakuNames;
}

/// 一組標準胡牌拆解（眼 + 暗面子）。
class _Decomp {
  const _Decomp({
    required this.pair,
    required this.triplets,
    required this.sequences,
  });

  final int pair;
  final List<int> triplets; // 刻子的牌種
  final List<int> sequences; // 順子的最小牌種（例如 345 記為 3）
}

/// 港麻（清章）胡牌、叫糊、向聽數與番數計算器。
class HandEvaluator {
  const HandEvaluator._();

  static const List<int> _thirteenOrphans = [
    0, 8, // 1m, 9m
    9, 17, // 1p, 9p
    18, 26, // 1s, 9s
    27, 28, 29, 30, 31, 32, 33, // 東南西北中發白
  ];

  /// 檢查十三么（須全門清）。
  static bool isThirteenOrphans(List<int> counts, int openMelds) {
    if (openMelds != 0) return false;
    var hasPair = false;
    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      final c = counts[t];
      if (_thirteenOrphans.contains(t)) {
        if (c == 0 || c > 2) return false;
        if (c == 2) {
          if (hasPair) return false;
          hasPair = true;
        }
      } else {
        if (c != 0) return false;
      }
    }
    return hasPair;
  }

  /// 檢查標準 4 面子 + 1 眼（或十三么）是否可胡。
  static bool isWinningHand(List<int> counts, int openMelds) {
    if (isThirteenOrphans(counts, openMelds)) return true;
    final needSets = 4 - openMelds;
    final work = List<int>.from(counts);
    for (var p = 0; p < MahjongTile.totalKinds; p++) {
      if (work[p] >= 2) {
        work[p] -= 2;
        if (_canFormSets(work, 0, needSets)) return true;
        work[p] += 2;
      }
    }
    return false;
  }

  static bool _canFormSets(List<int> counts, int start, int needSets) {
    if (needSets == 0) {
      for (var i = start; i < MahjongTile.totalKinds; i++) {
        if (counts[i] != 0) return false;
      }
      return true;
    }
    var i = start;
    while (i < MahjongTile.totalKinds && counts[i] == 0) {
      i++;
    }
    if (i >= MahjongTile.totalKinds) return false;

    // 嘗試刻子
    if (counts[i] >= 3) {
      counts[i] -= 3;
      if (_canFormSets(counts, i, needSets - 1)) {
        counts[i] += 3;
        return true;
      }
      counts[i] += 3;
    }
    // 嘗試順子（僅限數牌 1..7）
    if (i < 27 && (i % 9) <= 6 && counts[i + 1] > 0 && counts[i + 2] > 0) {
      counts[i]--;
      counts[i + 1]--;
      counts[i + 2]--;
      if (_canFormSets(counts, i, needSets - 1)) {
        counts[i]++;
        counts[i + 1]++;
        counts[i + 2]++;
        return true;
      }
      counts[i]++;
      counts[i + 1]++;
      counts[i + 2]++;
    }
    return false;
  }

  /// 找出所有標準胡牌拆解（用於精準判斷聽牌形狀與最高番數）。
  static List<_Decomp> _allDecompositions(List<int> counts, int openMelds) {
    final results = <_Decomp>[];
    final needSets = 4 - openMelds;
    final work = List<int>.from(counts);
    for (var p = 0; p < MahjongTile.totalKinds; p++) {
      if (work[p] >= 2) {
        work[p] -= 2;
        _collectSets(work, 0, needSets, p, <int>[], <int>[], results);
        work[p] += 2;
      }
    }
    return results;
  }

  static void _collectSets(
    List<int> counts,
    int start,
    int needSets,
    int pair,
    List<int> triplets,
    List<int> sequences,
    List<_Decomp> out,
  ) {
    if (out.length >= 16) return;
    if (needSets == 0) {
      for (var i = start; i < MahjongTile.totalKinds; i++) {
        if (counts[i] != 0) return;
      }
      out.add(_Decomp(
        pair: pair,
        triplets: List<int>.from(triplets),
        sequences: List<int>.from(sequences),
      ));
      return;
    }
    var i = start;
    while (i < MahjongTile.totalKinds && counts[i] == 0) {
      i++;
    }
    if (i >= MahjongTile.totalKinds) return;

    if (counts[i] >= 3) {
      counts[i] -= 3;
      triplets.add(i);
      _collectSets(counts, i, needSets - 1, pair, triplets, sequences, out);
      triplets.removeLast();
      counts[i] += 3;
    }
    if (i < 27 && (i % 9) <= 6 && counts[i + 1] > 0 && counts[i + 2] > 0) {
      counts[i]--;
      counts[i + 1]--;
      counts[i + 2]--;
      sequences.add(i);
      _collectSets(counts, i, needSets - 1, pair, triplets, sequences, out);
      sequences.removeLast();
      counts[i]++;
      counts[i + 1]++;
      counts[i + 2]++;
    }
  }

  /// 港麻（清章）番數計算。
  static HkHandScore evaluateHkFaan({
    required List<int> closedCounts,
    required List<Meld> melds,
    required int winTile,
    required bool selfDraw,
    required int seatWind, // 0=東, 1=南, 2=西, 3=北
    int roundWind = 0,
    bool kongDraw = false,
    bool countMenQing = true,
    bool useFlowers = false,
    List<int> flowers = const [],
  }) {
    if (isThirteenOrphans(closedCounts, melds.length)) {
      return const HkHandScore(faan: 13, yakuNames: ['十三么']);
    }
    final decomps = _allDecompositions(closedCounts, melds.length);
    if (decomps.isEmpty) {
      return const HkHandScore(faan: 0, yakuNames: []);
    }

    // 收集全副牌（暗牌 + 副露）以判花色與字牌
    final allCounts = List<int>.from(closedCounts);
    for (final m in melds) {
      for (final t in m.tiles) {
        allCounts[t]++;
      }
    }
    final suitsUsed = <TileSuit>{};
    var hasHonor = false;
    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      if (allCounts[t] == 0) continue;
      final s = MahjongTile.suitOf(t);
      if (s == TileSuit.honor) {
        hasHonor = true;
      } else {
        suitsUsed.add(s);
      }
    }

    HkHandScore best = const HkHandScore(faan: -1, yakuNames: []);

    for (final d in decomps) {
      var faan = 0;
      final yaku = <String>[];

      final allTriplets = <int>[
        ...d.triplets,
        for (final m in melds)
          if (m.type == MeldType.pong ||
              m.type == MeldType.kong ||
              m.type == MeldType.concealedKong)
            m.tiles.first,
      ];
      final allSeqs = <int>[
        ...d.sequences,
        for (final m in melds)
          if (m.type == MeldType.chow) m.tiles.first,
      ];

      // 字一色 / 清一色 / 混一色
      if (suitsUsed.isEmpty && hasHonor) {
        faan += 10;
        yaku.add('字一色');
      } else if (suitsUsed.length == 1 && !hasHonor) {
        faan += 7;
        yaku.add('清一色');
      } else if (suitsUsed.length == 1 && hasHonor) {
        faan += 3;
        yaku.add('混一色');
      }

      // 對對糊 / 平糊
      if (allSeqs.isEmpty && allTriplets.length == 4) {
        faan += 3;
        yaku.add('對對糊');
      } else if (allTriplets.isEmpty && allSeqs.length == 4 && !MahjongTile.isHonor(d.pair)) {
        faan += 1;
        yaku.add('平糊');
      }

      // 大三元 / 小三元 / 箭牌刻
      final dragonTrips = allTriplets.where(MahjongTile.isDragon).length;
      final dragonPair = MahjongTile.isDragon(d.pair);
      if (dragonTrips == 3) {
        faan += 8;
        yaku.add('大三元');
      } else if (dragonTrips == 2 && dragonPair) {
        faan += 5;
        yaku.add('小三元');
      } else {
        for (final t in allTriplets) {
          if (MahjongTile.isDragon(t)) {
            faan += 1;
            yaku.add('${MahjongTile.nameOf(t)}刻');
          }
        }
      }

      // 風牌刻（圈風／門風）
      final seatWindTile = 27 + (seatWind % 4);
      final roundWindTile = 27 + (roundWind % 4);
      for (final t in allTriplets) {
        if (t == seatWindTile && t == roundWindTile) {
          faan += 2;
          yaku.add('雙番${MahjongTile.nameOf(t)}');
        } else if (t == seatWindTile) {
          faan += 1;
          yaku.add('門風${MahjongTile.nameOf(t)}');
        } else if (t == roundWindTile) {
          faan += 1;
          yaku.add('圈風${MahjongTile.nameOf(t)}');
        }
      }

      // 門前清（可設定開關；暗槓不破門清）、自摸與槓上開花
      if (countMenQing && melds.every((m) => m.type == MeldType.concealedKong)) {
        faan += 1;
        yaku.add('門前清');
      }
      if (selfDraw) {
        faan += 1;
        yaku.add('自摸');
      }
      if (kongDraw && selfDraw) {
        faan += 1;
        yaku.add('槓上開花');
      }

      // 花牌計番（開啟有花時：無花 +1、正花 +1、一台花 +2、八仙過海 +8）
      if (useFlowers) {
        if (flowers.isEmpty) {
          faan += 1;
          yaku.add('無花');
        } else {
          final seasons = flowers.where(MahjongTile.isSeasonFlower).toList();
          final plants = flowers.where(MahjongTile.isPlantFlower).toList();
          if (seasons.length == 4 && plants.length == 4) {
            faan += 8;
            yaku.add('八仙過海');
          } else {
            final seatFlowerNum = (seatWind % 4) + 1;
            if (seasons.length == 4) {
              faan += 2;
              yaku.add('一台花（四季）');
            } else {
              for (final f in seasons) {
                if (MahjongTile.flowerNumber(f) == seatFlowerNum) {
                  faan += 1;
                  yaku.add('正花（${MahjongTile.nameOf(f)}）');
                }
              }
            }
            if (plants.length == 4) {
              faan += 2;
              yaku.add('一台花（四君子）');
            } else {
              for (final f in plants) {
                if (MahjongTile.flowerNumber(f) == seatFlowerNum) {
                  faan += 1;
                  yaku.add('正花（${MahjongTile.nameOf(f)}）');
                }
              }
            }
          }
        }
      }

      if (faan > best.faan) {
        best = HkHandScore(faan: faan, yakuNames: yaku);
      }
    }

    return best.faan < 0 ? const HkHandScore(faan: 0, yakuNames: []) : best;
  }

  /// 找出所有叫糊牌（聽牌列表），同時標註每隻聽牌嘅叫糊形狀與預計番數。
  static List<WaitInfo> findWaits({
    required List<int> closedTiles,
    required List<Meld> melds,
    required int seatWind,
    int roundWind = 0,
    int minFaan = 3,
    bool countMenQing = true,
    bool useFlowers = false,
    List<int> flowers = const [],
  }) {
    final baseCounts = MahjongTile.toCounts(closedTiles);
    final waits = <WaitInfo>[];

    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      // 若手牌加副露本身已有 4 張，不可再聽第 5 張
      var ownCount = baseCounts[t];
      for (final m in melds) {
        for (final mt in m.tiles) {
          if (mt == t) ownCount++;
        }
      }
      if (ownCount >= 4) continue;

      baseCounts[t]++;
      final wins = isWinningHand(baseCounts, melds.length);
      if (wins) {
        final score = evaluateHkFaan(
          closedCounts: baseCounts,
          melds: melds,
          winTile: t,
          selfDraw: false,
          seatWind: seatWind,
          roundWind: roundWind,
          countMenQing: countMenQing,
          useFlowers: useFlowers,
          flowers: flowers,
        );
        // 若榮和唔夠番，檢查自摸係咪夠番（例如門清 2 番 + 自摸 1 番 = 3 番）
        final selfScore = score.faan >= minFaan
            ? score
            : evaluateHkFaan(
                closedCounts: baseCounts,
                melds: melds,
                winTile: t,
                selfDraw: true,
                seatWind: seatWind,
                roundWind: roundWind,
                countMenQing: countMenQing,
                useFlowers: useFlowers,
                flowers: flowers,
              );
        if (selfScore.faan >= minFaan) {
          final shape = _classifyWaitShape(baseCounts, melds.length, t);
          waits.add(WaitInfo(
            tile: t,
            shape: shape,
            faan: score.faan >= minFaan ? score.faan : selfScore.faan,
            yakuNames:
                score.faan >= minFaan ? score.yakuNames : selfScore.yakuNames,
          ));
        }
      }
      baseCounts[t]--;
    }
    return waits;
  }

  static WaitShape _classifyWaitShape(
    List<int> winningCounts,
    int openMelds,
    int winTile,
  ) {
    if (isThirteenOrphans(winningCounts, openMelds)) {
      return WaitShape.special;
    }
    final decomps = _allDecompositions(winningCounts, openMelds);
    WaitShape best = WaitShape.tanki;
    for (final d in decomps) {
      WaitShape? s;
      // 檢查順子
      for (final start in d.sequences) {
        if (winTile == start || winTile == start + 1 || winTile == start + 2) {
          if (winTile == start + 1) {
            // 若同時係將眼（例如 7889 聽 8），實質為單釣而非嵌張
            s = d.pair == winTile ? WaitShape.tanki : WaitShape.kanchan;
          } else if (winTile == start && (start % 9) == 6) {
            // 789 聽 7（89 邊張；若同為將眼如 7789 聽 7 則屬單釣）
            s = d.pair == winTile ? WaitShape.tanki : WaitShape.penchan;
          } else if (winTile == start + 2 && (start % 9) == 0) {
            // 123 聽 3（12 邊張；若同為將眼如 1233 聽 3 則屬單釣）
            s = d.pair == winTile ? WaitShape.tanki : WaitShape.penchan;
          } else {
            s = WaitShape.ryanmen;
          }
          if (s.qualityScore > best.qualityScore) best = s;
        }
      }
      // 檢查刻子（雙碰）
      if (d.triplets.contains(winTile)) {
        if (WaitShape.shanpon.qualityScore > best.qualityScore) {
          best = WaitShape.shanpon;
        }
      }
      // 單釣（眼）
      if (d.pair == winTile && best == WaitShape.tanki) {
        best = WaitShape.tanki;
      }
    }
    return best;
  }

  /// 計算標準向聽數（-1=胡牌，0=叫糊，1=一向聽...）。
  static int shanten(List<int> counts, int openMelds) {
    final needSets = 4 - openMelds;
    var best = 8;
    final work = List<int>.from(counts);

    void dfs(int idx, int sets, int taatsu, bool hasPair) {
      final cappedTaatsu = (sets + taatsu > needSets) ? (needSets - sets) : taatsu;
      final s = 2 * (needSets - sets) - cappedTaatsu - (hasPair ? 1 : 0);
      if (s < best) best = s;
      if (best <= -1) return;

      var i = idx;
      while (i < MahjongTile.totalKinds && work[i] == 0) {
        i++;
      }
      if (i >= MahjongTile.totalKinds) return;

      // 剪枝：即使之後全部湊成面子都無法優於 best
      final maxPossibleSets = sets + ((needSets - sets));
      if (2 * (needSets - maxPossibleSets) - 1 >= best) return;

      // 1. 拆刻子
      if (work[i] >= 3) {
        work[i] -= 3;
        dfs(i, sets + 1, taatsu, hasPair);
        work[i] += 3;
      }
      // 2. 拆順子
      if (i < 27 && (i % 9) <= 6 && work[i + 1] > 0 && work[i + 2] > 0) {
        work[i]--;
        work[i + 1]--;
        work[i + 2]--;
        dfs(i, sets + 1, taatsu, hasPair);
        work[i]++;
        work[i + 1]++;
        work[i + 2]++;
      }
      // 3. 拆對子（作眼或搭子）
      if (work[i] >= 2) {
        work[i] -= 2;
        if (!hasPair) {
          dfs(i, sets, taatsu, true);
        } else {
          dfs(i, sets, taatsu + 1, true);
        }
        work[i] += 2;
      }
      // 4. 拆兩面／邊張搭子
      if (i < 27 && (i % 9) <= 7 && work[i + 1] > 0) {
        work[i]--;
        work[i + 1]--;
        dfs(i, sets, taatsu + 1, hasPair);
        work[i]++;
        work[i + 1]++;
      }
      // 5. 拆嵌張搭子
      if (i < 27 && (i % 9) <= 6 && work[i + 2] > 0) {
        work[i]--;
        work[i + 2]--;
        dfs(i, sets, taatsu + 1, hasPair);
        work[i]++;
        work[i + 2]++;
      }
      // 6. 跳過此牌作孤張
      final saved = work[i];
      work[i] = 0;
      dfs(i + 1, sets, taatsu, hasPair);
      work[i] = saved;
    }

    dfs(0, 0, 0, false);
    return best;
  }

  /// 計算一組聽牌喺牌池與自己手牌可見情況下，仲剩幾多「飛」（剩餘活張數）。
  static int countLiveOuts(List<WaitInfo> waits, List<int> visibleCounts) {
    var total = 0;
    for (final w in waits) {
      final rem = 4 - visibleCounts[w.tile];
      if (rem > 0) total += rem;
    }
    return total;
  }
}
