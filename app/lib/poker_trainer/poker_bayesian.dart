import 'poker_card.dart';
import 'poker_range_gto.dart';

/// 單一步貝氏更新紀錄（方便 UI 展示「先驗 → 似然 → 後驗」點樣隨住對手行動變化）。
class BayesianUpdateStep {
  const BayesianUpdateStep({
    required this.street,
    required this.actionSummary,
    required this.valueBeforePct,
    required this.valueAfterPct,
    required this.bluffAfterPct,
  });

  final PokerStreet street;
  final String actionSummary;
  final int valueBeforePct;
  final int valueAfterPct;
  final int bluffAfterPct;
}

/// 貝氏統計手牌推斷報告（嚴格依公開位置、風格與每步下注線計算後驗分佈，絕不偷睇對手底牌）。
class BayesianRangeReport {
  const BayesianRangeReport({
    required this.targetSeat,
    required this.targetName,
    required this.position,
    required this.archetype,
    required this.priorProbs,
    required this.posteriorProbs,
    required this.mostLikelyCategory,
    required this.confidencePercent,
    required this.valueBayesFactor,
    required this.bluffBayesFactor,
    required this.classPosteriors,
    required this.topHandClasses,
    required this.updateSteps,
    required this.observedActionCount,
  });

  final int targetSeat;
  final String targetName;
  final PokerPosition position;
  final PokerArchetype archetype;

  /// 先驗分佈 P(Category)（未計對手行動前，只計發牌組合與死牌）。
  final Map<RangeReadGuess, double> priorProbs;

  /// 後驗分佈 P(Category | Actions)（經由每一步貝氏更新後歸一化，總和為 1.0）。
  final Map<RangeReadGuess, double> posteriorProbs;

  /// 後驗機率最高嘅牌類。
  final RangeReadGuess mostLikelyCategory;

  /// 最高牌類嘅後驗信心百分比（0–100）。
  final int confidencePercent;

  /// 價值牌貝氏因子 BF = P(Actions|Value) / P(Actions|¬Value)。>1 表示行動線支持強牌。
  final double valueBayesFactor;

  /// 純詐糊貝氏因子 BF = P(Actions|Bluff) / P(Actions|¬Bluff)。>1 表示行動線支持詐糊。
  final double bluffBayesFactor;

  /// 169 種手牌類別嘅歸一化後驗機率（總和 = 1.0）。
  final Map<String, double> classPosteriors;

  /// 最可能嘅前 N 種手牌類別與後驗機率（例如 [('AKs', 0.042), ...]）。
  final List<(String, double)> topHandClasses;

  /// 每步觀察到對手行動後嘅後驗變化軌跡。
  final List<BayesianUpdateStep> updateSteps;

  final int observedActionCount;

  int priorPct(RangeReadGuess c) => ((priorProbs[c] ?? 0.0) * 100).round();
  int posteriorPct(RangeReadGuess c) =>
      ((posteriorProbs[c] ?? 0.0) * 100).round();

  String get shortSummary {
    final label = switch (mostLikelyCategory) {
      RangeReadGuess.value => '價值強牌',
      RangeReadGuess.draw => '聽牌半詐',
      RangeReadGuess.medium => '中對控池',
      RangeReadGuess.bluff => '純詐糊/空氣',
    };
    final bfStr = mostLikelyCategory == RangeReadGuess.bluff
        ? 'BF ${bluffBayesFactor.toStringAsFixed(1)}×'
        : 'BF ${valueBayesFactor.toStringAsFixed(1)}×';
    return '$label $confidencePercent%（$bfStr）';
  }
}

/// 完局開牌後，核對貝氏推斷準唔準嘅量化指標。
class BayesianHandEvaluation {
  const BayesianHandEvaluation({
    required this.targetSeat,
    required this.targetName,
    required this.actualCardsLabel,
    required this.actualHandClass,
    required this.actualCategory,
    required this.predictedCategory,
    required this.actualCategoryPosterior,
    required this.top1Hit,
    required this.top2Hit,
    required this.brierScore,
    required this.actualClassRank,
    required this.totalActiveClasses,
    required this.inTop30Classes,
  });

  final int targetSeat;
  final String targetName;
  final String actualCardsLabel;
  final String actualHandClass;
  final RangeReadGuess actualCategory;
  final RangeReadGuess predictedCategory;

