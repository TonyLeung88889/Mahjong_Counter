/// 港麻 AI 讀牌訓練：個人出牌風格分析（由數據庫／本機已完局 AI 訓練紀錄推算）。
/// 可獨立顯示喺個人報告，亦可選擇併入雀魂風 [PlayStyleStats]。
library;

import '../poker_trainer/poker_trainer_controller.dart';
import '../trainer/mahjong_tile.dart';
import '../trainer/trainer_controller.dart';
import 'play_style.dart';

class TrainerStyleReport {
  const TrainerStyleReport({
    required this.totalSessions,
    required this.finishedHands,
    required this.inProgressCount,
    required this.wins,
    required this.zimoWins,
    required this.ronWins,
    required this.chongCount,
    required this.draws,
    required this.avgWinFaan,
    required this.meldHands,
    required this.tenpaiHands,
    required this.avgTenpaiTurn,
    required this.waitSwitches,
    required this.totalDiscards,
    required this.honorOrTerminalDiscardRate,
    required this.middleDiscardRate,
    required this.flushAttemptRate,
    required this.styleLabel,
    required this.summaryAdvice,
  });

  final int totalSessions;
  final int finishedHands;
  final int inProgressCount;
  final int wins;
  final int zimoWins;
  final int ronWins;
  final int chongCount;
  final int draws;
  final double? avgWinFaan;

  /// 有上／碰副露嘅已完局數。
  final int meldHands;

  /// 成功叫糊嘅已完局數。
  final int tenpaiHands;

  /// 平均首次叫糊巡數（未叫過糊 = null）。
  final double? avgTenpaiTurn;

  /// 叫糊後摸牌轉張總次數。
  final int waitSwitches;

  /// 玩家總打牌張數。
  final int totalDiscards;

  /// 打走么九／番子比例（高代表偏向先清孤張、造平糊或中張組合）。
  final double? honorOrTerminalDiscardRate;

  /// 打走中張（3–7）比例（高代表偏向做混一色／清一色或早早棄色）。
  final double? middleDiscardRate;

  /// 疑似做清一色／混一色（完局時手牌＋副露超過 75% 集中於單花色＋番子）嘅局數比例。
  final double? flushAttemptRate;

  /// AI 訓練出牌風格稱號。
  final String styleLabel;

  /// 一句個人化分析評語。
  final String summaryAdvice;

  double? get winRate => finishedHands == 0 ? null : wins / finishedHands;
  double? get zimoRate => wins == 0 ? null : zimoWins / wins;
  double? get chongRate =>
      finishedHands == 0 ? null : chongCount / finishedHands;
  double? get meldRate => finishedHands == 0 ? null : meldHands / finishedHands;
  double? get tenpaiRate =>
      finishedHands == 0 ? null : tenpaiHands / finishedHands;
}

