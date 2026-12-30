/// 純 Dart 麻雀座位（上家／下家／對家／門風）與綜合技術分析引擎。
/// 零 UI / 資料庫依賴，前後端及測試均可直接使用。
library;

import 'dart:math' as math;

import 'models.dart';
import 'paoma.dart';
import 'session.dart';

/// 相對座位（以麻雀逆時針行牌順序：東 0 → 南 1 → 西 2 → 北 3 → 東 0）。
/// 上家 = (seat - 1 + n) % n；下家 = (seat + 1) % n；對家 = (seat + 2) % 4（4 人枱）。
enum RelativeSeat {
  /// 上家（出牌俾你上／碰嘅人）
  upstream,

  /// 下家（你出牌俾佢上／碰嘅人）
  downstream,

  /// 對家（四人枱對面）
  opposite,
}

String relativeSeatLabel(RelativeSeat seat) => switch (seat) {
      RelativeSeat.upstream => '上家',
      RelativeSeat.downstream => '下家',
      RelativeSeat.opposite => '對家',
    };

const List<String> mahjongWindNames = ['東', '南', '西', '北'];

/// 同某一位牌友坐特定相對位置（例如佢坐你上家）嘅逐鋪統計。
class RelativeSeatStats {
  const RelativeSeatStats({
    required this.opponentId,
    required this.opponentName,
    required this.relation,
    required this.handsTogether,
    required this.wins,
    required this.zimo,
    required this.wonFromOpponent,
    required this.chongToOpponent,
    required this.totalNet,
  });

  final String opponentId;
  final String opponentName;
  final RelativeSeat relation;
  final int handsTogether;
  final int wins;
  final int zimo;

  /// 食佢出銃次數
  final int wonFromOpponent;

  /// 出銃俾佢次數
  final int chongToOpponent;

  /// 呢啲同桌鋪數入面，主角累計淨額
  final int totalNet;

  /// 勝率（食糊率：wins / handsTogether）
  double get winRate => handsTogether == 0 ? 0.0 : wins / handsTogether;

  /// 盈率（手均淨額 EV）
  double get avgNetPerHand =>
      handsTogether == 0 ? 0.0 : totalNet / handsTogether;
}

/// 門風座位（東／南／西／北）表現。
class WindSeatStats {
  const WindSeatStats({
    required this.seatIndex,
    required this.windLabel,
    required this.hands,
    required this.wins,
    required this.chong,
    required this.totalNet,
  });

  final int seatIndex;
  final String windLabel;
  final int hands;
  final int wins;
  final int chong;
  final int totalNet;

  double get winRate => hands == 0 ? 0.0 : wins / hands;
  double get avgNet => hands == 0 ? 0.0 : totalNet / hands;
}

/// 單一玩家嘅「上家坐誰勝率最高」＋下家／對家／門風分析結果。
class SeatPositionAnalysis {
  const SeatPositionAnalysis({
    required this.playerId,
    required this.playerName,
    required this.totalMahjongHands,
    required this.upstreamStats,
    required this.downstreamStats,
    required this.oppositeStats,
    required this.windStats,
    this.bestUpstream,
    this.worstUpstream,
  });

  final String playerId;
  final String playerName;
  final int totalMahjongHands;
  final List<RelativeSeatStats> upstreamStats;
  final List<RelativeSeatStats> downstreamStats;
  final List<RelativeSeatStats> oppositeStats;
  final List<WindSeatStats> windStats;

  /// 勝率（同勝率則按累計淨額）最高嘅上家
  final RelativeSeatStats? bestUpstream;

  /// 勝率最低（或淨額最差）嘅上家（「剋星上家」）
  final RelativeSeatStats? worstUpstream;
}