  /// 貝氏模型喺開牌前賦予「實際牌類」嘅後驗機率（越高越準）。
  final double actualCategoryPosterior;

  final bool top1Hit;
  final bool top2Hit;

  /// 四分類 Brier Score（0 = 完美，0.75 = 均勻亂估 25%，越低越準）。
  final double brierScore;

  /// 對手實際手牌類別喺 169 種手牌後驗排名中排第幾（1 = 最可能）。
  final int actualClassRank;
  final int totalActiveClasses;
  final bool inTop30Classes;

  String get verdictLabel {
    if (top1Hit && actualCategoryPosterior >= 0.45) return '精準命中';
    if (top1Hit) return 'Top-1 命中';
    if (top2Hit) return 'Top-2 覆蓋';
    return '偏離（對手處於長尾範圍）';
  }
}

/// 多手累計貝氏校準統計（畀玩家直接睇清貝氏推斷長期準唔準）。
class BayesianCalibrationSummary {
  const BayesianCalibrationSummary({
    required this.totalEvaluations,
    required this.top1Hits,
    required this.top2Hits,
    required this.top30ClassHits,
    required this.avgBrierScore,
    required this.avgActualPosterior,
  });

  final int totalEvaluations;
  final int top1Hits;
  final int top2Hits;
  final int top30ClassHits;
  final double avgBrierScore;
  final double avgActualPosterior;

  double get top1Rate =>
      totalEvaluations == 0 ? 0.0 : top1Hits / totalEvaluations;
  double get top2Rate =>
      totalEvaluations == 0 ? 0.0 : top2Hits / totalEvaluations;
  double get top30ClassRate =>
      totalEvaluations == 0 ? 0.0 : top30ClassHits / totalEvaluations;

  /// Brier Skill Score 相對 4 類隨機基準 (0.75)：>0 表示顯著準過亂估。
  double get brierSkillScore =>
      totalEvaluations == 0 ? 0.0 : (1.0 - (avgBrierScore / 0.75));
}

/// 貝氏統計手牌推斷引擎：
/// P(H | E_1..E_t) ∝ P_0(H) × ∏_k P(E_k | H, position, archetype, sizing)
class BayesianHandAdvisor {
  static RangeReadGuess classifyCombo(List<int> hole, List<int> board) {
    if (hole.length < 2) return RangeReadGuess.medium;
    if (board.isEmpty) {
      final cls = PokerCard.handClassOf(hole[0], hole[1]);
      final s = PokerRangeModel.preflopScore(cls);
      if (s >= 72) return RangeReadGuess.value;
      if (cls.endsWith('s') && s >= 44) return RangeReadGuess.draw;
      if (s >= 50) return RangeReadGuess.medium;
      return RangeReadGuess.bluff;
    }
    final eval = PokerHandEvaluator.evaluate([...hole, ...board]);
    final draw = DrawProfile.analyze(hole, board);
    final rel = PokerHandEvaluator.relativeStrengthLabel(hole, board);
    if (eval.category.rankValue >= HandRankCategory.twoPair.rankValue ||
        rel.contains('頂對') ||
        rel.contains('超對')) {
      return RangeReadGuess.value;
    }
    if (draw.hasAnyDraw) return RangeReadGuess.draw;
    if (eval.category == HandRankCategory.onePair) {
      return RangeReadGuess.medium;
    }
    return RangeReadGuess.bluff;
  }