/// 分析所有 AI 訓練紀錄，輸出個人出牌風格報告。
TrainerStyleReport analyzeTrainerRecords(List<TrainerSavedRecord> records) {
  var finished = 0;
  var inProgress = 0;
  var wins = 0;
  var zimo = 0;
  var ron = 0;
  var chong = 0;
  var draws = 0;
  var winFaanSum = 0;

  var meldHands = 0;
  var tenpaiHands = 0;
  var tenpaiTurnSum = 0;
  var waitSwitches = 0;

  var totalDiscards = 0;
  var honorOrTerminalDiscards = 0;
  var middleDiscards = 0;
  var flushAttempts = 0;

  for (final rec in records) {
    if (!rec.isFinished) {
      inProgress++;
      continue;
    }
    finished++;
    final j = rec.rawJson;
    final outcome = j['outcome'] as Map<String, dynamic>?;
    if (outcome != null) {
      final isDraw = outcome['isDraw'] == true;
      final winnerSeat = (outcome['winnerSeat'] as num?)?.toInt();
      final loserSeat = (outcome['loserSeat'] as num?)?.toInt();
      final selfDraw = outcome['selfDraw'] == true;
      final score = outcome['score'] as Map<String, dynamic>?;
      final faan = (score?['faan'] as num?)?.toInt() ?? 0;

      if (isDraw) {
        draws++;
      } else if (winnerSeat == 0) {
        wins++;
        winFaanSum += faan;
        if (selfDraw) {
          zimo++;
        } else {
          ron++;
        }
      } else if (loserSeat == 0) {
        chong++;
      }
    }

    // 玩家（seat 0）手牌、副露、牌河統計
    final players = j['players'] as List?;
    if (players != null && players.isNotEmpty) {
      final human = players[0] as Map<String, dynamic>?;
      if (human != null) {
        final melds = human['melds'] as List? ?? const [];
        if (melds.isNotEmpty) meldHands++;

        final discards = [
          for (final t in (human['discards'] as List? ?? const []))
            (t as num).toInt(),
        ];
        for (final t in discards) {
          totalDiscards++;
          if (MahjongTile.isHonor(t) || MahjongTile.isTerminal(t)) {
            honorOrTerminalDiscards++;
          } else {
            final r = MahjongTile.rankOf(t);
            if (r >= 3 && r <= 7) middleDiscards++;
          }
        }

        // 檢查完局手牌＋副露有冇高度集中於單花色（做染手傾向）
        final allTiles = <int>[
          for (final t in (human['closedTiles'] as List? ?? const []))
            (t as num).toInt(),
          for (final m in melds)
            if (m is Map)
              for (final t in (m['tiles'] as List? ?? const []))
                (t as num).toInt(),
        ];
        if (allTiles.length >= 10) {
          final suitCounts = <TileSuit, int>{
            TileSuit.wan: 0,
            TileSuit.tong: 0,
            TileSuit.suo: 0,
          };
          var honors = 0;
          for (final t in allTiles) {
            final s = MahjongTile.suitOf(t);
            if (s == TileSuit.honor) {
              honors++;
            } else {
              suitCounts[s] = (suitCounts[s] ?? 0) + 1;
            }
          }
          final maxSuit = suitCounts.values.reduce((a, b) => a > b ? a : b);
          if ((maxSuit + honors) / allTiles.length >= 0.78) {
            flushAttempts++;
          }
        }
      }
    }

    // 玩家（seat 0）叫糊與轉張里程碑統計
    final milestones = j['milestones'] as List? ?? const [];
    var reachedTenpai = false;
    int? firstTurn;
    for (final m in milestones) {
      if (m is! Map) continue;
      if ((m['seat'] as num?)?.toInt() != 0) continue;
      final isFirst = m['isFirstTenpai'] == true;
      final turn = (m['turnNumber'] as num?)?.toInt() ?? 1;
      if (isFirst) {
        reachedTenpai = true;
        if (firstTurn == null || turn < firstTurn) {
          firstTurn = turn;
        }
      } else {
        waitSwitches++;
      }
    }
    if (reachedTenpai) {
      tenpaiHands++;
      tenpaiTurnSum += firstTurn ?? 1;
    }
  }

  final avgWinFaan = wins == 0 ? null : winFaanSum / wins;
  final avgTenpaiTurn = tenpaiHands == 0 ? null : tenpaiTurnSum / tenpaiHands;
  final honorTermRate =
      totalDiscards == 0 ? null : honorOrTerminalDiscards / totalDiscards;
  final midRate = totalDiscards == 0 ? null : middleDiscards / totalDiscards;
  final flushRate = finished == 0 ? null : flushAttempts / finished;

  final (label, advice) = _classifyStyle(
    finished: finished,
    winRate: finished == 0 ? 0 : wins / finished,
    chongRate: finished == 0 ? 0 : chong / finished,
    meldRate: finished == 0 ? 0 : meldHands / finished,
    tenpaiRate: finished == 0 ? 0 : tenpaiHands / finished,
    avgWinFaan: avgWinFaan ?? 0,
    flushRate: flushRate ?? 0,
    waitSwitches: waitSwitches,
  );

  return TrainerStyleReport(
    totalSessions: records.length,
    finishedHands: finished,
    inProgressCount: inProgress,
    wins: wins,
    zimoWins: zimo,
    ronWins: ron,
    chongCount: chong,
    draws: draws,
    avgWinFaan: avgWinFaan,
    meldHands: meldHands,
    tenpaiHands: tenpaiHands,
    avgTenpaiTurn: avgTenpaiTurn,
    waitSwitches: waitSwitches,
    totalDiscards: totalDiscards,
    honorOrTerminalDiscardRate: honorTermRate,
    middleDiscardRate: midRate,
    flushAttemptRate: flushRate,
    styleLabel: label,
    summaryAdvice: advice,
  );
}

