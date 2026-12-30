import 'dart:math' as math;

import 'poker_card.dart';

/// 德州撲克街道。
enum PokerStreet {
  preflop('翻牌前'),
  flop('翻牌'),
  turn('轉牌'),
  river('河牌'),
  showdown('攤牌');

  const PokerStreet(this.label);
  final String label;
}

/// 6-Max / 單挑位置。
enum PokerPosition {
  posUtg('UTG', '槍口位', 0),
  posHj('HJ', '劫位', 1),
  posCo('CO', '關煞位', 2),
  posBtn('BTN', '莊位', 3),
  posSb('SB', '小盲', 4),
  posBb('BB', '大盲', 5);

  const PokerPosition(this.shortLabel, this.zhLabel, this.order);
  final String shortLabel;
  final String zhLabel;
  final int order;
}

/// AI 對手打法原型（用來練習分辨唔同風格對手嘅範圍同詐糊頻率）。
enum PokerArchetype {
  balanced('GTO平衡', 'GTO', '價值與詐糊按底池比例平衡，難以單靠固定套路剝削。'),
  tightAgg('緊兇TAG', 'TAG', '翻牌前緊、翻牌後偏價值下注；河牌大注通常牌力偏強。'),
  looseAgg('鬆兇詐糊', 'LAG', '開池寬、持續下注與多街半詐糊／純詐糊頻率高，適合抓詐糊。'),
  station('跟注站', '跟注', '極少棄牌、很少大注詐糊；對佢宜多打薄價值、少純詐糊。');

  const PokerArchetype(this.label, this.shortTag, this.description);
  final String label;
  final String shortTag;
  final String description;
}

enum PokerActionType {
  actFold('棄牌'),
  actCheck('過牌'),
  actCall('跟注'),
  actBet('下注'),
  actRaise('加注'),
  actAllIn('All-in');

  const PokerActionType(this.label);
  final String label;
}

class PokerActionRecord {
  const PokerActionRecord({
    required this.street,
    required this.seat,
    required this.playerName,
    required this.position,
    required this.type,
    this.amount = 0,
    this.potBefore = 0,
    this.toCallBefore = 0,
  });

  final PokerStreet street;
  final int seat;
  final String playerName;
  final PokerPosition position;
  final PokerActionType type;
  final int amount;
  final int potBefore;
  final int toCallBefore;

  double get betToPotRatio =>
      potBefore > 0 && amount > 0 ? amount / potBefore : 0.0;

  String get summary {
    if (amount > 0) {
      final pct = potBefore > 0 ? ' (${(betToPotRatio * 100).round()}%池)' : '';
      return '${type.label} $amount$pct';
    }
    return type.label;
  }

  Map<String, dynamic> toJson() => {
        'street': street.name,
        'seat': seat,
        'playerName': playerName,
        'position': position.name,
        'type': type.name,
        'amount': amount,
        'potBefore': potBefore,
        'toCallBefore': toCallBefore,
      };
}

/// 玩家互動猜測對手範圍選項。
enum RangeReadGuess {
  value('偏價值強牌（頂對以上／成牌）'),
  draw('聽牌半詐糊（同花／順子聽牌）'),
  bluff('純詐糊／空氣牌'),
  medium('中等攤牌牌力（控池抓雞）');

  const RangeReadGuess(this.label);
  final String label;
}

/// 對手範圍分析報告（13×13 矩陣權重 + 價值／聽牌／詐糊拆解 + 最可能手牌）。
class OpponentRangeReport {
  const OpponentRangeReport({
    required this.targetName,
    required this.position,
    required this.archetype,
    required this.matrixWeights,
    required this.rangePercent,
    required this.valuePercent,
    required this.drawPercent,
    required this.bluffPercent,
    required this.topHoldings,
    required this.clues,
  });

  final String targetName;
  final PokerPosition position;
  final PokerArchetype archetype;
  final Map<String, double> matrixWeights;
  final int rangePercent;
  final int valuePercent;
  final int drawPercent;
  final int bluffPercent;
  final List<String> topHoldings;
  final List<String> clues;
}

/// GTO 策略與抓詐糊分析。
class GtoDecisionReport {
  const GtoDecisionReport({
    required this.recommendedAction,
    required this.recommendedSizingLabel,
    required this.potOddsPercent,
    required this.mdfPercent,
    required this.heroEquityPercent,
    required this.bluffCatchVerdict,
    required this.blockerNote,
    required this.actionFrequencies,
    required this.explanation,
  });

  final PokerActionType recommendedAction;
  final String recommendedSizingLabel;
  final int potOddsPercent;
  final int mdfPercent;
  final int heroEquityPercent;
  final String bluffCatchVerdict;
  final String blockerNote;
  final Map<String, int> actionFrequencies;
  final String explanation;
}

/// 13×13 範圍矩陣與起手牌強度評分工具。
class PokerRangeModel {
  static const List<int> matrixRanks = [12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0];

  static String cellLabel(int row, int col) {
    final r1 = matrixRanks[row];
    final r2 = matrixRanks[col];
    if (row == col) {
      return '${PokerCard.rankChars[r1]}${PokerCard.rankChars[r2]}';
    }
    if (row < col) {
      return '${PokerCard.rankChars[r1]}${PokerCard.rankChars[r2]}s';
    }
    return '${PokerCard.rankChars[r2]}${PokerCard.rankChars[r1]}o';
  }

  /// 0 到 100 起手牌綜合強度分，用於翻牌前開池與範圍過濾。
  static double preflopScore(String handClass) {
    final r1 = PokerCard.rankChars.indexOf(handClass[0]);
    final r2 = PokerCard.rankChars.indexOf(handClass[1]);
    final suited = handClass.length == 3 && handClass[2] == 's';
    final isPair = r1 == r2;

    if (isPair) {
      return (54.0 + r1 * 3.85).clamp(50.0, 100.0);
    }
    final hi = math.max(r1, r2);
    final lo = math.min(r1, r2);
    final gap = hi - lo;
    var score = hi * 4.5 + lo * 2.2;
    if (suited) score += 10.5;
    if (gap == 1) {
      score += 6.5;
    } else if (gap == 2) {
      score += 3.5;
    } else if (gap == 3) {
      score += 1.0;
    } else if (gap >= 5) {
      score -= 5.0;
    }
    if (hi == 12 && suited) score += 7.0;
    if (hi == 12 && lo >= 9) score += 6.0;
    if (hi == 11 && lo >= 9) score += 4.5;
    return score.clamp(5.0, 95.0);
  }