  /// 根據公開資訊（位置、風格、公共牌、死牌、對手每一步行動）執行序貫貝氏推斷。
  static BayesianRangeReport infer({
    required int targetSeat,
    required String targetName,
    required PokerPosition position,
    required PokerArchetype archetype,
    required List<PokerActionRecord> actions,
    required List<int> board,
    required List<int> heroHole,
    bool isHeadsUp = false,
    int bigBlind = 2,
  }) {
    final dead = <int>{...heroHole, ...board};
    final oppActions = actions.where((a) => a.seat == targetSeat).toList();
    final openRange = PokerRangeModel.preflopRange(
      position: position,
      archetype: archetype,
      isHeadsUp: isHeadsUp,
    );

    // 1. 建立全牌堆死牌過濾後嘅合法組合先驗 P_0(h) = 1 / N_combos
    final entries = <_ComboParticle>[];
    for (var r = 0; r < 13; r++) {
      for (var c = 0; c < 13; c++) {
        final cls = PokerRangeModel.cellLabel(r, c);
        final combos = PokerRangeModel.combosForClass(cls, dead);
        if (combos.isEmpty) continue;
        final preScore = PokerRangeModel.preflopScore(cls);
        final openW = openRange[cls] ?? 0.0;

        if (board.isEmpty) {
          final cat = classifyCombo([combos.first.$1, combos.first.$2], const []);
          entries.add(
            _ComboParticle(
              handClass: cls,
              category: cat,
              preScore: preScore,
              openWeight: openW,
              isMonster: preScore >= 84,
              isStrongTop: preScore >= 72 && preScore < 84,
              hasStrongDraw: cls.endsWith('s') && preScore >= 46,
              weight: combos.length.toDouble(),
            ),
          );
        } else {
          for (final (c1, c2) in combos) {
            final hole = [c1, c2];
            final eval = PokerHandEvaluator.evaluate([...hole, ...board]);
            final draw = DrawProfile.analyze(hole, board);
            final rel = PokerHandEvaluator.relativeStrengthLabel(hole, board);
            final isMonster =
                eval.category.rankValue >= HandRankCategory.twoPair.rankValue;
            final isStrongTop =
                !isMonster && (rel.contains('頂對') || rel.contains('超對'));
            final RangeReadGuess cat;
            if (isMonster || isStrongTop) {
              cat = RangeReadGuess.value;
            } else if (draw.hasAnyDraw) {
              cat = RangeReadGuess.draw;
            } else if (eval.category == HandRankCategory.onePair) {
              cat = RangeReadGuess.medium;
            } else {
              cat = RangeReadGuess.bluff;
            }
            entries.add(
              _ComboParticle(
                handClass: cls,
                category: cat,
                preScore: preScore,
                openWeight: openW,
                isMonster: isMonster,
                isStrongTop: isStrongTop,
                hasStrongDraw: draw.hasStrongDraw,
                weight: 1.0,
              ),
            );
          }
        }
      }
    }

    final priorProbs = _normalizeCategoryProbs(entries);
    final updateSteps = <BayesianUpdateStep>[];

    // 2. 逐個觀察到嘅對手行動做貝氏更新：Posterior ∝ Prior × Likelihood(action | hand)
    final streetParticipants = <PokerStreet, Set<int>>{};
    for (final a in actions) {
      (streetParticipants[a.street] ??= <int>{}).add(a.seat);
    }
    final checkedFlop = oppActions.any(
      (a) => a.street == PokerStreet.flop && a.type == PokerActionType.actCheck,
    );

    for (final act in oppActions) {
      if (act.type == PokerActionType.actFold) continue;
      final beforeProbs = _normalizeCategoryProbs(entries);
      final isMultiway = (streetParticipants[act.street]?.length ?? 2) >= 3;
      final isDelayedStab =
          checkedFlop && act.street == PokerStreet.turn && act.type == PokerActionType.actBet;
      // 檢查喺此行動前本街是否已有人下注＋平跟（夾心冷跟）
      var priorBets = 0;
      var priorCallsAfterBet = 0;
      for (final a in actions) {
        if (identical(a, act)) break;
        if (a.street != act.street) continue;
        if (a.type == PokerActionType.actBet ||
            a.type == PokerActionType.actRaise ||
            a.type == PokerActionType.actAllIn) {
          priorBets++;
        } else if (a.type == PokerActionType.actCall && priorBets > 0) {
          priorCallsAfterBet++;
        }
      }
      final isColdCall = act.type == PokerActionType.actCall &&
          isMultiway &&
          (priorBets >= 1 || priorCallsAfterBet >= 1);

      for (final p in entries) {
        final lk = act.street == PokerStreet.preflop
            ? _preflopLikelihood(p, act, archetype, bigBlind)
            : _postflopLikelihood(
                p,
                act,
                archetype,
                isMultiway: isMultiway,
                isDelayedStab: isDelayedStab,
                isColdCall: isColdCall,
              );
        p.weight *= lk;
      }

      // 防止數值下溢
      final sumW = entries.fold<double>(0.0, (s, e) => s + e.weight);
      if (sumW > 1e-12) {
        for (final p in entries) {
          p.weight /= sumW;
        }
      }

      final afterProbs = _normalizeCategoryProbs(entries);
      updateSteps.add(
        BayesianUpdateStep(
          street: act.street,
          actionSummary: act.summary,
          valueBeforePct: ((beforeProbs[RangeReadGuess.value] ?? 0) * 100).round(),
          valueAfterPct: ((afterProbs[RangeReadGuess.value] ?? 0) * 100).round(),
          bluffAfterPct: ((afterProbs[RangeReadGuess.bluff] ?? 0) * 100).round(),
        ),
      );
    }

    final posteriorProbs = _normalizeCategoryProbs(entries);

    // 3. 彙總 169 種手牌類別嘅後驗機率分佈
    final classTotals = <String, double>{};
    var totalW = 0.0;
    for (final p in entries) {
      classTotals[p.handClass] = (classTotals[p.handClass] ?? 0.0) + p.weight;
      totalW += p.weight;
    }
    final safeTotal = totalW <= 1e-12 ? 1.0 : totalW;
    final classPosteriors = <String, double>{
      for (final e in classTotals.entries) e.key: e.value / safeTotal,
    };

    final sortedClasses = classPosteriors.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topHandClasses = [
      for (final e in sortedClasses.take(6)) (e.key, e.value),
    ];

    // 4. 計算最可能牌類與貝氏因子 (Bayes Factor)
    RangeReadGuess bestCat = RangeReadGuess.value;
    var bestProb = -1.0;
    for (final c in RangeReadGuess.values) {
      final pr = posteriorProbs[c] ?? 0.0;
      if (pr > bestProb) {
        bestProb = pr;
        bestCat = c;
      }
    }

    final valueBf = _bayesFactor(
      priorProbs[RangeReadGuess.value] ?? 0.25,
      posteriorProbs[RangeReadGuess.value] ?? 0.25,
    );
    final bluffBf = _bayesFactor(
      priorProbs[RangeReadGuess.bluff] ?? 0.25,
      posteriorProbs[RangeReadGuess.bluff] ?? 0.25,
    );

    return BayesianRangeReport(
      targetSeat: targetSeat,
      targetName: targetName,
      position: position,
      archetype: archetype,
      priorProbs: priorProbs,
      posteriorProbs: posteriorProbs,
      mostLikelyCategory: bestCat,
      confidencePercent: (bestProb * 100).round().clamp(0, 100),
      valueBayesFactor: valueBf,
      bluffBayesFactor: bluffBf,
      classPosteriors: classPosteriors,
      topHandClasses: topHandClasses,
      updateSteps: updateSteps,
      observedActionCount: updateSteps.length,
    );
  }