/// 重放一個 [GameSession] 喺第 [handIndex]（1-based）鋪開打時嘅實際座位表。
List<Player> seatsAtHand(GameSession session, int handIndex) {
  final seats = List<Player>.of(session.initialPlayers);
  final sortedSwaps = List<SeatSwap>.of(session.swaps)
    ..sort((a, b) => a.afterHand != b.afterHand
        ? a.afterHand.compareTo(b.afterHand)
        : a.seq.compareTo(b.seq));
  for (final swap in sortedSwaps) {
    // swap.afterHand == 0 代表第 1 鋪前已換人；swap.afterHand < handIndex 代表呢鋪打之前已換
    if (swap.afterHand < handIndex &&
        swap.seat >= 0 &&
        swap.seat < seats.length) {
      seats[swap.seat] = swap.incoming;
    }
  }
  return seats;
}

class _RelAcc {
  _RelAcc(this.opponentId, this.opponentName, this.relation);
  final String opponentId;
  String opponentName;
  final RelativeSeat relation;
  int hands = 0;
  int wins = 0;
  int zimo = 0;
  int wonFrom = 0;
  int chongTo = 0;
  int net = 0;

  RelativeSeatStats build() => RelativeSeatStats(
        opponentId: opponentId,
        opponentName: opponentName,
        relation: relation,
        handsTogether: hands,
        wins: wins,
        zimo: zimo,
        wonFromOpponent: wonFrom,
        chongToOpponent: chongTo,
        totalNet: net,
      );
}

class _WindAcc {
  _WindAcc(this.seatIndex);
  final int seatIndex;
  int hands = 0;
  int wins = 0;
  int chong = 0;
  int net = 0;
}

final RegExp _uuidLikeRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

bool _isUuidLike(String s) => _uuidLikeRe.hasMatch(s.trim());

String _resolveDisplayName(
  String id,
  String? candidate,
  Map<String, String> playerNames,
) {
  final mapped = playerNames[id]?.trim();
  if (mapped != null && mapped.isNotEmpty && !_isUuidLike(mapped)) {
    return mapped;
  }
  final clean = candidate?.trim();
  if (clean != null && clean.isNotEmpty && !_isUuidLike(clean) && clean != id) {
    return clean;
  }
  if (clean != null && clean.isNotEmpty && !_isUuidLike(clean)) {
    return clean;
  }
  return '未命名牌友';
}

