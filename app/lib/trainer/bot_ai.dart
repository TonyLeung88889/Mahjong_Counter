import 'hand_evaluator.dart';
import 'mahjong_tile.dart';

/// 機械人做牌方向（港麻 3 番起糊下嘅真實做牌策略）。
enum BotStrategy {
  fullFlush, // 清一色
  halfFlush, // 混一色
  allTriplets, // 對對糊
  balanced, // 番子／門清速攻
}

extension BotStrategyLabel on BotStrategy {
  String get label => switch (this) {
        BotStrategy.fullFlush => '清一色',
        BotStrategy.halfFlush => '混一色',
        BotStrategy.allTriplets => '對對糊',
        BotStrategy.balanced => '番子／門清',
      };
}

/// 場上公開資訊快照（供 AI 觀察上家與全場做牌花色，絕唔偷睇對手暗牌）。
class BotTableContext {
  const BotTableContext({
    required this.mySeat,
    required this.allDiscards,
    required this.allMelds,
  });

  final int mySeat;
  final List<List<int>> allDiscards;
  final List<List<Meld>> allMelds;

  int get upstreamSeat => (mySeat + 3) % 4;
}

class BotPlan {
  const BotPlan({
    required this.strategy,
    this.targetSuit,
    this.tableNote,
  });

  final BotStrategy strategy;
  final TileSuit? targetSuit;

  /// 讀場／避撞上家／硬撞／多對靠碰嘅補充說明（會記錄於復盤分析）。
  final String? tableNote;

  String get description {
    if (strategy == BotStrategy.fullFlush && targetSuit != null) {
      return '${MahjongTile.suitLabel(targetSuit!)}清一色';
    }
    if (strategy == BotStrategy.halfFlush && targetSuit != null) {
      return '${MahjongTile.suitLabel(targetSuit!)}混一色';
    }
    return strategy.label;
  }
}

class BotDecision {
  const BotDecision({
    required this.discardTile,
    required this.plan,
    required this.waitsAfter,
    required this.liveOutsAfter,
    required this.reason,
    required this.principle,
  });

  final int discardTile;
  final BotPlan plan;
  final List<WaitInfo> waitsAfter;
  final int liveOutsAfter;
  final String reason;
  final String principle;
}

/// 港麻（清章 3 番起糊）機械人決策引擎：
/// 1. 先評估自家手牌邊門最多、最快做到 3 番（混一色／清一色／對對糊／番子門清）
/// 2. 觀察上家及全場牌河與副露，推斷各家做邊一門花色：
///    - 若上家疑似做同一門（上唔到佢牌），主動避開並轉做其餘兩門中較佳一門
///    - 例外 1（硬撞）：自家該花色極多（>= 8 張，或遠超次多花色 >= 4 張，或已副露鎖死）時照硬撞
///    - 例外 2（多對靠碰）：自家對子／刻子多（>= 3 組）靠碰唔靠上時，唔怕上家照做
/// 3. 支援暗槓、加槓、明槓與叫糊轉張（多飛優先）
class BotAi {
  const BotAi._();

  /// 只靠某家公開嘅牌河與副露，推斷佢係咪明顯做緊單一數牌花色（萬／筒／索）。
  static TileSuit? inferSeatTargetSuit({
    required List<int> discards,
    required List<Meld> melds,
  }) {
    // 1. 公開副露（唔計暗槓以外若已露晒數牌）最直接反映方向
    final openNumberSuits = <TileSuit>{
      for (final m in melds)
        if (!m.isConcealed && m.suit != TileSuit.honor) m.suit,
    };
    if (openNumberSuits.length == 1) {
      return openNumberSuits.first;
    }
    if (openNumberSuits.length >= 2) {
      return null; // 已有兩門副露，唔係染手
    }

    // 2. 牌河棄張：如果某門幾乎冇打（<= 1 張），而其餘兩門合計已打 >= 3 張且明顯較多，推斷為目標花色
    if (discards.length < 3) return null;
    final counts = <TileSuit, int>{
      TileSuit.wan: 0,
      TileSuit.tong: 0,
      TileSuit.suo: 0,
    };
    for (final t in discards) {
      final s = MahjongTile.suitOf(t);
      if (s != TileSuit.honor) {
        counts[s] = (counts[s] ?? 0) + 1;
      }
    }
    final ordered = counts.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final lowest = ordered[0];
    final mid = ordered[1];
    final highest = ordered[2];
    final otherSum = mid.value + highest.value;

    if (lowest.value <= 1 &&
        otherSum >= 3 &&
        mid.value > lowest.value &&
        highest.value >= lowest.value + 2) {
      return lowest.key;
    }
    if (discards.length >= 6 &&
        lowest.value <= 2 &&
        otherSum >= 5 &&
        mid.value >= lowest.value + 2) {
      return lowest.key;
    }
    return null;
  }