  /// 攤牌／完局後評估貝氏推斷結果，用來驗證模型真實準確度。
  static BayesianHandEvaluation evaluateAgainstActual({
    required BayesianRangeReport report,
    required List<int> actualHole,
    required List<int> board,
  }) {
    final actualCat = classifyCombo(actualHole, board);
    final actualCls = actualHole.length == 2
        ? PokerCard.handClassOf(actualHole[0], actualHole[1])
        : '??';
    final cardsLabel = actualHole.map(PokerCard.label).join(' ');

    final sortedCats = report.posteriorProbs.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top1Hit =
        sortedCats.isNotEmpty && sortedCats.first.key == actualCat;
    final top2Hit =
        sortedCats.take(2).any((e) => e.key == actualCat);

    // 4-class Brier score: sum((p_i - y_i)^2)
    var brier = 0.0;
    for (final c in RangeReadGuess.values) {
      final p = report.posteriorProbs[c] ?? 0.0;
      final y = c == actualCat ? 1.0 : 0.0;
      final diff = p - y;
      brier += diff * diff;
    }

    final rankedClasses = report.classPosteriors.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    var rank = rankedClasses.length;
    for (var i = 0; i < rankedClasses.length; i++) {
      if (rankedClasses[i].key == actualCls) {
        rank = i + 1;
        break;
      }
    }

    return BayesianHandEvaluation(
      targetSeat: report.targetSeat,
      targetName: report.targetName,
      actualCardsLabel: cardsLabel,
      actualHandClass: actualCls,
      actualCategory: actualCat,
      predictedCategory: report.mostLikelyCategory,
      actualCategoryPosterior: report.posteriorProbs[actualCat] ?? 0.0,
      top1Hit: top1Hit,
      top2Hit: top2Hit,
      brierScore: brier,
      actualClassRank: rank,
      totalActiveClasses: rankedClasses.length,
      inTop30Classes: rank <= 30,
    );
  }