/// 分析指定玩家 [playerId] 喺一組牌局中「上家／下家／對家坐誰」嘅逐鋪表現。
/// 自動忽略德州撲克場次（座位關係只適用麻雀：清章與跑馬仔），並精準重放中途換人（SeatSwap）。
SeatPositionAnalysis analyzeSeatPositionsFor({
  required List<GameSession> sessions,
  required String playerId,
  String? playerName,
  Map<String, String> playerNames = const {},
}) {
  final up = <String, _RelAcc>{};
  final down = <String, _RelAcc>{};
  final opp = <String, _RelAcc>{};
  final winds = <int, _WindAcc>{};
  var resolvedName = _resolveDisplayName(playerId, playerName, playerNames);
  var totalHands = 0;

  for (final session in sessions) {
    if (session.rules.mode == GameMode.poker) continue;

    for (final p in session.participants) {
      if (p.id == playerId && p.name.isNotEmpty && !_isUuidLike(p.name)) {
        resolvedName = p.name;
      }
    }

    for (final hand in session.hands) {
      if (hand.type == HandType.poker) continue;
      final seats = seatsAtHand(session, hand.index);
      final n = seats.length;
      if (n < 3) continue;

      final mySeat = seats.indexWhere((p) => p.id == playerId);
      if (mySeat < 0) continue;

      totalHands += 1;
      final myDelta = hand.deltas
          .where((d) => d.playerId == playerId)
          .fold<int>(0, (sum, d) => sum + d.amount);
      final iWon = hand.winnerIds.contains(playerId);
      final iZimo = iWon && hand.type == HandType.selfDraw;
      final iChong =
          (hand.type == HandType.discard && hand.discarderId == playerId) ||
              (hand.type == HandType.selfDraw && hand.baoPlayerId == playerId);

      final wAcc = winds.putIfAbsent(mySeat, () => _WindAcc(mySeat));
      wAcc.hands += 1;
      if (iWon) wAcc.wins += 1;
      if (iChong) wAcc.chong += 1;
      wAcc.net += myDelta;

      void recordRelation(
        Map<String, _RelAcc> bucket,
        RelativeSeat rel,
        Player other,
      ) {
        final otherName = _resolveDisplayName(other.id, other.name, playerNames);
        final acc = bucket.putIfAbsent(
          other.id,
          () => _RelAcc(other.id, otherName, rel),
        );
        if (otherName != '未命名牌友') acc.opponentName = otherName;
        acc.hands += 1;
        if (iWon) acc.wins += 1;
        if (iZimo) acc.zimo += 1;
        if (iWon &&
            hand.type == HandType.discard &&
            hand.discarderId == other.id) {
          acc.wonFrom += 1;
        }
        if (iChong && hand.winnerIds.contains(other.id)) {
          acc.chongTo += 1;
        }
        acc.net += myDelta;
      }

      // 逆時針行牌順序：東 0 → 南 1 → 西 2 → 北 3 → 東 0
      final upstreamPlayer = seats[(mySeat - 1 + n) % n];
      final downstreamPlayer = seats[(mySeat + 1) % n];
      recordRelation(up, RelativeSeat.upstream, upstreamPlayer);
      recordRelation(down, RelativeSeat.downstream, downstreamPlayer);
      if (n == 4) {
        final oppositePlayer = seats[(mySeat + 2) % 4];
        recordRelation(opp, RelativeSeat.opposite, oppositePlayer);
      }
    }
  }

  int sortByPerformance(RelativeSeatStats a, RelativeSeatStats b) {
    final wr = b.winRate.compareTo(a.winRate);
    if (wr != 0) return wr;
    final net = b.totalNet.compareTo(a.totalNet);
    if (net != 0) return net;
    return b.handsTogether.compareTo(a.handsTogether);
  }

  final upList = [for (final a in up.values) a.build()]
    ..sort(sortByPerformance);
  final downList = [for (final a in down.values) a.build()]
    ..sort(sortByPerformance);
  final oppList = [for (final a in opp.values) a.build()]
    ..sort(sortByPerformance);

  final windList = [
    for (final entry in winds.entries)
      WindSeatStats(
        seatIndex: entry.key,
        windLabel: entry.key < mahjongWindNames.length
            ? mahjongWindNames[entry.key]
            : '位${entry.key + 1}',
        hands: entry.value.hands,
        wins: entry.value.wins,
        chong: entry.value.chong,
        totalNet: entry.value.net,
      ),
  ]..sort((a, b) => a.seatIndex.compareTo(b.seatIndex));

  RelativeSeatStats? bestUp;
  RelativeSeatStats? worstUp;
  if (upList.isNotEmpty) {
    bestUp = upList.first;
    if (upList.length >= 2) {
      worstUp = upList.last;
    }
  }

  return SeatPositionAnalysis(
    playerId: playerId,
    playerName: resolvedName,
    totalMahjongHands: totalHands,
    upstreamStats: List.unmodifiable(upList),
    downstreamStats: List.unmodifiable(downList),
    oppositeStats: List.unmodifiable(oppList),
    windStats: List.unmodifiable(windList),
    bestUpstream: bestUp,
    worstUpstream: worstUp,
  );
}

/// 單一玩家嘅綜合技術分析指標。
class PlayerTechMetrics {
  const PlayerTechMetrics({
    required this.playerId,
    required this.playerName,
    required this.sessionsPlayed,
    required this.handsPlayed,
    required this.huCount,
    required this.zimoCount,
    required this.chongCount,
    required this.totalNet,
    required this.avgNetPerHand,
    required this.profitFactor,
    required this.maxDrawdown,
    required this.maxWinStreak,
    required this.maxLoseStreak,
    required this.handStdDev,
    required this.avgWinningFaan,
    required this.maxWinningFaan,
    required this.avgHorsesHit,
    required this.offenseScore,
    required this.defenseScore,
    required this.efficiencyScore,
    required this.styleTag,
    this.titles = const [],
    required this.seatAnalysis,
  });