(String, String) _classifyStyle({
  required int finished,
  required double winRate,
  required double chongRate,
  required double meldRate,
  required double tenpaiRate,
  required double avgWinFaan,
  required double flushRate,
  required int waitSwitches,
}) {
  if (finished == 0) {
    return ('未有完局數據', '打完幾鋪 AI 讀牌訓練後，系統會自動分析你嘅副露節奏、染手傾向同攻守風格。');
  }
  if (flushRate >= 0.55 || avgWinFaan >= 5.0) {
    return (
      '大牌染手型',
      '你偏愛做清／混一色或高番牌型（平均 ${avgWinFaan.toStringAsFixed(1)} 番），記得留意牌河早早斷色會畀對手讀到你做花！',
    );
  }
  if (meldRate >= 0.6 && tenpaiRate >= 0.5) {
    return (
      '副露快攻型',
      '你善用上／碰提速叫糊（副露率 ${(meldRate * 100).round()}%），建議對手叫糊時留意手牌變少後嘅防守安全張。',
    );
  }
  if (chongRate <= 0.15 && finished >= 3) {
    return (
      '穩健讀牌型',
      '你嘅出銃率極低（${(chongRate * 100).round()}%），棄糊同讀牌防守意識好強，可以適度喺多飛靚聽時再進取少少。',
    );
  }
  if (waitSwitches >= finished && finished >= 2) {
    return (
      '靈活轉張型',
      '你經常喺叫糊後睇牌河剩餘飛數靈活轉聽，屬於技術流實戰派。',
    );
  }
  if (meldRate <= 0.25 && winRate >= 0.3) {
    return (
      '門清爆發型',
      '你偏向門前清摸牌自摸，牌河資訊隱藏得好，對手好難由副露推算你嘅聽牌範圍。',
    );
  }
  if (chongRate >= 0.35) {
    return (
      '進取對攻型',
      '你進攻意欲強，但出銃率偏高（${(chongRate * 100).round()}%）；建議對手兩副露或牌河單色化時先撳「即時讀牌提示」核對危張。',
    );
  }
  return (
    '攻守均衡型',
    '你嘅副露節奏、叫糊效率同防守控制都相當平衡，繼續累積場次可睇到更細緻嘅出牌傾向。',
  );
}

/// 將已完局嘅麻雀 AI 訓練風格併入 [PlayStyleStats] 嘅「攻防打法風格」；
/// 嚴格與日常局分開：唔會改動一位率、二位率、勝率、賺蝕、場數、自摸／出銃／連莊或最近走势。
PlayStyleStats mergeTrainerIntoPlayStyle(
  PlayStyleStats base,
  List<TrainerSavedRecord> records,
) {
  final report = analyzeTrainerRecords(records);
  if (report.finishedHands == 0) return base;

  final wr = report.winRate ?? 0.25;
  final mr = report.meldRate ?? 0.35;
  final cr = report.chongRate ?? 0.2;
  final tr = report.tenpaiRate ?? 0.5;
  final fr = report.flushAttemptRate ?? 0.2;

  final aiAttack =
      (wr * 0.4 + mr * 0.25 + tr * 0.2 + fr * 0.15).clamp(0.0, 1.0);
  final aiDefense =
      ((1.0 - (cr * 2.5).clamp(0.0, 1.0)) * 0.7 + (1.0 - mr) * 0.3)
          .clamp(0.0, 1.0);

  return _blendStyleOnly(
    base: base,
    aiAttack: aiAttack,
    aiDefense: aiDefense,
    aiWeight: report.finishedHands.clamp(1, 20).toDouble(),
    sourceNote: '攻防風格已併入麻雀 AI 訓練（一位率／勝率／賺蝕／場數僅計日常局）',
  );
}