  static BayesianCalibrationSummary summarize(
    List<BayesianHandEvaluation> evals,
  ) {
    if (evals.isEmpty) {
      return const BayesianCalibrationSummary(
        totalEvaluations: 0,
        top1Hits: 0,
        top2Hits: 0,
        top30ClassHits: 0,
        avgBrierScore: 0.75,
        avgActualPosterior: 0.25,
      );
    }
    var t1 = 0;
    var t2 = 0;
    var t30 = 0;
    var brierSum = 0.0;
    var postSum = 0.0;
    for (final e in evals) {
      if (e.top1Hit) t1++;
      if (e.top2Hit) t2++;
      if (e.inTop30Classes) t30++;
      brierSum += e.brierScore;
      postSum += e.actualCategoryPosterior;
    }
    final n = evals.length;
    return BayesianCalibrationSummary(
      totalEvaluations: n,
      top1Hits: t1,
      top2Hits: t2,
      top30ClassHits: t30,
      avgBrierScore: brierSum / n,
      avgActualPosterior: postSum / n,
    );
  }

  static double _preflopLikelihood(
    _ComboParticle p,
    PokerActionRecord act,
    PokerArchetype archetype,
    int bigBlind,
  ) {
    final inRange = p.openWeight >= 0.35;
    final facedBigRaise = act.toCallBefore >= bigBlind * 4;
    final isSuitedAce =
        p.handClass.startsWith('A') && p.handClass.endsWith('s');

    if (act.type == PokerActionType.actCheck) {
      // 大盲免跟過牌：超強牌多數會加注，其餘多數過牌
      if (p.preScore >= 76) return 0.12;
      if (archetype == PokerArchetype.looseAgg) return 0.65;
      return 0.90;
    }

    if (act.type == PokerActionType.actRaise ||
        act.type == PokerActionType.actBet ||
        act.type == PokerActionType.actAllIn) {
      if (act.toCallBefore == 0) {
        if (p.preScore >= 76) return 0.90;
        if (archetype == PokerArchetype.looseAgg) return 0.35;
        return 0.08;
      }
      if (p.preScore >= 84) return 0.92;
      if (p.preScore >= 74 && !facedBigRaise) return 0.65;
      if (archetype == PokerArchetype.looseAgg &&
          isSuitedAce &&
          !facedBigRaise) {
        return 0.38;
      }
      return 0.04;
    }

    if (act.type == PokerActionType.actCall) {
      if (p.preScore >= 84 && !facedBigRaise) return 0.12; // 強牌通常 3-Bet
      if (inRange &&
          (!facedBigRaise ||
              p.preScore >= 68 ||
              archetype == PokerArchetype.station)) {
        return 0.85;
      }
      if (p.openWeight > 0.05) return 0.28;
      return archetype == PokerArchetype.station ? 0.15 : 0.04;
    }

    return 0.5;
  }