  final String playerId;
  final String playerName;
  final int sessionsPlayed;
  final int handsPlayed;
  final int huCount;
  final int zimoCount;
  final int chongCount;
  final int totalNet;

  /// 手均淨額（EV）
  final double avgNetPerHand;

  /// 盈虧比（總贏額 / 總輸額；無輸過時為 double.infinity 或 0）
  final double profitFactor;

  /// 最大回撤（波峰到波谷最大跌幅，正整數）
  final int maxDrawdown;
  final int maxWinStreak;
  final int maxLoseStreak;

  /// 每手淨額標準差（σ）
  final double handStdDev;

  /// 清章平均食糊番數（無清章食糊時為 null）
  final double? avgWinningFaan;
  final int? maxWinningFaan;

  /// 跑馬仔平均中馬數（無跑馬仔食糊時為 null）
  final double? avgHorsesHit;

  /// 三維評分（0–100）
  final int offenseScore;
  final int defenseScore;
  final int efficiencyScore;

  final String styleTag;

  /// 額外成就稱號（可擁有多個徽章，例如「連勝推土機」「零出銃鐵壁」「滿貫爆棚王」等）
  final List<String> titles;
  final SeatPositionAnalysis seatAnalysis;

  /// 食糊率 / 勝率
  double get winRate => handsPlayed == 0 ? 0.0 : huCount / handsPlayed;

  /// 修正後真實自摸率：zimo / hu（因 ScoreEngine 自摸時 hu 與 zimo 同時 +1）
  double? get zimoRate => huCount == 0 ? null : zimoCount / huCount;

  /// 出銃率
  double get chongRate => handsPlayed == 0 ? 0.0 : chongCount / handsPlayed;
}

/// 一組或多場牌局嘅完整技術分析報告。
class SessionTechReport {
  const SessionTechReport({
    required this.sessionCount,
    required this.totalHands,
    required this.isPokerOnly,
    required this.players,
    required this.insights,
    this.mvpId,
    this.mvpIds = const [],
    this.highestWinRateId,
    this.ironDefenseId,
  });

  final int sessionCount;
  final int totalHands;

  /// 全部場次皆為德州撲克時為 true，UI 應隱藏麻雀專用術語（食糊／自摸／出銃／上家）。
  final bool isPokerOnly;
  final List<PlayerTechMetrics> players;
  final List<String> insights;
  final String? mvpId;
  final List<String> mvpIds;
  final String? highestWinRateId;
  final String? ironDefenseId;

  PlayerTechMetrics? byId(String id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }
}

class _TechAcc {
  _TechAcc(this.id, this.name);
  final String id;
  String name;
  final Set<String> sessionIds = {};
  int hands = 0;
  int hu = 0;
  int zimo = 0;
  int chong = 0;
  int totalNet = 0;
  int grossWin = 0;
  int grossLoss = 0;
  final List<int> handAmounts = [];
  int faanSum = 0;
  int faanCount = 0;
  int? maxFaan;
  int horseSum = 0;
  int horseCount = 0;
}