  /// 根據現有暗牌、副露與場上公開牌河，決定最適合嘅做牌方向（含避撞上家／硬撞／多對靠碰邏輯）。
  static BotPlan decidePlan({
    required List<int> closedTiles,
    required List<Meld> melds,
    required int seatWind,
    int roundWind = 0,
    BotTableContext? tableContext,
  }) {
    final all = <int>[
      ...closedTiles,
      for (final m in melds) ...m.tiles,
    ];
    final suitCounts = <TileSuit, int>{
      TileSuit.wan: 0,
      TileSuit.tong: 0,
      TileSuit.suo: 0,
      TileSuit.honor: 0,
    };
    for (final t in all) {
      final s = MahjongTile.suitOf(t);
      suitCounts[s] = (suitCounts[s] ?? 0) + 1;
    }

    // 若已有副露包含多種數牌花色，不能再做清／混一色
    final meldSuits = <TileSuit>{
      for (final m in melds)
        if (m.suit != TileSuit.honor) m.suit,
    };
    final meldHasHonor = melds.any((m) => m.suit == TileSuit.honor);
    final meldHasChow = melds.any((m) => m.type == MeldType.chow);

    final honorCount = suitCounts[TileSuit.honor] ?? 0;

    // 計算對子／刻子數以判斷對對糊或「多對靠碰唔靠上」潛力
    final counts = MahjongTile.toCounts(closedTiles);
    var pairsOrTrips = 0;
    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      if (counts[t] >= 2) pairsOrTrips++;
    }
    final pongCount = melds.where((m) => m.type != MeldType.chow).length;

    int pairsOrTripsForSuit(TileSuit s) {
      var n = 0;
      for (var t = 0; t < MahjongTile.totalKinds; t++) {
        if (counts[t] >= 2) {
          final ts = MahjongTile.suitOf(t);
          if (ts == s || ts == TileSuit.honor) n++;
        }
      }
      for (final m in melds) {
        if (m.type != MeldType.chow &&
            (m.suit == s || m.suit == TileSuit.honor)) {
          n++;
        }
      }
      return n;
    }

    // 讀場：推斷上家同其他對手疑似做緊咩花色
    TileSuit? upstreamSuit;
    final otherContestedSuits = <TileSuit>{};
    if (tableContext != null &&
        tableContext.allDiscards.length == 4 &&
        tableContext.allMelds.length == 4) {
      final up = tableContext.upstreamSeat;
      upstreamSuit = inferSeatTargetSuit(
        discards: tableContext.allDiscards[up],
        melds: tableContext.allMelds[up],
      );
      for (var s = 0; s < 4; s++) {
        if (s == tableContext.mySeat || s == up) continue;
        final inferred = inferSeatTargetSuit(
          discards: tableContext.allDiscards[s],
          melds: tableContext.allMelds[s],
        );
        if (inferred != null) otherContestedSuits.add(inferred);
      }
    }

    // 若副露已鎖定單一花色，必須貫徹到底
    if (meldSuits.length == 1) {
      final lockedSuit = meldSuits.first;
      final note = upstreamSuit == lockedSuit
          ? '上家亦疑似做${MahjongTile.suitLabel(lockedSuit)}，但自家已副露鎖定，決定硬撞到底'
          : null;
      if (!meldHasHonor &&
          honorCount == 0 &&
          (suitCounts[lockedSuit] ?? 0) >= 10) {
        return BotPlan(
          strategy: BotStrategy.fullFlush,
          targetSuit: lockedSuit,
          tableNote: note,
        );
      }
      if ((suitCounts[lockedSuit] ?? 0) + honorCount >= 9) {
        return BotPlan(
          strategy: BotStrategy.halfFlush,
          targetSuit: lockedSuit,
          tableNote: note,
        );
      }
    }