  static double _postflopLikelihood(
    _ComboParticle p,
    PokerActionRecord act,
    PokerArchetype archetype, {
    bool isMultiway = false,
    bool isDelayedStab = false,
    bool isColdCall = false,
  }) {
    final bluffRate = switch (archetype) {
      PokerArchetype.looseAgg => 0.44,
      PokerArchetype.balanced => 0.24,
      PokerArchetype.tightAgg => 0.14,
      PokerArchetype.station => 0.08,
    };
    final isRiver = act.street == PokerStreet.river;
    final potRatio = act.potBefore > 0 && act.toCallBefore > 0
        ? act.toCallBefore / act.potBefore
        : act.betToPotRatio;

    if (act.type == PokerActionType.actBet) {
      if (isDelayedStab) {
        // 翻牌過牌後轉牌領打：聽牌半詐糊與慢打成牌比例均顯著上升，避免把純聽牌誤判成單純價值強牌
        if (p.isMonster) return 0.78;
        if (p.isStrongTop) return 0.68;
        if (p.hasStrongDraw && !isRiver) return 0.84;
        if (p.category == RangeReadGuess.draw && !isRiver) return 0.56;
        if (p.category == RangeReadGuess.medium) return 0.24;
        return (bluffRate * 0.95).clamp(0.10, 0.48);
      }
      if (p.isMonster) return 0.90;
      if (p.isStrongTop) return 0.76;
      if (p.hasStrongDraw && !isRiver) return 0.74;
      if (p.category == RangeReadGuess.medium) return 0.16;
      return bluffRate.clamp(0.08, 0.55);
    }

    if (act.type == PokerActionType.actCheck) {
      // 多人底池翻牌／轉牌過牌埋伏兩對或暗三比單挑常見得多，避免過度壓扁 isMonster 導致河牌過牌加注後仍誤判
      if (p.isMonster) return isMultiway ? 0.28 : 0.12;
      if (p.isStrongTop) return isMultiway ? 0.38 : 0.24;
      if (p.hasStrongDraw && !isRiver) return isMultiway ? 0.42 : 0.30;
      if (p.category == RangeReadGuess.medium) return 0.84;
      return (1.0 - bluffRate).clamp(0.45, 0.92);
    }

    if (act.type == PokerActionType.actRaise ||
        act.type == PokerActionType.actAllIn) {
      // 河牌加注／過牌加注高度偏向超強價值牌
      if (p.isMonster) return isRiver ? 0.82 : 0.70;
      if (p.hasStrongDraw &&
          !isRiver &&
          archetype == PokerArchetype.looseAgg) {
        return 0.32;
      }
      if (p.isStrongTop) return isRiver ? 0.18 : 0.20;
      if (p.category == RangeReadGuess.medium) return 0.08;
      return archetype == PokerArchetype.looseAgg ? 0.16 : 0.08;
    }

    if (act.type == PokerActionType.actCall) {
      if (isColdCall) {
        // 多人底池夾心冷跟：大幅壓縮空氣詐糊，集中於成牌（頂對／兩對／中對）與強聽牌
        if (p.isMonster) return 0.52;
        if (p.isStrongTop) return 0.88;
        if (p.hasStrongDraw && !isRiver) return 0.84;
        if (p.category == RangeReadGuess.medium) return 0.62;
        return archetype == PokerArchetype.station ? 0.18 : 0.08;
      }
      if (p.isMonster) return 0.38;
      if (p.isStrongTop) return 0.86;
      if (p.hasStrongDraw && !isRiver && potRatio <= 1.1) {
        return archetype == PokerArchetype.looseAgg ? 0.70 : 0.85;
      }
      if (p.category == RangeReadGuess.draw && !isRiver) return 0.44;
      if (p.category == RangeReadGuess.medium) {
        return (potRatio <= 0.65 || archetype == PokerArchetype.station)
            ? 0.82
            : 0.18;
      }
      return archetype == PokerArchetype.station ? 0.18 : 0.08;
    }

    return 0.5;
  }

  static Map<RangeReadGuess, double> _normalizeCategoryProbs(
    List<_ComboParticle> entries,
  ) {
    final sums = {
      for (final c in RangeReadGuess.values) c: 0.0,
    };
    var total = 0.0;
    for (final p in entries) {
      sums[p.category] = (sums[p.category] ?? 0.0) + p.weight;
      total += p.weight;
    }
    if (total <= 1e-12) {
      return {for (final c in RangeReadGuess.values) c: 0.25};
    }
    return {for (final e in sums.entries) e.key: e.value / total};
  }

  static double _bayesFactor(double prior, double posterior) {
    final p0 = prior.clamp(0.01, 0.99);
    final p1 = posterior.clamp(0.01, 0.99);
    final priorOdds = p0 / (1.0 - p0);
    final postOdds = p1 / (1.0 - p1);
    return (postOdds / priorOdds).clamp(0.05, 25.0);
  }
}

class _ComboParticle {
  _ComboParticle({
    required this.handClass,
    required this.category,
    required this.preScore,
    required this.openWeight,
    required this.isMonster,
    required this.isStrongTop,
    required this.hasStrongDraw,
    required this.weight,
  });

  final String handClass;
  final RangeReadGuess category;
  final double preScore;
  final double openWeight;
  final bool isMonster;
  final bool isStrongTop;
  final bool hasStrongDraw;
  double weight;
}