  /// 位置＋打法風格嘅翻牌前基準範圍（169 格權重）。
  static Map<String, double> preflopRange({
    required PokerPosition position,
    required PokerArchetype archetype,
    bool isHeadsUp = false,
  }) {
    double cutoff = isHeadsUp
        ? (position == PokerPosition.posBtn ? 26.0 : 32.0)
        : switch (position) {
            PokerPosition.posUtg => 63.0,
            PokerPosition.posHj => 56.0,
            PokerPosition.posCo => 47.0,
            PokerPosition.posBtn => 34.0,
            PokerPosition.posSb => 40.0,
            PokerPosition.posBb => 36.0,
          };

    cutoff += switch (archetype) {
      PokerArchetype.balanced => 0.0,
      PokerArchetype.tightAgg => 6.0,
      PokerArchetype.looseAgg => -10.0,
      PokerArchetype.station => -12.0,
    };

    final weights = <String, double>{};
    for (var r = 0; r < 13; r++) {
      for (var c = 0; c < 13; c++) {
        final cls = cellLabel(r, c);
        final s = preflopScore(cls);
        if (s >= cutoff + 4) {
          weights[cls] = 1.0;
        } else if (s >= cutoff - 4) {
          weights[cls] = ((s - (cutoff - 4)) / 8.0).clamp(0.15, 0.9);
        } else {
          weights[cls] = 0.0;
        }
      }
    }
    return weights;
  }

  /// 展開某個手牌類別成具體兩張牌組合，自動排除死牌（Hero 手牌＋公共牌）。
  static List<(int, int)> combosForClass(String handClass, Set<int> deadCards) {
    final r1 = PokerCard.rankChars.indexOf(handClass[0]);
    final r2 = PokerCard.rankChars.indexOf(handClass[1]);
    final out = <(int, int)>[];
    if (r1 == r2) {
      for (var s1 = 0; s1 < 4; s1++) {
        for (var s2 = s1 + 1; s2 < 4; s2++) {
          final c1 = PokerCard.make(r1, s1);
          final c2 = PokerCard.make(r2, s2);
          if (!deadCards.contains(c1) && !deadCards.contains(c2)) {
            out.add((c1, c2));
          }
        }
      }
      return out;
    }
    final suited = handClass.length == 3 && handClass[2] == 's';
    for (var s1 = 0; s1 < 4; s1++) {
      for (var s2 = 0; s2 < 4; s2++) {
        if (suited && s1 != s2) continue;
        if (!suited && s1 == s2) continue;
        final c1 = PokerCard.make(r1, s1);
        final c2 = PokerCard.make(r2, s2);
        if (!deadCards.contains(c1) && !deadCards.contains(c2)) {
          out.add((c1, c2));
        }
      }
    }
    return out;
  }
}