/// 對一組 [GameSession] 進行綜合技術分析（支援跨模式或單一模式篩選）。
SessionTechReport analyzeSessions(
  List<GameSession> sessions, {
  GameMode? filterMode,
  Map<String, String> playerNames = const {},
}) {
  final filtered = filterMode == null
      ? sessions
      : [
          for (final s in sessions)
            if (s.rules.mode == filterMode) s,
        ];

  final isPokerOnly = filtered.isNotEmpty &&
      filtered.every((s) => s.rules.mode == GameMode.poker);

  final accs = <String, _TechAcc>{};
  var totalHands = 0;

  _TechAcc accFor(String id, String? candidate) {
    final resolved = _resolveDisplayName(id, candidate, playerNames);
    final a = accs.putIfAbsent(id, () => _TechAcc(id, resolved));
    if (resolved != '未命名牌友' && (a.name == '未命名牌友' || _isUuidLike(a.name))) {
      a.name = resolved;
    }
    return a;
  }

  for (final session in filtered) {
    for (final p in session.participants) {
      final a = accFor(p.id, p.name);
      if (p.name.isNotEmpty && !_isUuidLike(p.name)) a.name = p.name;
      a.sessionIds.add(session.id);
    }

    for (final hand in session.hands) {
      totalHands += 1;
      for (final d in hand.deltas) {
        final a = accFor(d.playerId, session.playerById(d.playerId).name);
        a.sessionIds.add(session.id);
        a.hands += 1;
        a.hu += d.hu;
        a.zimo += d.zimo;
        a.chong += d.chong;
        a.totalNet += d.amount;
        a.handAmounts.add(d.amount);
        if (d.amount > 0) {
          a.grossWin += d.amount;
        } else if (d.amount < 0) {
          a.grossLoss += -d.amount;
        }
        if (d.hu > 0) {
          if (session.rules.mode == GameMode.hongKong && hand.faan > 0) {
            a.faanSum += hand.faan;
            a.faanCount += 1;
            if (a.maxFaan == null || hand.faan > a.maxFaan!) {
              a.maxFaan = hand.faan;
            }
          } else if (session.rules.mode == GameMode.paoma &&
              hand.type == HandType.selfDraw) {
            a.horseSum += hand.horses;
            a.horseCount += 1;
          }
        }
      }
    }

    // 槓／追豬／德州買入等額外流水計入總淨額
    for (final extra in session.extras) {
      if (extra.kind == ExtraKind.pokerBuyIn) continue;
      for (final d in extra.deltas) {
        final a = accFor(d.playerId, session.playerById(d.playerId).name);
        a.sessionIds.add(session.id);
        a.totalNet += d.amount;
        if (d.amount > 0) {
          a.grossWin += d.amount;
        } else if (d.amount < 0) {
          a.grossLoss += -d.amount;
        }
      }
    }
  }

  final metricsList = <PlayerTechMetrics>[];
  for (final a in accs.values) {
    final avgNet = a.hands == 0 ? 0.0 : a.totalNet / a.hands;
    final pf = a.grossLoss == 0
        ? (a.grossWin > 0 ? 9.99 : 0.0)
        : a.grossWin / a.grossLoss;

    // 回撤、連勝／連輸、標準差
    var running = 0;
    var peak = 0;
    var maxDd = 0;
    var winStreak = 0;
    var maxWinStreak = 0;
    var loseStreak = 0;
    var maxLoseStreak = 0;
    for (final amt in a.handAmounts) {
      running += amt;
      if (running > peak) peak = running;
      final dd = peak - running;
      if (dd > maxDd) maxDd = dd;
      if (amt > 0) {
        winStreak += 1;
        loseStreak = 0;
        if (winStreak > maxWinStreak) maxWinStreak = winStreak;
      } else if (amt < 0) {
        loseStreak += 1;
        winStreak = 0;
        if (loseStreak > maxLoseStreak) maxLoseStreak = loseStreak;
      }
    }
    var variance = 0.0;
    if (a.handAmounts.length >= 2) {
      final mean = a.handAmounts.fold<int>(0, (s, v) => s + v) /
          a.handAmounts.length;
      for (final amt in a.handAmounts) {
        final diff = amt - mean;
        variance += diff * diff;
      }
      variance /= a.handAmounts.length;
    }
    final stdDev = math.sqrt(variance);

    final winRate = a.hands == 0 ? 0.0 : a.hu / a.hands;
    final chongRate = a.hands == 0 ? 0.0 : a.chong / a.hands;

    // 細樣本貝氏收斂：0 鋪唔俾假滿分，少於 10 鋪向 50 分平滑收斂，避免 1–2 鋪直接 100 分。
    final sampleW = a.hands == 0 ? 0.0 : a.hands / (a.hands + 8.0);
    int smoothScore(double raw) {
      if (a.hands == 0) return 0;
      return (50.0 * (1.0 - sampleW) + raw.clamp(10.0, 100.0) * sampleW)
          .round()
          .clamp(10, 100);
    }
    final offenseScore = smoothScore(winRate * 260.0);
    final defenseScore = smoothScore(
      isPokerOnly
          ? (1.0 - (maxDd / (a.grossWin + maxDd + 1))) * 100.0
          : (1.0 - chongRate * 3.0) * 100.0,
    );
    final efficiencyScore = smoothScore((pf.clamp(0.0, 3.0) / 3.0) * 100.0);

    final zimoRate = a.hu == 0 ? 0.0 : a.zimo / a.hu;
    final avgFaan = a.faanCount == 0 ? null : a.faanSum / a.faanCount;
    final avgHorses = a.horseCount == 0 ? null : a.horseSum / a.horseCount;

    final styleTag = _classifyStyle(
      isPokerOnly: isPokerOnly,
      hands: a.hands,
      winRate: winRate,
      chongRate: chongRate,
      pf: pf,
      zimoRate: zimoRate,
      avgFaan: avgFaan,
      maxFaan: a.maxFaan,
      avgHorses: avgHorses,
      maxWinStreak: maxWinStreak,
      totalNet: a.totalNet,
    );

    final titles = _earnTitles(
      isPokerOnly: isPokerOnly,
      hands: a.hands,
      hu: a.hu,
      zimo: a.zimo,
      chong: a.chong,
      totalNet: a.totalNet,
      winRate: winRate,
      zimoRate: zimoRate,
      chongRate: chongRate,
      pf: pf,
      maxWinStreak: maxWinStreak,
      maxLoseStreak: maxLoseStreak,
      maxDrawdown: maxDd,
      handStdDev: stdDev,
      avgFaan: avgFaan,
      maxFaan: a.maxFaan,
      avgHorses: avgHorses,
    );

    final seatAnalysis = analyzeSeatPositionsFor(
      sessions: filtered,
      playerId: a.id,
      playerName: a.name,
      playerNames: playerNames,
    );

    metricsList.add(PlayerTechMetrics(
      playerId: a.id,
      playerName: a.name,
      sessionsPlayed: a.sessionIds.length,
      handsPlayed: a.hands,
      huCount: a.hu,
      zimoCount: a.zimo,
      chongCount: a.chong,
      totalNet: a.totalNet,
      avgNetPerHand: avgNet,
      profitFactor: pf,
      maxDrawdown: maxDd,
      maxWinStreak: maxWinStreak,
      maxLoseStreak: maxLoseStreak,
      handStdDev: stdDev,
      avgWinningFaan: avgFaan,
      maxWinningFaan: a.maxFaan,
      avgHorsesHit: avgHorses,
      offenseScore: offenseScore,
      defenseScore: defenseScore,
      efficiencyScore: efficiencyScore,
      styleTag: styleTag,
      titles: List.unmodifiable(titles),
      seatAnalysis: seatAnalysis,
    ));
  }

  metricsList.sort((a, b) => b.totalNet.compareTo(a.totalNet));

  String? mvpId;
  List<String> mvpIds = const [];
  String? highestWinRateId;
  String? ironDefenseId;
  if (metricsList.isNotEmpty) {
    final topNet = metricsList.first.totalNet;
    mvpIds = [
      for (final m in metricsList)
        if (m.totalNet == topNet) m.playerId,
    ];
    mvpId = mvpIds.first;
    final withHands = [
      for (final m in metricsList)
        if (m.handsPlayed > 0) m,
    ];
    if (withHands.isNotEmpty) {
      withHands.sort((a, b) => b.winRate.compareTo(a.winRate));
      highestWinRateId = withHands.first.playerId;
      if (!isPokerOnly) {
        withHands.sort((a, b) {
          final c = a.chongRate.compareTo(b.chongRate);
          return c != 0 ? c : b.handsPlayed.compareTo(a.handsPlayed);
        });
        ironDefenseId = withHands.first.playerId;
      }
    }
  }

  final insights = _buildInsights(
    metrics: metricsList,
    isPokerOnly: isPokerOnly,
  );

  return SessionTechReport(
    sessionCount: filtered.length,
    totalHands: totalHands,
    isPokerOnly: isPokerOnly,
    players: List.unmodifiable(metricsList),
    insights: List.unmodifiable(insights),
    mvpId: mvpId,
    mvpIds: List.unmodifiable(mvpIds),
    highestWinRateId: highestWinRateId,
    ironDefenseId: ironDefenseId,
  );
}