/// 德州撲克 GTO 訓練：獨立於日常局嘅個人出牌風格與範圍閱讀分析報告。
class PokerTrainerStyleReport {
  const PokerTrainerStyleReport({
    required this.totalHands,
    required this.headsUpHands,
    required this.sixMaxHands,
    required this.wins,
    required this.avgGtoScore,
    required this.totalBetsOrRaises,
    required this.totalCalls,
    required this.totalFolds,
    required this.totalChecks,
    required this.rangeGuessTotal,
    required this.rangeGuessHits,
    required this.totalOverrides,
    required this.attackScore,
    required this.defenseScore,
    required this.styleLabel,
    required this.summaryAdvice,
  });

  final int totalHands;
  final int headsUpHands;
  final int sixMaxHands;
  final int wins;
  final double? avgGtoScore;
  final int totalBetsOrRaises;
  final int totalCalls;
  final int totalFolds;
  final int totalChecks;
  final int rangeGuessTotal;
  final int rangeGuessHits;
  final int totalOverrides;
  final double attackScore;
  final double defenseScore;
  final String styleLabel;
  final String summaryAdvice;

  double? get winRate => totalHands == 0 ? null : wins / totalHands;

  /// 主動進攻傾向 = 下注與加注 / (下注加注 + 跟注)。
  double? get aggressionRate {
    final denom = totalBetsOrRaises + totalCalls;
    return denom == 0 ? null : totalBetsOrRaises / denom;
  }

  /// 棄牌率 = 棄牌 / 總決策次數。
  double? get foldRate {
    final denom = totalBetsOrRaises + totalCalls + totalFolds + totalChecks;
    return denom == 0 ? null : totalFolds / denom;
  }

  /// 範圍猜測命中率。
  double? get rangeGuessAccuracy =>
      rangeGuessTotal == 0 ? null : rangeGuessHits / rangeGuessTotal;
}