/// 即時公開資訊範圍推算＋詐糊辨認＋GTO 決策顧問（絕不偷睇對手底牌）。
class GtoRangeAdvisor {
  static OpponentRangeReport estimateOpponentRange({
    required int targetSeat,
    required String targetName,
    required PokerPosition position,
    required PokerArchetype archetype,
    required List<PokerActionRecord> actions,
    required List<int> board,
    required List<int> heroHole,
    bool isHeadsUp = false,
  }) {
    final weights = PokerRangeModel.preflopRange(
      position: position,
      archetype: archetype,
      isHeadsUp: isHeadsUp,
    );
    final dead = <int>{...heroHole, ...board};
    final oppActions = actions.where((a) => a.seat == targetSeat).toList();
    final clues = <String>[
      '${position.shortLabel}（${position.zhLabel}）起手基準 + ${archetype.label} 風格。',
    ];

    final preActions =
        oppActions.where((a) => a.street == PokerStreet.preflop).toList();
    final preRaiseCount = preActions
        .where((a) =>
            a.type == PokerActionType.actRaise ||
            a.type == PokerActionType.actBet ||
            a.type == PokerActionType.actAllIn)
        .length;
    final preCallOnly = preRaiseCount == 0 &&
        preActions.any((a) => a.type == PokerActionType.actCall);

    if (preRaiseCount >= 2) {
      clues.add('翻牌前 3-Bet／再加注：範圍兩極化為頂級強牌（QQ+、AK）加少量同花 A 阻擋牌詐糊。');
      for (final k in weights.keys.toList()) {
        final s = PokerRangeModel.preflopScore(k);
        if (s >= 82) {
          weights[k] = 1.0;
        } else if (k.startsWith('A') &&
            k.endsWith('s') &&
            archetype != PokerArchetype.station) {
          weights[k] = (weights[k]! * 0.55).clamp(0.0, 1.0);
        } else {
          weights[k] = weights[k]! * 0.12;
        }
      }
    } else if (preRaiseCount == 1) {
      clues.add('翻牌前主動加注開池：保留位置開池範圍，高牌與同花連張比例上升。');
      for (final k in weights.keys.toList()) {
        final s = PokerRangeModel.preflopScore(k);
        if (s < 42 && archetype != PokerArchetype.looseAgg) {
          weights[k] = weights[k]! * 0.35;
        }
      }
    } else if (preCallOnly) {
      clues.add('翻牌前平跟入池：超頂級牌（AA、KK、QQ）封頂機會高，偏重中對子、同花連張及中等高牌。');
      for (final k in weights.keys.toList()) {
        final s = PokerRangeModel.preflopScore(k);
        if (s >= 90) {
          weights[k] = weights[k]! * 0.25;
        }
      }
    }

    final postActions =
        oppActions.where((a) => a.street != PokerStreet.preflop).toList();
    var bigBetCount = 0;
    var passiveCheckCount = 0;
    for (final a in postActions) {
      if (a.type == PokerActionType.actBet ||
          a.type == PokerActionType.actRaise ||
          a.type == PokerActionType.actAllIn) {
        if (a.betToPotRatio >= 0.65 || a.type == PokerActionType.actAllIn) {
          bigBetCount++;
        }
      } else if (a.type == PokerActionType.actCheck) {
        passiveCheckCount++;
      }
    }

    if (board.isNotEmpty) {
      if (bigBetCount >= 2) {
        clues.add(
          archetype == PokerArchetype.looseAgg
              ? '多街重注施壓（≥65% 底池）：LAG 對手兩極化，既有兩對／三條，亦混入高比例錯失聽牌詐糊。'
              : '多街重注施壓（≥65% 底池）：範圍高度兩極化，價值牌（頂對強踢腳／兩對／暗三）與半詐糊聽牌為主。',
        );
      } else if (bigBetCount == 1) {
        clues.add('翻牌後有重注／加注：淘汰弱中對與無關垃圾牌，集中於價值與聽牌／阻擋牌詐糊。');
      } else if (passiveCheckCount >= 1 && bigBetCount == 0) {
        clues.add('翻牌後偏被動過牌／跟注：超強成牌比例下降，多為中對、弱頂對、控池牌或放棄牌。');
      }
    }

    double valueWeight = 0;
    double drawWeight = 0;
    double totalComboWeight = 0;
    final bucketWeights = <String, double>{};

    final bluffTendency = switch (archetype) {
      PokerArchetype.looseAgg => 1.55,
      PokerArchetype.balanced => 1.0,
      PokerArchetype.tightAgg => 0.62,
      PokerArchetype.station => 0.35,
    };

    for (final entry in weights.entries.toList()) {
      final cls = entry.key;
      final baseW = entry.value;
      if (baseW <= 0.02) continue;
      final combos = PokerRangeModel.combosForClass(cls, dead);
      if (combos.isEmpty) {
        weights[cls] = 0.0;
        continue;
      }

      if (board.isEmpty) {
        final s = PokerRangeModel.preflopScore(cls);
        final w = baseW * combos.length;
        totalComboWeight += w;
        if (s >= 76) {
          valueWeight += w;
          bucketWeights['強高牌／大對子'] = (bucketWeights['強高牌／大對子'] ?? 0) + w;
        } else if (cls.endsWith('s')) {
          drawWeight += w;
          bucketWeights['同花連張／同花 A'] = (bucketWeights['同花連張／同花 A'] ?? 0) + w;
        } else {
          bucketWeights['中等對子／雜色高牌'] = (bucketWeights['中等對子／雜色高牌'] ?? 0) + w;
        }
        continue;
      }

      double classNewWeightSum = 0;
      for (final (c1, c2) in combos) {
        final hole = [c1, c2];
        final eval = PokerHandEvaluator.evaluate([...hole, ...board]);
        final draw = DrawProfile.analyze(hole, board);
        final rel = PokerHandEvaluator.relativeStrengthLabel(hole, board);

        final isStrongValue = eval.category.rankValue >=
                HandRankCategory.twoPair.rankValue ||
            rel.contains('頂對') ||
            rel.contains('超對');
        final isMediumShowdown = !isStrongValue &&
            eval.category == HandRankCategory.onePair;
        final isDraw = !isStrongValue && draw.hasAnyDraw;

        var mult = 1.0;
        if (postActions.isNotEmpty) {
          final lastAct = postActions.last;
          final aggressive = lastAct.type == PokerActionType.actBet ||
              lastAct.type == PokerActionType.actRaise ||
              lastAct.type == PokerActionType.actAllIn;
          final big = lastAct.betToPotRatio >= 0.65 ||
              lastAct.type == PokerActionType.actAllIn;

          if (aggressive) {
            if (isStrongValue) {
              mult = big ? 1.35 : 1.15;
            } else if (isDraw) {
              mult = (big ? 0.95 : 1.05) * bluffTendency;
            } else if (isMediumShowdown) {
              mult = big ? 0.28 : 0.65;
            } else {
              mult = (big ? 0.42 : 0.35) * bluffTendency;
            }
          } else if (lastAct.type == PokerActionType.actCall) {
            if (isStrongValue) {
              mult = 0.85;
            } else if (isMediumShowdown || isDraw) {
              mult = 1.15;
            } else {
              mult = archetype == PokerArchetype.station ? 0.55 : 0.18;
            }
          } else if (lastAct.type == PokerActionType.actCheck) {
            if (eval.category.rankValue >= HandRankCategory.twoPair.rankValue) {
              mult = 0.35;
            } else if (isMediumShowdown) {
              mult = 1.15;
            } else {
              mult = 0.75;
            }
          }
        }

        final w = (baseW * mult).clamp(0.0, 1.0);
        classNewWeightSum += w;
        totalComboWeight += w;

        if (isStrongValue) {
          valueWeight += w;
          final key = eval.category.rankValue >= HandRankCategory.twoPair.rankValue
              ? '兩對／三條／順花等超強牌'
              : '頂對／超對';
          bucketWeights[key] = (bucketWeights[key] ?? 0) + w;
        } else if (isDraw) {
          drawWeight += w;
          bucketWeights['聽牌半詐糊（同花／順子）'] =
              (bucketWeights['聽牌半詐糊（同花／順子）'] ?? 0) + w;
        } else if (isMediumShowdown) {
          valueWeight += w * 0.45;
          bucketWeights['中對／底對（攤牌價值）'] =
              (bucketWeights['中對／底對（攤牌價值）'] ?? 0) + w;
        } else {
          bucketWeights['高牌／空氣詐糊'] =
              (bucketWeights['高牌／空氣詐糊'] ?? 0) + w;
        }
      }
      weights[cls] = (classNewWeightSum / combos.length).clamp(0.0, 1.0);
    }

    final safeTotal = totalComboWeight <= 0.001 ? 1.0 : totalComboWeight;
    var valPct = ((valueWeight / safeTotal) * 100).round();
    var drwPct = ((drawWeight / safeTotal) * 100).round();
    var blfPct = (100 - valPct - drwPct).clamp(0, 100);
    if (valPct + drwPct > 100) {
      valPct = (valPct * 100 / (valPct + drwPct)).round();
      drwPct = 100 - valPct;
      blfPct = 0;
    }

    final rangePct = ((totalComboWeight / 1326.0) * 100).round().clamp(1, 100);

    final sortedBuckets = bucketWeights.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topHoldings = [
      for (final b in sortedBuckets.take(4))
        '${b.key}（約 ${((b.value / safeTotal) * 100).round()}%）',
    ];

    return OpponentRangeReport(
      targetName: targetName,
      position: position,
      archetype: archetype,
      matrixWeights: weights,
      rangePercent: rangePct,
      valuePercent: valPct,
      drawPercent: drwPct,
      bluffPercent: blfPct,
      topHoldings: topHoldings,
      clues: clues,
    );
  }