String _classifyStyle({
  required bool isPokerOnly,
  required int hands,
  required double winRate,
  required double chongRate,
  required double pf,
  required double zimoRate,
  required double? avgFaan,
  required int? maxFaan,
  required double? avgHorses,
  required int maxWinStreak,
  required int totalNet,
}) {
  if (hands < 3) return '樣本累積中';
  if (isPokerOnly) {
    if (hands < 10 && pf >= 1.5 && winRate >= 0.28) {
      return '初試啼聲（樣本偏少）';
    }
    if (pf >= 1.8 && winRate >= 0.35) return '德州收割機';
    if (pf >= 1.5 && winRate >= 0.28) return '高效率狙擊手';
    if (pf >= 1.2) return '穩健盈利型';
    if (winRate >= 0.35 && totalNet < 0) return '高波動激進派';
    if (winRate >= 0.35) return '積極施壓型';
    if (totalNet < 0) return '逆風調整型';
    return '冷靜觀察型';
  }
  if (hands >= 10) {
    if (winRate >= 0.35 && chongRate <= 0.10 && pf >= 1.5) return '無雙雀神';
    if (winRate >= 0.32 && chongRate <= 0.12) return '攻守兼備雀聖';
    if (zimoRate >= 0.60 && winRate >= 0.25) return '天選自摸王';
    if (chongRate <= 0.08 && totalNet > 0) return '銅牆鐵壁大師';
  } else if (winRate >= 0.32 && chongRate <= 0.12) {
    return '初試啼聲（樣本偏少）';
  }
  if ((maxFaan ?? 0) >= 10 && (avgFaan ?? 0) >= 6.0) return '大牌重砲手';
  if ((avgHorses ?? 0) >= 2.0 && winRate >= 0.25) return '跑馬神槍手';
  if (maxWinStreak >= 4) return '連莊推土機';
  if (chongRate <= 0.10) return '鐵壁防守型';
  if (winRate >= 0.32 && chongRate >= 0.22) return '玉石俱焚猛將';
  if (chongRate >= 0.25 && totalNet < 0) return '慈善派錢大善人';
  if (winRate >= 0.30 && (avgFaan ?? 99) <= 3.5) return '極速雞糊快槍手';
  if (pf >= 1.45) return '高盈虧比老手';
  if (totalNet > 0 && winRate < 0.25) return '一擊必殺偷雞王';
  return '均衡實戰型';
}