/// 分析所有德州撲克 GTO 訓練紀錄（完全獨立於日常局戰績）。
PokerTrainerStyleReport analyzePokerTrainerRecords(
  List<PokerSavedRecord> records,
) {
  if (records.isEmpty) {
    return const PokerTrainerStyleReport(
      totalHands: 0,
      headsUpHands: 0,
      sixMaxHands: 0,
      wins: 0,
      avgGtoScore: null,
      totalBetsOrRaises: 0,
      totalCalls: 0,
      totalFolds: 0,
      totalChecks: 0,
      rangeGuessTotal: 0,
      rangeGuessHits: 0,
      totalOverrides: 0,
      attackScore: 0,
      defenseScore: 0,
      styleLabel: '未有訓練數據',
      summaryAdvice: '完成幾手德州撲克 GTO 訓練後，系統會獨立分析你嘅進攻頻率、GTO 吻合度同讀範圍命中率。',
    );
  }

  var hu = 0;
  var six = 0;
  var wins = 0;
  var gtoSum = 0;
  var bets = 0;
  var calls = 0;
  var folds = 0;
  var checks = 0;
  var guessTotal = 0;
  var guessHits = 0;
  var overrides = 0;

  for (final r in records) {
    if (r.isHeadsUp) {
      hu++;
    } else {
      six++;
    }
    if (r.heroWon) wins++;
    gtoSum += r.gtoScorePercent;
    bets += r.heroBetsOrRaises;
    calls += r.heroCalls;
    folds += r.heroFolds;
    checks += r.heroChecks;
    guessTotal += r.rangeGuessTotal;
    guessHits += r.rangeGuessHits;
    overrides += r.overrideCount;
  }

  final n = records.length;
  final avgGto = gtoSum / n;
  final aggDenom = bets + calls;
  final aggRate = aggDenom == 0 ? 0.45 : bets / aggDenom;
  final actDenom = bets + calls + folds + checks;
  final foldRate = actDenom == 0 ? 0.25 : folds / actDenom;
  final winRate = wins / n;
  final gtoNorm = (avgGto / 100.0).clamp(0.0, 1.0);

  final attackScore =
      (aggRate * 0.6 + winRate * 0.25 + (1.0 - foldRate) * 0.15)
          .clamp(0.0, 1.0);
  final defenseScore =
      (gtoNorm * 0.55 + foldRate * 0.25 + (1.0 - aggRate) * 0.2)
          .clamp(0.0, 1.0);

  final (label, advice) = _classifyPokerStyle(
    totalHands: n,
    avgGto: avgGto,
    aggRate: aggRate,
    foldRate: foldRate,
    guessAcc: guessTotal == 0 ? null : guessHits / guessTotal,
  );

  return PokerTrainerStyleReport(
    totalHands: n,
    headsUpHands: hu,
    sixMaxHands: six,
    wins: wins,
    avgGtoScore: avgGto,
    totalBetsOrRaises: bets,
    totalCalls: calls,
    totalFolds: folds,
    totalChecks: checks,
    rangeGuessTotal: guessTotal,
    rangeGuessHits: guessHits,
    totalOverrides: overrides,
    attackScore: attackScore,
    defenseScore: defenseScore,
    styleLabel: label,
    summaryAdvice: advice,
  );
}

(String, String) _classifyPokerStyle({
  required int totalHands,
  required double avgGto,
  required double aggRate,
  required double foldRate,
  required double? guessAcc,
}) {
  if (avgGto >= 80 && aggRate >= 0.4 && aggRate <= 0.72) {
    return (
      'GTO 均衡型',
      '你嘅 GTO 吻合度達 ${avgGto.round()}%，價值下注同抓詐糊比例控制得好穩健，可進一步針對 LAG／跟注站做剝削調整。',
    );
  }
  if (aggRate >= 0.65) {
    return (
      '兇悍施壓型 (LAG)',
      '你主動下注／加注比例偏高（${(aggRate * 100).round()}%），善於用棄牌率施壓；面對緊兇 TAG 重注時留意 MDF 底線避免過度硬推。',
    );
  }
  if (foldRate >= 0.42) {
    return (
      '穩健緊兇型 (TAG)',
      '你棄牌紀律強（棄牌率 ${(foldRate * 100).round()}%），減少咗邊緣硬抓損耗；面對鬆兇對手可適度增加高阻擋牌抓詐糊頻率。',
    );
  }
  if (aggRate <= 0.35 && foldRate <= 0.28) {
    return (
      '抓詐跟注型',
      '你偏向用跟注控池同抓詐糊；建議喺手握強價值或強聽牌時多主動加注建立底池。',
    );
  }
  final guessNote = guessAcc == null
      ? ''
      : '，讀範圍命中率 ${(guessAcc * 100).round()}%';
  return (
    '實戰均衡型',
    '已累積 $totalHands 手德州訓練（平均 GTO 吻合度 ${avgGto.round()}%$guessNote），攻守節奏平穩。',
  );
}

/// 將德州撲克 GTO 訓練嘅打法風格併入 [PlayStyleStats]；
/// 嚴格與日常局分開：一位率、二位率、勝率、賺蝕、場數、最近走势全部保持日常局原值。
PlayStyleStats mergePokerTrainerIntoPlayStyle(
  PlayStyleStats base,
  List<PokerSavedRecord> records,
) {
  final report = analyzePokerTrainerRecords(records);
  if (report.totalHands == 0) return base;

  return _blendStyleOnly(
    base: base,
    aiAttack: report.attackScore,
    aiDefense: report.defenseScore,
    aiWeight: report.totalHands.clamp(1, 20).toDouble(),
    sourceNote: '攻防風格已併入德州 GTO 訓練（一位率／勝率／賺蝕／場數僅計日常局）',
  );
}