  /// 計算 GTO 決策建議、底池賠率、MDF 防禦底線、阻擋牌分析與抓詐糊判斷。
  static GtoDecisionReport advise({
    required List<int> heroHole,
    required List<int> board,
    required PokerStreet street,
    required PokerPosition heroPosition,
    required int pot,
    required int toCall,
    required int heroStack,
    required OpponentRangeReport opponentRange,
    int activePlayersCount = 2,
    int streetAggressorsCount = 1,
    int streetCallersCount = 0,
    int bigBlind = 2,
  }) {
    final defenders = math.max(1, activePlayersCount - 1);
    final potOdds = toCall > 0 ? ((toCall / (pot + toCall)) * 100).round() : 0;
    final potBeforeBet = math.max(1, pot - toCall);
    final huMdf = toCall > 0
        ? (potBeforeBet / (potBeforeBet + toCall)).clamp(0.10, 0.95)
        : 1.0;
    // 多人底池防衛責任由其餘 (N-1) 家分擔：每家實際 MDF = 1 - (1 - huMdf)^(1 / defenders)
    final mdf = toCall > 0
        ? ((1.0 - math.pow(1.0 - huMdf, 1.0 / defenders)) * 100)
            .round()
            .clamp(10, 95)
        : 100;

    final rawHeroEquity = _estimateHeroEquity(
      heroHole: heroHole,
      board: board,
      opponentWeights: opponentRange.matrixWeights,
    );
    // 多人底池／面對多家進攻或夾心跟注時，1v1 原始勝率會高估，須按人數與進攻層級修正有效勝率
    final multiwayFactor = activePlayersCount > 2
        ? math.pow(0.86, activePlayersCount - 2).toDouble()
        : 1.0;
    final callerFactor = streetCallersCount > 0 && street != PokerStreet.preflop
        ? math.pow(0.90, streetCallersCount).toDouble()
        : 1.0;
    final aggressorFactor =
        streetAggressorsCount >= 2 && street != PokerStreet.preflop
            ? math.pow(0.82, streetAggressorsCount - 1).toDouble()
            : 1.0;
    final heroEquity = (rawHeroEquity *
            multiwayFactor *
            callerFactor *
            aggressorFactor)
        .round()
        .clamp(1, 99);

    final blockerNote = _analyzeBlockers(heroHole, board);
    final draw = DrawProfile.analyze(heroHole, board);
    final rel = PokerHandEvaluator.relativeStrengthLabel(heroHole, board);
    final eval = board.isEmpty
        ? PokerHandEvaluator.evaluate(heroHole)
        : PokerHandEvaluator.evaluate([...heroHole, ...board]);

    // ===== 翻牌前面對下注／平跟（以起手牌範圍＋勝率實現率 EQR 決策，唔套用翻後單挑 MDF） =====
    if (street == PokerStreet.preflop && toCall > 0 && heroHole.length >= 2) {
      final cls = PokerCard.handClassOf(heroHole[0], heroHole[1]);
      final score = PokerRangeModel.preflopScore(cls);
      final isPair = cls.length == 2;
      final isSuited = cls.endsWith('s');
      final openRange = PokerRangeModel.preflopRange(
        position: heroPosition,
        archetype: PokerArchetype.balanced,
        isHeadsUp: activePlayersCount <= 2,
      );
      final openW = openRange[cls] ?? 0.0;
      final facingBigReRaise =
          streetAggressorsCount >= 2 || toCall > bigBlind * 4;
      final facingOpenRaise = streetAggressorsCount >= 1 && !facingBigReRaise;

      if (facingBigReRaise) {
        if (score >= 82) {
          final isJam = heroStack <= toCall * 3;
          return GtoDecisionReport(
            recommendedAction:
                isJam ? PokerActionType.actAllIn : PokerActionType.actRaise,
            recommendedSizingLabel: isJam ? '4-Bet 全下' : '價值 4-Bet 2.3x–2.5x',
            potOddsPercent: potOdds,
            mdfPercent: mdf,
            heroEquityPercent: heroEquity,
            bluffCatchVerdict: '翻前頂級強牌（反加榨取價值）',
            blockerNote: blockerNote,
            actionFrequencies: const {'加注': 80, '跟注': 20, '棄牌': 0},
            explanation: '$cls 屬於翻前頂級範圍（強度 ${score.round()}/100），面對再加注應主動 4-Bet 或全下。',
          );
        }
        if (score >= 66 || (isPair && score >= 62 && heroPosition != PokerPosition.posSb)) {
          return GtoDecisionReport(
            recommendedAction: PokerActionType.actCall,
            recommendedSizingLabel: '跟注 $toCall（防守強牌範圍）',
            potOddsPercent: potOdds,
            mdfPercent: mdf,
            heroEquityPercent: heroEquity,
            bluffCatchVerdict: '翻前強牌防守（跟注睇翻牌）',
            blockerNote: blockerNote,
            actionFrequencies: const {'跟注': 75, '棄牌': 15, '加注': 10},
            explanation: '$cls 強度足夠對抗對手 3-Bet／4-Bet 範圍，建議穩健跟注控制底池。',
          );
        }
        return GtoDecisionReport(
          recommendedAction: PokerActionType.actFold,
          recommendedSizingLabel: '棄牌止損',
          potOddsPercent: potOdds,
          mdfPercent: mdf,
          heroEquityPercent: heroEquity,
          bluffCatchVerdict: '翻前棄牌（遠低於面對再加注防守門檻）',
          blockerNote: blockerNote,
          actionFrequencies: const {'棄牌': 100, '跟注': 0, '加注': 0},
          explanation:
              '面對 3-Bet／4-Bet 強範圍，$cls（強度 ${score.round()}/100）勝率實現率（EQR）極低，無位置或邊緣牌應果斷棄牌。',
        );
      }

      if (facingOpenRaise) {
        if (score >= 80) {
          final sizing = heroPosition == PokerPosition.posSb ||
                  heroPosition == PokerPosition.posBb
              ? '無位置 3-Bet 4x–4.5x'
              : '有位置 3-Bet 3x';
          return GtoDecisionReport(
            recommendedAction: PokerActionType.actRaise,
            recommendedSizingLabel: sizing,
            potOddsPercent: potOdds,
            mdfPercent: mdf,
            heroEquityPercent: heroEquity,
            bluffCatchVerdict: '翻前價值 3-Bet 手牌',
            blockerNote: blockerNote,
            actionFrequencies: const {'加注': 85, '跟注': 15, '棄牌': 0},
            explanation: '$cls 處於開池範圍頂端，建議以標準尺度（IP 3x／OOP 4x）做價值 3-Bet。',
          );
        }
        // SB 面對開池採緊縮「3-Bet 或棄牌」策略，避免無位置用弱同花（如 J2s）細碼 3-Bet 或平跟
        if (heroPosition == PokerPosition.posSb) {
          final playableSb = score >= 58 ||
              (cls.startsWith('A') && isSuited && score >= 52);
          if (playableSb) {
            return GtoDecisionReport(
              recommendedAction: PokerActionType.actRaise,
              recommendedSizingLabel: 'SB 3-Bet 4x–4.5x',
              potOddsPercent: potOdds,
              mdfPercent: mdf,
              heroEquityPercent: heroEquity,
              bluffCatchVerdict: 'SB 緊縮 3-Bet 範圍（唔宜平跟）',
              blockerNote: blockerNote,
              actionFrequencies: const {'加注': 75, '棄牌': 20, '跟注': 5},
              explanation:
                  'SB 無位置面對開池宜採 3-Bet 或棄牌，$cls 達標可做 4x 左右標準 3-Bet。',
            );
          }
          return GtoDecisionReport(
            recommendedAction: PokerActionType.actFold,
            recommendedSizingLabel: '棄牌止損',
            potOddsPercent: potOdds,
            mdfPercent: mdf,
            heroEquityPercent: heroEquity,
            bluffCatchVerdict: 'SB 翻前棄牌（弱牌無位置極難實現勝率）',
            blockerNote: blockerNote,
            actionFrequencies: const {'棄牌': 100, '跟注': 0, '加注': 0},
            explanation:
                'SB 無位置面對開池應緊縮範圍；$cls（強度 ${score.round()}/100）唔夠力 3-Bet，平跟亦會送極佳賠率俾 BB 擠壓，應直接棄牌。',
          );
        }
        // BB 憑收尾賠率可較寬防守，但垃圾雜色牌仍需棄牌
        if (heroPosition == PokerPosition.posBb) {
          final defendBb = score >= 44 ||
              (isSuited && potOdds <= 26 && score >= 30) ||
              (isPair && potOdds <= 30);
          if (defendBb) {
            return GtoDecisionReport(
              recommendedAction: PokerActionType.actCall,
              recommendedSizingLabel: 'BB 防守跟注 $toCall',
              potOddsPercent: potOdds,
              mdfPercent: mdf,
              heroEquityPercent: heroEquity,
              bluffCatchVerdict: 'BB 收尾賠率防守跟注',
              blockerNote: blockerNote,
              actionFrequencies: const {'跟注': 80, '棄牌': 15, '加注': 5},
              explanation:
                  '大盲位收尾行動只需 $potOdds% 賠率，$cls 具足夠可玩性與同花／對子潛力，標準防守跟注。',
            );
          }
          return GtoDecisionReport(
            recommendedAction: PokerActionType.actFold,
            recommendedSizingLabel: '棄牌止損',
            potOddsPercent: potOdds,
            mdfPercent: mdf,
            heroEquityPercent: heroEquity,
            bluffCatchVerdict: '翻前棄牌（垃圾牌 EQR 過低）',
            blockerNote: blockerNote,
            actionFrequencies: const {'棄牌': 100, '跟注': 0, '加注': 0},
            explanation:
                '$cls 缺乏同花或連張可玩性，就算大盲賠率看似平，翻後被壓制嚴重，GTO 應直接棄牌。',
          );
        }
        // 其他位置面對開池
        if (openW >= 0.45 || score >= 56) {
          return GtoDecisionReport(
            recommendedAction: PokerActionType.actCall,
            recommendedSizingLabel: '跟注 $toCall（可混入 3-Bet）',
            potOddsPercent: potOdds,
            mdfPercent: mdf,
            heroEquityPercent: heroEquity,
            bluffCatchVerdict: '翻前可玩牌（跟注或 3-Bet）',
            blockerNote: blockerNote,
            actionFrequencies: const {'跟注': 65, '加注': 25, '棄牌': 10},
            explanation: '$cls 處於 ${heroPosition.shortLabel} 面對開池嘅可玩範圍，可跟注或按對手風格 3-Bet。',
          );
        }
        return GtoDecisionReport(
          recommendedAction: PokerActionType.actFold,
          recommendedSizingLabel: '棄牌止損',
          potOddsPercent: potOdds,
          mdfPercent: mdf,
          heroEquityPercent: heroEquity,
          bluffCatchVerdict: '翻前棄牌（未達該位置防守門檻）',
          blockerNote: blockerNote,
          actionFrequencies: const {'棄牌': 100, '跟注': 0, '加注': 0},
          explanation:
              '$cls（強度 ${score.round()}/100）未達 ${heroPosition.shortLabel} 面對開池嘅進場門檻，應直接棄牌。',
        );
      }

      // 面對平跟入池（Limpers）：強牌／標準開池牌應隔離加注，垃圾牌（如 92o）即使賠率平亦應 100% 棄牌
      if (openW >= 0.55 || score >= 54) {
        return GtoDecisionReport(
          recommendedAction: PokerActionType.actRaise,
          recommendedSizingLabel: '隔離加注 3.5x–4x',
          potOddsPercent: potOdds,
          mdfPercent: mdf,
          heroEquityPercent: heroEquity,
          bluffCatchVerdict: '翻前隔離加注（Iso-Raise）',
          blockerNote: blockerNote,
          actionFrequencies: const {'加注': 85, '跟注': 15, '棄牌': 0},
          explanation: '$cls 明顯領先平跟範圍，建議主動隔離加注奪取主動權與底池。',
        );
      }
      if ((isSuited && score >= 42) || isPair) {
        return GtoDecisionReport(
          recommendedAction: PokerActionType.actCall,
          recommendedSizingLabel: '平跟 $toCall（投機牌睇翻牌）',
          potOddsPercent: potOdds,
          mdfPercent: mdf,
          heroEquityPercent: heroEquity,
          bluffCatchVerdict: '翻前投機牌平跟入池',
          blockerNote: blockerNote,
          actionFrequencies: const {'跟注': 70, '加注': 20, '棄牌': 10},
          explanation: '$cls 具同花／暗三隱含賠率，面對平跟可低成本入池睇翻牌。',
        );
      }
      return GtoDecisionReport(
        recommendedAction: PokerActionType.actFold,
        recommendedSizingLabel: '棄牌止損',
        potOddsPercent: potOdds,
        mdfPercent: mdf,
        heroEquityPercent: heroEquity,
        bluffCatchVerdict: '翻前棄牌（垃圾牌唔可因賠率平而硬入池）',
        blockerNote: blockerNote,
        actionFrequencies: const {'棄牌': 100, '跟注': 0, '加注': 0},
        explanation:
            '$cls 屬於垃圾牌（強度 ${score.round()}/100），就算底池賠率只需 $potOdds%，多人底池翻後勝率實現率（EQR）極低，GTO 100% 棄牌。',
      );
    }

    if (toCall > 0) {
      // 翻後防呆 1：面對「下注＋加注」（2+ 進攻者），純高牌無強聽牌（尤其河牌）一律果斷棄牌
      if (streetAggressorsCount >= 2 &&
          eval.category == HandRankCategory.highCard &&
          (!draw.hasStrongDraw || street == PokerStreet.river)) {
        return GtoDecisionReport(
          recommendedAction: PokerActionType.actFold,
          recommendedSizingLabel: '棄牌止損',
          potOddsPercent: potOdds,
          mdfPercent: mdf,
          heroEquityPercent: heroEquity,
          bluffCatchVerdict: '棄牌（面對下注＋加注，純高牌唔構成抓詐糊）',
          blockerNote: blockerNote,
          actionFrequencies: const {'棄牌': 100, '跟注': 0, '加注': 0},
          explanation:
              '本街已出現下注同再加注，對手範圍極度偏重成牌與強價值；你只握 $rel 且無強聽牌，應直接棄牌止損。',
        );
      }

      // 翻後防呆 2：3 人或以上多人底池面對「下注＋已有平跟」，純高牌無強聽牌應直接棄牌
      if (activePlayersCount >= 3 &&
          streetCallersCount >= 1 &&
          eval.category == HandRankCategory.highCard &&
          (!draw.hasStrongDraw || street == PokerStreet.river)) {
        return GtoDecisionReport(
          recommendedAction: PokerActionType.actFold,
          recommendedSizingLabel: '棄牌止損',
          potOddsPercent: potOdds,
          mdfPercent: mdf,
          heroEquityPercent: heroEquity,
          bluffCatchVerdict: '多人池棄牌（夾心平跟已大幅收窄對手範圍）',
          blockerNote: blockerNote,
          actionFrequencies: const {'棄牌': 95, '跟注': 5, '加注': 0},
          explanation:
              '$activePlayersCount 人底池入面已有人領打兼有人平跟，個人防守頻率（約 $mdf%）遠低於單挑；純高牌無聽牌容易承受逆向隱含賠率，應直接棄牌。',
        );
      }

      final edge = heroEquity - potOdds;
      final oppBluffHeavy = opponentRange.bluffPercent + opponentRange.drawPercent;

      String verdict;
      PokerActionType rec;
      String sizing = '跟注 $toCall';
      Map<String, int> freqs;
      String explain;

      if (heroEquity >= 68) {
        final raiseTargetDelta = math.max(toCall * 2, (pot * 0.75).round());
        final remainingAfterRaise = heroStack - raiseTargetDelta;
        final resultingPot = pot + raiseTargetDelta;
        final snapAllIn = heroStack > toCall &&
            remainingAfterRaise <= (resultingPot * 0.25).round();
        if (snapAllIn) {
          rec = PokerActionType.actAllIn;
          sizing = '直接全下（SPR < 0.25 避免留死籌碼）';
          freqs = const {'加注': 85, '跟注': 15, '棄牌': 0};
        } else if (heroStack > toCall * 2) {
          rec = PokerActionType.actRaise;
          sizing = '價值加注 2.5x–3x';
          freqs = const {'加注': 70, '跟注': 30, '棄牌': 0};
        } else {
          rec = PokerActionType.actCall;
          sizing = '跟注價值鎖定';
          freqs = const {'跟注': 80, '加注': 20, '棄牌': 0};
        }
        verdict = '強價值牌（領先對手範圍）';
        explain = switch (rec) {
          PokerActionType.actAllIn =>
            '你目前有效勝率約 $heroEquity% 遠高於底池賠率 $potOdds%（$rel），GTO 偏向直接全下收割價值（避免剩餘細碎死籌碼）。',
          PokerActionType.actRaise =>
            '你目前有效勝率約 $heroEquity% 遠高於底池賠率 $potOdds%（$rel），GTO 偏向加注榨取價值或慢打保護跟注範圍。',
          _ =>
            '你目前有效勝率約 $heroEquity% 遠高於底池賠率 $potOdds%（$rel），有效籌碼偏淺，GTO 建議跟注鎖定價值。',
        };
      } else if (edge >= 6) {
        rec = PokerActionType.actCall;
        verdict = oppBluffHeavy >= 35
            ? '標準抓詐糊（+EV 跟注）'
            : '正期望值跟注（勝率足夠）';
        freqs = draw.hasStrongDraw
            ? {'跟注': 65, '加注': 25, '棄牌': 10}
            : {'跟注': 80, '加注': 10, '棄牌': 10};
        explain =
            '底池賠率只需 $potOdds% 勝率，你對對手範圍有約 $heroEquity% 有效勝率${activePlayersCount >= 3 ? '（已計入 $activePlayersCount 人底池修正）' : ''}，且對手範圍含約 ${opponentRange.bluffPercent}% 純詐糊與 ${opponentRange.drawPercent}% 聽牌；對應個人防守線約 $mdf%，應穩健跟注。';
      } else if (edge >= -4) {
        final goodCatch = activePlayersCount <= 2 &&
            (opponentRange.bluffPercent >= 25 ||
                blockerNote.contains('有利抓詐糊')) &&
            eval.category != HandRankCategory.highCard;
        rec = goodCatch ? PokerActionType.actCall : PokerActionType.actFold;
        verdict = goodCatch
            ? '邊緣抓詐糊（GTO 混合偏跟）'
            : '邊緣位（GTO 混合偏棄）';
        freqs = goodCatch
            ? {'跟注': 60, '棄牌': 40, '加注': 0}
            : {'棄牌': 65, '跟注': 35, '加注': 0};
        explain =
            '有效勝率（$heroEquity%）接近底池賠率（$potOdds%），屬於 GTO 邊緣區間（個人防守線約 $mdf%）。${goodCatch ? '單挑場景下對手詐糊比例偏高或你握有有利阻擋牌，偏向跟注。' : '多人底池或對手價值密度較高，建議偏向棄牌保留籌碼。'}';
      } else {
        if (draw.hasStrongDraw &&
            street != PokerStreet.river &&
            heroStack > toCall * 2) {
          rec = PokerActionType.actCall;
          verdict = '聽牌隱含賠率跟注／半詐糊';
          freqs = {'跟注': 55, '加注': 25, '棄牌': 20};
          explain =
              '直接勝率 $heroEquity% 略低於賠率 $potOdds%，但你手握${draw.label}（約 ${draw.outs} 張補牌），計入隱含賠率可跟注或偶爾半詐糊加注。';
        } else {
          rec = PokerActionType.actFold;
          sizing = '棄牌止損';
          verdict = '棄牌（對手價值過重，不宜硬抓）';
          freqs = {'棄牌': 90, '跟注': 10, '加注': 0};
          explain =
              '你需要至少 $potOdds% 勝率先回本，但有效勝率只有約 $heroEquity%；對應個人防守線約 $mdf%，呢手牌屬於範圍底端，GTO 應該果斷棄牌。';
        }
      }

      return GtoDecisionReport(
        recommendedAction: rec,
        recommendedSizingLabel: sizing,
        potOddsPercent: potOdds,
        mdfPercent: mdf,
        heroEquityPercent: heroEquity,
        bluffCatchVerdict: verdict,
        blockerNote: blockerNote,
        actionFrequencies: freqs,
        explanation: explain,
      );
    }

    if (street == PokerStreet.preflop) {
      final cls = PokerCard.handClassOf(heroHole[0], heroHole[1]);
      final score = PokerRangeModel.preflopScore(cls);
      final openRange = PokerRangeModel.preflopRange(
        position: heroPosition,
        archetype: PokerArchetype.balanced,
      );
      final w = openRange[cls] ?? 0.0;
      if (w >= 0.5) {
        return GtoDecisionReport(
          recommendedAction: PokerActionType.actRaise,
          recommendedSizingLabel: '標準開池加注 2.5x BB',
          potOddsPercent: 0,
          mdfPercent: 100,
          heroEquityPercent: heroEquity,
          bluffCatchVerdict: '翻牌前 GTO 標準開池手牌',
          blockerNote: blockerNote,
          actionFrequencies: const {'加注': 90, '過牌': 10, '棄牌': 0},
          explanation:
              '$cls 在 ${heroPosition.shortLabel} 位屬於 GTO 開池範圍（強度 ${score.round()}/100），建議主動加注建立底池與位置優勢。',
        );
      }
      return GtoDecisionReport(
        recommendedAction: PokerActionType.actCheck,
        recommendedSizingLabel: '免費睇牌／控池',
        potOddsPercent: 0,
        mdfPercent: 100,
        heroEquityPercent: heroEquity,
        bluffCatchVerdict: '翻牌前邊緣牌（免加注）',
        blockerNote: blockerNote,
        actionFrequencies: const {'過牌': 80, '加注': 20, '棄牌': 0},
        explanation: '$cls 偏弱，現時無需跟注可直接免費過牌睇翻牌。',
      );
    }

    final texture = BoardTexture.analyze(board);
    if (heroEquity >= 65) {
      final sizingPct =
          texture.wetnessScore >= 0.55 ? '66%–75% 底池' : '33%–50% 底池';
      return GtoDecisionReport(
        recommendedAction: PokerActionType.actBet,
        recommendedSizingLabel: '價值下注 $sizingPct',
        potOddsPercent: 0,
        mdfPercent: 100,
        heroEquityPercent: heroEquity,
        bluffCatchVerdict: '主動價值下注（領先對手範圍）',
        blockerNote: blockerNote,
        actionFrequencies: const {'下注': 80, '過牌': 20, '棄牌': 0},
        explanation:
            '你手握 $rel（對對手範圍勝率約 $heroEquity%），喺${texture.summary}宜下注 $sizingPct 榨取較弱對子與聽牌價值。',
      );
    }
    if (draw.hasStrongDraw && street != PokerStreet.river) {
      return GtoDecisionReport(
        recommendedAction: PokerActionType.actBet,
        recommendedSizingLabel: '半詐糊下注 50%–66% 底池',
        potOddsPercent: 0,
        mdfPercent: 100,
        heroEquityPercent: heroEquity,
        bluffCatchVerdict: 'GTO 半詐糊候選（有棄牌率＋補牌）',
        blockerNote: blockerNote,
        actionFrequencies: const {'下注': 65, '過牌': 35, '棄牌': 0},
        explanation:
            '你手握${draw.label}（約 ${draw.outs} 張補牌），屬於 GTO 理想半詐糊組合：既可逼棄對手弱牌，被跟注仍有補牌反超。',
      );
    }
    if (eval.category == HandRankCategory.onePair) {
      return GtoDecisionReport(
        recommendedAction: PokerActionType.actCheck,
        recommendedSizingLabel: '過牌控池（保護過牌範圍）',
        potOddsPercent: 0,
        mdfPercent: 100,
        heroEquityPercent: heroEquity,
        bluffCatchVerdict: '中等攤牌價值（宜過牌抓詐糊）',
        blockerNote: blockerNote,
        actionFrequencies: const {'過牌': 75, '下注': 25, '棄牌': 0},
        explanation:
            '你手握 $rel（勝率約 $heroEquity%），過牌既可控制底池，又可以誘使鬆兇對手下注詐糊。',
      );
    }
    final canBluff =
        street == PokerStreet.river && blockerNote.contains('阻擋堅果');
    return GtoDecisionReport(
      recommendedAction:
          canBluff ? PokerActionType.actBet : PokerActionType.actCheck,
      recommendedSizingLabel: canBluff ? '阻擋牌純詐糊 66%–100% 池' : '過牌放棄',
      potOddsPercent: 0,
      mdfPercent: 100,
      heroEquityPercent: heroEquity,
      bluffCatchVerdict: canBluff ? '高阻擋牌純詐糊機會' : '無攤牌價值（宜過牌放棄）',
      blockerNote: blockerNote,
      actionFrequencies: canBluff
          ? const {'下注': 60, '過牌': 40, '棄牌': 0}
          : const {'過牌': 85, '下注': 15, '棄牌': 0},
      explanation: canBluff
          ? '你無攤牌價值，但握有關鍵阻擋牌降低對手堅果密度，GTO 允許以一定頻率下注詐糊。'
          : '牌力偏弱且缺乏強聽牌／關鍵阻擋牌，建議過牌減少無謂損耗。',
    );
  }