    // 依手牌張數將三門數牌由多到少排序（同張數時優先避開上家與場上撞色）
    final rankedSuits = [TileSuit.wan, TileSuit.tong, TileSuit.suo]
      ..sort((a, b) {
        final diff = (suitCounts[b] ?? 0).compareTo(suitCounts[a] ?? 0);
        if (diff != 0) return diff;
        final aPen = (a == upstreamSuit ? 2 : 0) +
            (otherContestedSuits.contains(a) ? 1 : 0);
        final bPen = (b == upstreamSuit ? 2 : 0) +
            (otherContestedSuits.contains(b) ? 1 : 0);
        return aPen.compareTo(bPen);
      });

    var chosenSuit = rankedSuits[0];
    String? tableNote;

    // 核心讀場判斷：如果自家最多嘅花色同上家撞咗
    if (meldSuits.isEmpty &&
        upstreamSuit != null &&
        chosenSuit == upstreamSuit) {
      final topCount = suitCounts[chosenSuit] ?? 0;
      final alt1 = rankedSuits[1];
      final alt2 = rankedSuits[2];
      // 喺淨低兩門度揀較好（若張數相同，優先避開對家／下家）
      final altSuit = ((suitCounts[alt1] ?? 0) == (suitCounts[alt2] ?? 0) &&
              otherContestedSuits.contains(alt1) &&
              !otherContestedSuits.contains(alt2))
          ? alt2
          : alt1;
      final altCount = suitCounts[altSuit] ?? 0;
      final suitPairs = pairsOrTripsForSuit(chosenSuit);

      // 例外 1：手頭上該花色極多 -> 硬撞
      if (topCount >= 8 || (topCount - altCount) >= 4) {
        tableNote =
            '上家疑似做${MahjongTile.suitLabel(upstreamSuit)}，但自家已有 $topCount 張，決定硬撞';
      }
      // 例外 2：多對子／刻子，靠碰唔靠上 -> 照做唔怕上家
      else if (suitPairs >= 3 ||
          (!meldHasChow && (pairsOrTrips + pongCount) >= 4)) {
        tableNote =
            '上家疑似做${MahjongTile.suitLabel(upstreamSuit)}，但自家多對子（$suitPairs 組）靠碰唔靠上，照做不避';
      }
      // 一般情況：避開上家，改揀其餘兩門較佳一門
      else if (altCount + honorCount >= 5 || altCount >= 3) {
        chosenSuit = altSuit;
        tableNote =
            '見上家疑似做${MahjongTile.suitLabel(upstreamSuit)}（上唔到佢牌），主動避撞改做${MahjongTile.suitLabel(altSuit)}';
      }
    } else if (meldSuits.isEmpty &&
        upstreamSuit != null &&
        (suitCounts[chosenSuit] ?? 0) == (suitCounts[upstreamSuit] ?? 0)) {
      tableNote =
          '見上家疑似做${MahjongTile.suitLabel(upstreamSuit)}，同張數下優先揀${MahjongTile.suitLabel(chosenSuit)}避撞';
    } else if (meldSuits.isEmpty &&
        otherContestedSuits.contains(rankedSuits[1]) &&
        (suitCounts[rankedSuits[0]] ?? 0) ==
            (suitCounts[rankedSuits[1]] ?? 0)) {
      tableNote =
          '見場上已有對手做${MahjongTile.suitLabel(rankedSuits[1])}，優先揀較少人爭嘅${MahjongTile.suitLabel(chosenSuit)}';
    }

    final chosenCount = suitCounts[chosenSuit] ?? 0;

    // 1. 對對糊條件：無上牌副露、對子／刻子 + 碰／槓 >= 4 組（唔靠上家）
    if (!meldHasChow &&
        (pairsOrTrips + pongCount) >= 4 &&
        chosenCount < 9) {
      return BotPlan(
        strategy: BotStrategy.allTriplets,
        tableNote: tableNote,
      );
    }