/// 在「全部」模式下，將麻雀與德州撲克 AI 訓練打法風格一併併入攻防風格，同樣唔改動任何日常局名次／勝率／賺蝕。
PlayStyleStats mergeAllTrainersIntoPlayStyle(
  PlayStyleStats base, {
  List<TrainerSavedRecord> mahjongRecords = const [],
  List<PokerSavedRecord> pokerRecords = const [],
}) {
  final mj = analyzeTrainerRecords(mahjongRecords);
  final pk = analyzePokerTrainerRecords(pokerRecords);
  final hasMj = mj.finishedHands > 0;
  final hasPk = pk.totalHands > 0;
  if (!hasMj && !hasPk) return base;
  if (hasMj && !hasPk) return mergeTrainerIntoPlayStyle(base, mahjongRecords);
  if (!hasMj && hasPk) return mergePokerTrainerIntoPlayStyle(base, pokerRecords);

  final mjWr = mj.winRate ?? 0.25;
  final mjMr = mj.meldRate ?? 0.35;
  final mjCr = mj.chongRate ?? 0.2;
  final mjTr = mj.tenpaiRate ?? 0.5;
  final mjFr = mj.flushAttemptRate ?? 0.2;
  final mjAtk =
      (mjWr * 0.4 + mjMr * 0.25 + mjTr * 0.2 + mjFr * 0.15).clamp(0.0, 1.0);
  final mjDef =
      ((1.0 - (mjCr * 2.5).clamp(0.0, 1.0)) * 0.7 + (1.0 - mjMr) * 0.3)
          .clamp(0.0, 1.0);

  final wMj = mj.finishedHands.clamp(1, 15).toDouble();
  final wPk = pk.totalHands.clamp(1, 15).toDouble();
  final aiAttack = (mjAtk * wMj + pk.attackScore * wPk) / (wMj + wPk);
  final aiDefense = (mjDef * wMj + pk.defenseScore * wPk) / (wMj + wPk);

  return _blendStyleOnly(
    base: base,
    aiAttack: aiAttack,
    aiDefense: aiDefense,
    aiWeight: (wMj + wPk).clamp(1, 20),
    sourceNote: '攻防風格已併入麻雀＋德州 AI 訓練（一位率／勝率／賺蝕／場數僅計日常局）',
  );
}

PlayStyleStats _blendStyleOnly({
  required PlayStyleStats base,
  required double aiAttack,
  required double aiDefense,
  required double aiWeight,
  required String sourceNote,
}) {
  final dailyWeight = base.games.toDouble();
  final totalW = dailyWeight + aiWeight;
  final blendedAttack = dailyWeight == 0
      ? aiAttack
      : (base.dailyAttack * dailyWeight + aiAttack * aiWeight) / totalW;
  final blendedDefense = dailyWeight == 0
      ? aiDefense
      : (base.dailyDefense * dailyWeight + aiDefense * aiWeight) / totalW;

  return PlayStyleStats(
    games: base.games,
    firsts: base.firsts,
    seconds: base.seconds,
    wins: base.wins,
    losses: base.losses,
    evens: base.evens,
    net: base.net,
    winSum: base.winSum,
    lossSum: base.lossSum,
    hu: base.hu,
    zimo: base.zimo,
    chong: base.chong,
    handCount: base.handCount,
    dealerHands: base.dealerHands,
    dealerWins: base.dealerWins,
    recentPlacements: base.recentPlacements,
    styleAttackOverride: blendedAttack.clamp(0.0, 1.0),
    styleDefenseOverride: blendedDefense.clamp(0.0, 1.0),
    styleSourceNote: sourceNote,
  );
}