  static int _estimateHeroEquity({
    required List<int> heroHole,
    required List<int> board,
    required Map<String, double> opponentWeights,
  }) {
    if (heroHole.length < 2) return 50;
    final dead = <int>{...heroHole, ...board};
    final weightedCombos = <(int, int, double)>[];
    for (final e in opponentWeights.entries) {
      if (e.value <= 0.05) continue;
      for (final (c1, c2) in PokerRangeModel.combosForClass(e.key, dead)) {
        weightedCombos.add((c1, c2, e.value));
      }
    }
    if (weightedCombos.isEmpty) return 50;

    var seed = heroHole[0] * 131 + heroHole[1] * 37 + board.length * 17;
    for (final b in board) {
      seed = (seed * 31 + b) & 0x7FFFFFFF;
    }
    final rng = math.Random(seed);

    final remainingDeck = <int>[
      for (var c = 0; c < 52; c++)
        if (!dead.contains(c)) c,
    ];
    final totalW = weightedCombos.fold<double>(0, (s, e) => s + e.$3);
    const samples = 140;
    double wins = 0;

    for (var i = 0; i < samples; i++) {
      var target = rng.nextDouble() * totalW;
      var chosen = weightedCombos.first;
      for (final item in weightedCombos) {
        target -= item.$3;
        if (target <= 0) {
          chosen = item;
          break;
        }
      }
      final opp1 = chosen.$1;
      final opp2 = chosen.$2;

      final simBoard = List<int>.from(board);
      final need = 5 - simBoard.length;
      if (need > 0) {
        final picked = <int>{opp1, opp2};
        var guard = 0;
        while (simBoard.length < 5 && guard < 40) {
          guard++;
          final card = remainingDeck[rng.nextInt(remainingDeck.length)];
          if (picked.add(card)) simBoard.add(card);
        }
      }

      final heroEval = PokerHandEvaluator.evaluate([...heroHole, ...simBoard]);
      final oppEval = PokerHandEvaluator.evaluate([opp1, opp2, ...simBoard]);
      final cmp = heroEval.compareTo(oppEval);
      if (cmp > 0) {
        wins += 1.0;
      } else if (cmp == 0) {
        wins += 0.5;
      }
    }

    return ((wins / samples) * 100).round().clamp(1, 99);
  }