    // 2. 清一色條件：無字牌副露、該花色 >= 10 張且字牌極少
    if (meldSuits.length <= 1 &&
        !meldHasHonor &&
        chosenCount >= 10 &&
        honorCount <= 1) {
      return BotPlan(
        strategy: BotStrategy.fullFlush,
        targetSuit: chosenSuit,
        tableNote: tableNote,
      );
    }

    // 3. 混一色條件（港麻最常見 3 番牌型）：單一花色 + 字牌 >= 9 張（或避撞轉門後 >= 7 張）
    if (meldSuits.length <= 1 && chosenCount + honorCount >= 9) {
      return BotPlan(
        strategy: BotStrategy.halfFlush,
        targetSuit: chosenSuit,
        tableNote: tableNote,
      );
    }

    // 4. 次選混一色（港麻 3 番起糊，7 張以上染手潛力仍高於盲打雞糊）
    if (meldSuits.length <= 1 && chosenCount + honorCount >= 7) {
      return BotPlan(
        strategy: BotStrategy.halfFlush,
        targetSuit: chosenSuit,
        tableNote: tableNote,
      );
    }

    // 若剛主動避撞上家且次選花色已有 5+ 張配番子，仍然朝次選混一色推進
    if (meldSuits.length <= 1 &&
        tableNote != null &&
        chosenCount + honorCount >= 5) {
      return BotPlan(
        strategy: BotStrategy.halfFlush,
        targetSuit: chosenSuit,
        tableNote: tableNote,
      );
    }