List<String> _earnTitles({
  required bool isPokerOnly,
  required int hands,
  required int hu,
  required int zimo,
  required int chong,
  required int totalNet,
  required double winRate,
  required double zimoRate,
  required double chongRate,
  required double pf,
  required int maxWinStreak,
  required int maxLoseStreak,
  required int maxDrawdown,
  required double handStdDev,
  required double? avgFaan,
  required int? maxFaan,
  required double? avgHorses,
}) {
  if (hands < 3) return const [];
  final badges = <String>[];

  if (maxWinStreak >= 3) badges.add('連勝推土機');
  if (maxLoseStreak >= 4) badges.add('逆風抗壓王');
  if (totalNet > 0 && pf >= 2.0) badges.add('精準印鈔機');
  if (totalNet > 0 && maxDrawdown == 0 && hands >= 4) badges.add('全程順風');
  if (totalNet > 0 && maxDrawdown > 0 && totalNet >= maxDrawdown) {
    badges.add('絕地反擊手');
  }

  if (isPokerOnly) {
    if (winRate >= 0.40) badges.add('底池收割者');
    if (handStdDev >= 80) badges.add('心跳過山車');
    if (totalNet < 0 && hands >= 5) badges.add('籌碼慈善家');
    return badges;
  }

  if (chong == 0) badges.add('零出銃鐵壁');
  if (zimo >= 2 && zimoRate >= 0.60) badges.add('自摸磁鐵');
  if (winRate >= 0.38) badges.add('食糊機器');
  if ((maxFaan ?? 0) >= 10) badges.add('滿貫爆棚王');
  if ((avgFaan ?? 0) >= 6.0 && hu >= 2) badges.add('大牌專家');
  if ((avgFaan ?? 99) <= 2.5 && hu >= 3) badges.add('速戰速決王');
  if ((avgHorses ?? 0) >= 2.0) badges.add('馬神附體');
  if (chongRate >= 0.25 && chong >= 2) badges.add('放銃大善人');
  if (chong > 0 && chongRate <= 0.10 && hands >= 6) badges.add('避銃雷達');
  if (hu > 0 && zimo == 0 && hu >= 3) badges.add('捉銃狙擊手');

  return badges;
}