  static String _analyzeBlockers(List<int> heroHole, List<int> board) {
    if (heroHole.length < 2 || board.isEmpty) {
      return '翻牌前主要看位置優勢與手牌可玩性。';
    }
    final suitCounts = List<int>.filled(4, 0);
    for (final c in board) {
      suitCounts[PokerCard.suitOf(c)]++;
    }
    for (var s = 0; s < 4; s++) {
      if (suitCounts[s] >= 3) {
        final hasAceBlocker = heroHole
            .any((c) => PokerCard.suitOf(c) == s && PokerCard.rankOf(c) == 12);
        if (hasAceBlocker) {
          return '阻擋堅果同花（握有 ${PokerCard.suitSymbols[s]}A）：大幅降低對手堅果同花組合，有利抓詐糊或反手詐糊。';
        }
      }
    }
    final boardRanks = board.map(PokerCard.rankOf).toList()
      ..sort((a, b) => b.compareTo(a));
    final topBoard = boardRanks.first;
    if (heroHole.any((c) => PokerCard.rankOf(c) == topBoard)) {
      return '握有公共牌頂張 ${PokerCard.rankChars[topBoard]}，減少對手頂對／三條組合，有利抓詐糊。';
    }
    for (var s = 0; s < 4; s++) {
      if (suitCounts[s] == 2 &&
          !heroHole.any((c) => PokerCard.suitOf(c) == s)) {
        return '無阻擋 ${PokerCard.suitSymbols[s]} 同花聽牌：保留對手錯失聽牌詐糊組合，有利抓詐糊。';
      }
    }
    return '阻擋牌影響中性，主要按底池賠率與對手風格決定。';
  }
}