    return BotPlan(strategy: BotStrategy.balanced, tableNote: tableNote);
  }

  /// 決定機械人自己摸牌後應否宣告「暗槓」；回傳牌種，否則 null。
  static int? chooseConcealedKong({
    required List<int> closedTiles,
    required List<Meld> melds,
    required int seatWind,
    int roundWind = 0,
    BotTableContext? tableContext,
  }) {
    final counts = MahjongTile.toCounts(closedTiles);
    final plan = decidePlan(
      closedTiles: closedTiles,
      melds: melds,
      seatWind: seatWind,
      roundWind: roundWind,
      tableContext: tableContext,
    );
    final beforeShanten = HandEvaluator.shanten(counts, melds.length);

    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      if (counts[t] != 4) continue;
      final suit = MahjongTile.suitOf(t);
      final fitsPlan = switch (plan.strategy) {
        BotStrategy.fullFlush => suit == plan.targetSuit,
        BotStrategy.halfFlush =>
          suit == plan.targetSuit || suit == TileSuit.honor,
        BotStrategy.allTriplets || BotStrategy.balanced => true,
      };
      if (!fitsPlan) continue;

      final after = List<int>.from(counts);
      after[t] = 0;
      final afterShanten = HandEvaluator.shanten(after, melds.length + 1);
      if (afterShanten <= beforeShanten) {
        return t;
      }
    }
    return null;
  }

  /// 決定機械人自己摸牌後應否「加槓」（把摸到嘅第 4 張加落已有碰牌）；回傳牌種，否則 null。
  static int? chooseAddKong({
    required List<int> closedTiles,
    required List<Meld> melds,
    required int seatWind,
    int roundWind = 0,
  }) {
    final counts = MahjongTile.toCounts(closedTiles);
    final beforeShanten = HandEvaluator.shanten(counts, melds.length);
    for (final m in melds) {
      if (m.type != MeldType.pong) continue;
      final t = m.tiles.first;
      if (counts[t] >= 1) {
        final after = List<int>.from(counts);
        after[t]--;
        final afterShanten = HandEvaluator.shanten(after, melds.length);
        if (afterShanten <= beforeShanten) {
          return t;
        }
      }
    }
    return null;
  }

  /// 決定機械人對對手棄牌應否「明槓」（手持 3 張）。
  static bool shouldExposedKong({
    required List<int> closedTiles,
    required List<Meld> melds,
    required int discardedTile,
    required int seatWind,
    int roundWind = 0,
    BotTableContext? tableContext,
  }) {
    final counts = MahjongTile.toCounts(closedTiles);
    if (counts[discardedTile] < 3) return false;

    final plan = decidePlan(
      closedTiles: closedTiles,
      melds: melds,
      seatWind: seatWind,
      roundWind: roundWind,
      tableContext: tableContext,
    );
    final suit = MahjongTile.suitOf(discardedTile);
    final fitsPlan = switch (plan.strategy) {
      BotStrategy.allTriplets => true,
      BotStrategy.fullFlush => suit == plan.targetSuit,
      BotStrategy.halfFlush =>
        suit == plan.targetSuit || suit == TileSuit.honor,
      BotStrategy.balanced => _isValueHonor(discardedTile, seatWind, roundWind),
    };
    if (!fitsPlan) return false;

    final beforeShanten = HandEvaluator.shanten(counts, melds.length);
    final after = List<int>.from(counts);
    after[discardedTile] -= 3;
    final afterShanten = HandEvaluator.shanten(after, melds.length + 1);
    return afterShanten <= beforeShanten;
  }

  /// 決定打邊隻牌（14 張或吃碰後 14-3k 張手牌 -> 選 1 張打出）。
  static BotDecision chooseDiscard({
    required List<int> closedTiles,
    required List<Meld> melds,
    required List<int> visibleCounts,
    required int seatWind,
    int roundWind = 0,
    int minFaan = 3,
    bool countMenQing = true,
    bool useFlowers = false,
    List<int> flowers = const [],
    List<WaitInfo> previousWaits = const [],
    int previousLiveOuts = 0,
    int? drawnTile,
    BotTableContext? tableContext,
  }) {
    final plan = decidePlan(
      closedTiles: closedTiles,
      melds: melds,
      seatWind: seatWind,
      roundWind: roundWind,
      tableContext: tableContext,
    );

    final uniqueTiles = closedTiles.toSet().toList()..sort();

    // 第一優先：檢查所有可以令手牌直接「叫糊（Tenpai）」嘅打法
    BotDecision? bestTenpai;
    var bestTenpaiScore = -100000;

    for (final candidate in uniqueTiles) {
      final remaining = List<int>.from(closedTiles)..remove(candidate);
      final waits = HandEvaluator.findWaits(
        closedTiles: remaining,
        melds: melds,
        seatWind: seatWind,
        roundWind: roundWind,
        minFaan: minFaan,
        countMenQing: countMenQing,
        useFlowers: useFlowers,
        flowers: flowers,
      );
      if (waits.isEmpty) continue;

      final liveOuts = HandEvaluator.countLiveOuts(waits, visibleCounts);
      final maxShape = waits
          .map((w) => w.shape.qualityScore)
          .reduce((a, b) => a > b ? a : b);
      final maxFaan =
          waits.map((w) => w.faan).reduce((a, b) => a > b ? a : b);
      // 評分公式：剩餘飛數權重最高（每多 1 飛 +25），其次聽牌形（兩面優先），再其次番數
      final score = liveOuts * 25 + maxShape * 12 + maxFaan * 4;

      if (score > bestTenpaiScore) {
        bestTenpaiScore = score;
        final bestWait = waits.reduce((a, b) {
          if (b.faan != a.faan) return b.faan > a.faan ? b : a;
          return b.shape.qualityScore > a.shape.qualityScore ? b : a;
        });
        final waitSummary = waits
            .map((w) => '${MahjongTile.nameOf(w.tile)}（${w.shape.label}）')
            .join('、');
        final yakuSummary = bestWait.yakuNames.isEmpty
            ? '雞糊'
            : bestWait.yakuNames.join('＋');

        String reason;
        String principle;
        if (previousWaits.isEmpty) {
          reason =
              '打走 ${MahjongTile.nameOf(candidate)} 正式叫糊，聽 $waitSummary（共 $liveOuts 飛，預計 $yakuSummary ${bestWait.faan} 番）。';
          principle = waits.length >= 2
              ? '優先保留多面聽／兩面搭子，令剩餘飛數最大化（$liveOuts 飛）。'
              : '以 ${bestWait.shape.label} 進入聽牌（$liveOuts 飛），先上聽等改良或自摸。';
        } else {
          final prevSet = {for (final w in previousWaits) w.tile};
          final nextSet = {for (final w in waits) w.tile};
          final changed = prevSet.length != nextSet.length ||
              !prevSet.containsAll(nextSet);
          if (changed) {
            final delta = liveOuts - previousLiveOuts;
            final deltaText = delta > 0
                ? '多 $delta 飛'
                : (delta < 0 ? '少 ${delta.abs()} 飛但番數／牌形更佳' : '飛數相同但牌形更優');
            final drawText = drawnTile != null
                ? '摸入 ${MahjongTile.nameOf(drawnTile)} 後'
                : '調整後';
            reason =
                '$drawText決定轉張：打走 ${MahjongTile.nameOf(candidate)}，改聽 $waitSummary（共 $liveOuts 飛，$deltaText）。';
            principle = delta > 0
                ? '轉張原則：見「多飛優先」（+$delta 飛），放棄較少飛嘅舊叫糊，提升食糊率。'
                : '轉張原則：權衡牌河生熟張與聽牌形狀（兩面／雙碰優先於單釣）。';
          } else {
            final isTsumogiri = drawnTile != null && candidate == drawnTile;
            reason =
                '維持聽牌：打走 ${MahjongTile.nameOf(candidate)}，續聽 $waitSummary（剩 $liveOuts 飛）。';
            principle = isTsumogiri
                ? '現有叫糊已足夠理想，摸唔入改良張就照打摸切。'
                : '現有叫糊已足夠理想，手切多餘張維持原本聽牌。';
          }
        }

        bestTenpai = BotDecision(
          discardTile: candidate,
          plan: plan,
          waitsAfter: waits,
          liveOutsAfter: liveOuts,
          reason: reason,
          principle: principle,
        );
      }
    }

    if (bestTenpai != null) return bestTenpai;

    // 第二優先：未叫糊時，按做牌方向 + 向聽數 + 孤張價值選最差一張打出
    var bestDiscard = uniqueTiles.first;
    var bestEval = -1000000;
    String bestPrinciple = '先清孤張，收窄向聽數。';

    final isFlushPlan = (plan.strategy == BotStrategy.fullFlush ||
            plan.strategy == BotStrategy.halfFlush) &&
        plan.targetSuit != null;

    bool isFlushLegal(int t) {
      final s = MahjongTile.suitOf(t);
      if (plan.strategy == BotStrategy.fullFlush) {
        return s == plan.targetSuit;
      }
      if (plan.strategy == BotStrategy.halfFlush) {
        return s == plan.targetSuit || s == TileSuit.honor;
      }
      return true;
    }

    for (final candidate in uniqueTiles) {
      final remaining = List<int>.from(closedTiles)..remove(candidate);
      final counts = MahjongTile.toCounts(remaining);

      // 若已鎖定清一色／混一色，只用合法花色（及混一色嘅番子）計向聽數，
      // 避免雜色順子／對子（例如做萬子混一色時手上嘅二三四筒）誤導 AI 留低第二門數牌。
      final evalCounts = isFlushPlan
          ? [
              for (var t = 0; t < MahjongTile.totalKinds; t++)
                isFlushLegal(t) ? counts[t] : 0,
            ]
          : counts;
      final s = HandEvaluator.shanten(evalCounts, melds.length);

      // 越低向聽數越好
      var eval = -s * 100;

      // 依做牌方向獎懲「留下來嘅牌」與「打出去嘅牌」
      final candSuit = MahjongTile.suitOf(candidate);
      switch (plan.strategy) {
        case BotStrategy.fullFlush:
          if (candSuit != plan.targetSuit) {
            eval += 260; // 絕對優先清走非目標花色（包括番子與雜色順子）
          }
          break;
        case BotStrategy.halfFlush:
          if (candSuit != plan.targetSuit && candSuit != TileSuit.honor) {
            eval += 250; // 絕對優先清走其餘兩門數牌（即使已成順子亦要拆清）
          } else if (candSuit == TileSuit.honor && counts[candidate] == 0) {
            // 孤張非役牌番子亦可適時清理，但保留成對番子
            eval += _isValueHonor(candidate, seatWind, roundWind) ? -10 : 12;
          }
          break;
        case BotStrategy.allTriplets:
          final remCount = counts[candidate];
          if (remCount == 0) {
            eval += 40; // 打單張，保留對子同刻子
          } else if (remCount >= 1) {
            eval -= 35; // 避免拆對／拆刻
          }
          break;
        case BotStrategy.balanced:
          // 優先打孤張非役牌字牌、邊張 1/9
          if (candSuit == TileSuit.honor && counts[candidate] == 0) {
            eval += _isValueHonor(candidate, seatWind, roundWind) ? 8 : 35;
          } else if (MahjongTile.isTerminal(candidate) && counts[candidate] == 0) {
            eval += 18;
          }
          break;
      }

      // 檢查係咪孤張（左右無鄰牌且無對子）
      final isIsolated = _isIsolatedTile(counts, candidate);
      if (isIsolated) eval += 22;

      // 避免拆開現有順子／刻子／有效搭子（染手時只計合法花色形狀）
      eval += _shapeBonus(evalCounts, plan, seatWind, roundWind);

      if (eval > bestEval) {
        bestEval = eval;
        bestDiscard = candidate;
        bestPrinciple = _nonTenpaiPrinciple(
          plan,
          candidate,
          isIsolated,
          counts[candidate],
        );
      }
    }

    final noteSuffix =
        plan.tableNote != null ? '（${plan.tableNote}）' : '';
    return BotDecision(
      discardTile: bestDiscard,
      plan: plan,
      waitsAfter: const [],
      liveOutsAfter: 0,
      reason: '朝「${plan.description}」推進：打出 ${MahjongTile.nameOf(bestDiscard)}$noteSuffix。',
      principle: bestPrinciple,
    );
  }

  /// 決定機械人應否碰牌。
  static bool shouldPong({
    required List<int> closedTiles,
    required List<Meld> melds,
    required int discardedTile,
    required int seatWind,
    int roundWind = 0,
    BotTableContext? tableContext,
  }) {
    final counts = MahjongTile.toCounts(closedTiles);
    if (counts[discardedTile] < 2) return false;

    final plan = decidePlan(
      closedTiles: closedTiles,
      melds: melds,
      seatWind: seatWind,
      roundWind: roundWind,
      tableContext: tableContext,
    );
    final suit = MahjongTile.suitOf(discardedTile);

    // 1. 做對對糊：見對必碰
    if (plan.strategy == BotStrategy.allTriplets) return true;
    // 2. 做清一色：只碰目標花色
    if (plan.strategy == BotStrategy.fullFlush) {
      return suit == plan.targetSuit;
    }
    // 3. 做混一色：碰目標花色或番子（特別係役牌）
    if (plan.strategy == BotStrategy.halfFlush) {
      return suit == plan.targetSuit || suit == TileSuit.honor;
    }
    // 4. 門清／番子：只碰役牌（中發白、門風、圈風）
    return _isValueHonor(discardedTile, seatWind, roundWind);
  }

  /// 決定機械人（上家打牌時）應否上牌；回傳選用嘅兩張暗牌組合，否則 null。
  static List<int>? chooseChow({
    required List<int> closedTiles,
    required List<Meld> melds,
    required int discardedTile,
    required int seatWind,
    int roundWind = 0,
    BotTableContext? tableContext,
  }) {
    if (MahjongTile.isHonor(discardedTile)) return null;
    final plan = decidePlan(
      closedTiles: closedTiles,
      melds: melds,
      seatWind: seatWind,
      roundWind: roundWind,
      tableContext: tableContext,
    );
    // 對對糊絕不上牌；清／混一色只上目標花色
    if (plan.strategy == BotStrategy.allTriplets) return null;
    if ((plan.strategy == BotStrategy.fullFlush ||
            plan.strategy == BotStrategy.halfFlush) &&
        MahjongTile.suitOf(discardedTile) != plan.targetSuit) {
      return null;
    }
    // 門清速攻如果仲未副露且未有役牌刻，唔隨便上牌免失門清／唔夠 3 番
    if (plan.strategy == BotStrategy.balanced && melds.isEmpty) {
      return null;
    }

    final counts = MahjongTile.toCounts(closedTiles);
    final combos = possibleChows(counts, discardedTile);
    if (combos.isEmpty) return null;

    final currentShanten = HandEvaluator.shanten(counts, melds.length);
    List<int>? bestCombo;
    var bestShanten = currentShanten;

    for (final c in combos) {
      final after = List<int>.from(counts);
      after[c[0]]--;
      after[c[1]]--;
      // 吃牌後多一組副露，檢查是否有效縮短向聽數
      final s = HandEvaluator.shanten(after, melds.length + 1);
      if (s < bestShanten) {
        bestShanten = s;
        bestCombo = c;
      }
    }
    return bestCombo;
  }

  /// 找出手牌可與 [tile] 組成順子嘅所有兩張暗牌配對。
  static List<List<int>> possibleChows(List<int> counts, int tile) {
    if (MahjongTile.isHonor(tile)) return const [];
    final suitBase = (tile ~/ 9) * 9;
    final rank = tile % 9; // 0..8
    final out = <List<int>>[];
    // (tile-2, tile-1, tile)
    if (rank >= 2 && counts[tile - 2] > 0 && counts[tile - 1] > 0) {
      out.add([tile - 2, tile - 1]);
    }
    // (tile-1, tile, tile+1)
    if (rank >= 1 && rank <= 7 && counts[tile - 1] > 0 && counts[tile + 1] > 0) {
      out.add([tile - 1, tile + 1]);
    }
    // (tile, tile+1, tile+2)
    if (rank <= 6 && counts[tile + 1] > 0 && counts[tile + 2] > 0) {
      out.add([tile + 1, tile + 2]);
    }
    // 確保全部同花色（防護）
    return [
      for (final pair in out)
        if (pair[0] >= suitBase &&
            pair[0] < suitBase + 9 &&
            pair[1] >= suitBase &&
            pair[1] < suitBase + 9)
          pair,
    ];
  }

  static bool _isValueHonor(int t, int seatWind, int roundWind) {
    if (MahjongTile.isDragon(t)) return true;
    return t == 27 + (seatWind % 4) || t == 27 + (roundWind % 4);
  }

  static bool _isIsolatedTile(List<int> remainingCounts, int t) {
    if (remainingCounts[t] > 0) return false;
    if (MahjongTile.isHonor(t)) return true;
    final rank = t % 9;
    if (rank > 0 && remainingCounts[t - 1] > 0) return false;
    if (rank < 8 && remainingCounts[t + 1] > 0) return false;
    if (rank > 1 && remainingCounts[t - 2] > 0) return false;
    if (rank < 7 && remainingCounts[t + 2] > 0) return false;
    return true;
  }

  static int _shapeBonus(
    List<int> counts,
    BotPlan plan,
    int seatWind,
    int roundWind,
  ) {
    var score = 0;
    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      final c = counts[t];
      if (c == 0) continue;
      if (c >= 3) score += 12;
      if (c == 2) {
        score += _isValueHonor(t, seatWind, roundWind) ? 10 : 6;
      }
      if (t < 27 && (t % 9) <= 7 && counts[t + 1] > 0) {
        // 兩面搭子加分
        score += ((t % 9) >= 1 && (t % 9) <= 6) ? 7 : 3;
      }
    }
    return score;
  }

  static String _nonTenpaiPrinciple(
    BotPlan plan,
    int discard,
    bool isolated,
    int remainingSameCount,
  ) {
    final s = MahjongTile.suitOf(discard);
    final isOffSuit = (plan.strategy == BotStrategy.fullFlush &&
            s != plan.targetSuit) ||
        (plan.strategy == BotStrategy.halfFlush &&
            s != plan.targetSuit &&
            s != TileSuit.honor);
    if (isOffSuit) {
      if (plan.tableNote != null) {
        return '讀場兼染手原則：${plan.tableNote}，先清走非目標花色。';
      }
      return '染手原則：做${plan.description}時先清走多餘花色，保持手牌純度。';
    }
    if (plan.strategy == BotStrategy.allTriplets) {
      if (remainingSameCount == 0 && isolated) {
        return '對對糊原則：優先清走孤張單牌，保留現有對子與刻子。';
      }
      if (remainingSameCount == 0) {
        return '對對糊原則：先清非對子單張，集中保留對子與刻子。';
      }
      return '對對糊原則：權衡牌效後微調重疊牌張，朝對對糊推進。';
    }
    if (plan.tableNote != null) {
      return '讀場原則：${plan.tableNote}。';
    }
    if (isolated) {
      return '牌效原則：先切孤張，保留連張搭子與對子以最快收窄向聽數。';
    }
    return '平衡牌效與做牌方向（${plan.description}），捨棄邊緣搭子。';
  }
}