List<String> _buildInsights({
  required List<PlayerTechMetrics> metrics,
  required bool isPokerOnly,
}) {
  if (metrics.isEmpty) return const [];
  final out = <String>[];
  final top = metrics.first;
  final tiedMvps = [
    for (final m in metrics)
      if (m.totalNet == top.totalNet) m,
  ];
  if (tiedMvps.length > 1) {
    final names = tiedMvps.map((m) => m.playerName).join('、');
    final netStr = top.totalNet >= 0 ? '+${top.totalNet}' : '${top.totalNet}';
    out.add('全場並列 MVP：$names（同為淨額 $netStr）。');
  } else if (top.handsPlayed > 0) {
    out.add(
      '全場 MVP：${top.playerName}（淨額 ${top.totalNet >= 0 ? '+${top.totalNet}' : '${top.totalNet}'}，'
      '勝率 ${(top.winRate * 100).toStringAsFixed(1)}%，風格「${top.styleTag}」）。',
    );
  }

  if (!isPokerOnly) {
    for (final m in metrics) {
      final bestUp = m.seatAnalysis.bestUpstream;
      if (bestUp != null && bestUp.handsTogether >= 2) {
        out.add(
          '${m.playerName} 嘅最佳上家係 ${bestUp.opponentName}：'
          '同桌 ${bestUp.handsTogether} 鋪勝率 ${(bestUp.winRate * 100).toStringAsFixed(0)}%'
          '（淨額 ${bestUp.totalNet >= 0 ? '+${bestUp.totalNet}' : '${bestUp.totalNet}'}）。',
        );
        break;
      }
    }
    final highChong = [
      for (final m in metrics)
        if (m.handsPlayed >= 4 && m.chongRate >= 0.25) m,
    ];
    if (highChong.isNotEmpty) {
      final p = highChong.first;
      out.add(
        '${p.playerName} 出銃率偏高（${(p.chongRate * 100).toStringAsFixed(1)}%），'
        '中後巡聽牌時建議多留意下家與對家捨牌安全張。',
      );
    }
  } else {
    final highVol = [
      for (final m in metrics)
        if (m.handsPlayed >= 4 && m.maxDrawdown > 0) m,
    ]..sort((a, b) => b.maxDrawdown.compareTo(a.maxDrawdown));
    if (highVol.isNotEmpty) {
      final p = highVol.first;
      out.add(
        '${p.playerName} 最大回撤達 ${p.maxDrawdown}（每手標準差 σ=${p.handStdDev.toStringAsFixed(1)}），'
        '可搭配 Smart HUD 檢視翻前入池率與攤牌效率。',
      );
    }
  }
  return out;
}
