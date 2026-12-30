/// 雀魂風個人戰績：攻防風格、最近走势、名次率、勝率、賺蝕、自摸／出銃／連莊。
/// 純 Dart，方便單元測試；用 [ModeFilter] 分清章／跑馬仔（可擴充）。
library;

import 'session_stats.dart';

/// 一場內按淨額排位（1 = 一位；同分同名次，下一位跳號）。
int placementOf(String playerId, Map<String, int> nets) {
  final mine = nets[playerId];
  if (mine == null) return 0;
  final better = nets.values.where((n) => n > mine).length;
  return better + 1;
}

/// 一位／二位等名次率同場級統計。
class PlayStyleStats {
  PlayStyleStats({
    required this.games,
    required this.firsts,
    required this.seconds,
    required this.wins,
    required this.losses,
    required this.evens,
    required this.net,
    required this.winSum,
    required this.lossSum,
    required this.hu,
    required this.zimo,
    required this.chong,
    required this.handCount,
    required this.dealerHands,
    required this.dealerWins,
    required this.recentPlacements,
    this.styleAttackOverride,
    this.styleDefenseOverride,
    this.styleSourceNote,
  });

  final int games;
  final int firsts;
  final int seconds;
  final int wins;
  final int losses;
  final int evens;
  final int net;

  /// 贏場淨額合計（正數）。
  final int winSum;

  /// 輸場淨額合計（負數或 0）。
  final int lossSum;

  final int hu;
  final int zimo;
  final int chong;

  /// 有對手嘅鋪數合計（流局都計）；0 = 未知（雲端舊資料）。
  final int handCount;

  /// 坐莊鋪數；0 = 未知／未重建。
  final int dealerHands;

  /// 坐莊時食糊／自摸（連莊）次數。
  final int dealerWins;

  /// 最近走势（新→舊最多 5 場名次；1 = 一位）。
  final List<int> recentPlacements;

  /// 若併入 AI 訓練打法風格，只覆寫攻防分數與風格稱號，唔影響一位率／二位率／勝率／賺蝕／場數／走势。
  final double? styleAttackOverride;
  final double? styleDefenseOverride;
  final String? styleSourceNote;

  double get firstRate => games == 0 ? 0 : firsts / games;
  double get secondRate => games == 0 ? 0 : seconds / games;
  double get winRate => games == 0 ? 0 : wins / games;

  /// 平均贏錢（只計贏場）；冇贏過 = null。
  double? get avgWin => wins == 0 ? null : winSum / wins;

  /// 平均輸錢（只計輸場，負數）；冇輸過 = null。
  double? get avgLoss => losses == 0 ? null : lossSum / losses;

  /// 自摸率 = 自摸／食糊總數（ScoreEngine 記自摸時 hu 與 zimo 同時 +1）；冇糊 = null。
  double? get zimoRate {
    if (hu == 0) return null;
    return zimo / hu;
  }

  /// 出銃率 = 出銃／鋪數；鋪數未知 = null。
  double? get chongRate {
    if (handCount <= 0) return null;
    return chong / handCount;
  }

  /// 連莊率 = 莊家贏／坐莊鋪；未知 = null。
  double? get dealerContinueRate {
    if (dealerHands <= 0) return null;
    return dealerWins / dealerHands;
  }

  /// 日常局攻擊 0–1：勝率＋平滑自摸傾向＋平均贏。冇場就 0。
  /// 使用貝氏先驗平滑細樣本（例如只打過 1 鋪即自摸），避免單一新局導致風格劇變。
  double get dailyAttack {
    if (games == 0) return 0;
    const priorHu = 12.0;
    final zr = (zimo + 0.35 * priorHu) / (hu + priorHu);
    final aw = avgWin;
    final awNorm = aw == null ? 0.4 : (aw / 200).clamp(0.0, 1.0);
    final raw = (winRate * 0.45 + zr * 0.35 + awNorm * 0.2).clamp(0.0, 1.0);
    final w = games / (games + 4.0);
    return (0.50 * (1 - w) + raw * w).clamp(0.0, 1.0);
  }

  /// 日常局防守 0–1：平滑低出銃＋高一位＋少輸。冇場就 0。
  double get dailyDefense {
    if (games == 0) return 0;
    const priorHands = 20.0;
    final smoothedChong = (chong + 0.125 * priorHands) / (handCount + priorHands);
    final lowChong = (1.0 - (smoothedChong * 4).clamp(0.0, 1.0));
    final lossRate = losses / games;
    final raw = (lowChong * 0.45 + firstRate * 0.35 + (1 - lossRate) * 0.2)
        .clamp(0.0, 1.0);
    final w = games / (games + 4.0);
    return (0.50 * (1 - w) + raw * w).clamp(0.0, 1.0);
  }

  /// 攻擊 0–1（若有併入 AI 訓練打法風格則採用加權後數值）。
  double get attack => (styleAttackOverride ?? dailyAttack).clamp(0.0, 1.0);

  /// 防守 0–1（若有併入 AI 訓練打法風格則採用加權後數值）。
  double get defense => (styleDefenseOverride ?? dailyDefense).clamp(0.0, 1.0);

  bool get hasStyleData =>
      games > 0 ||
      (styleAttackOverride != null && styleDefenseOverride != null);

  /// 雀魂風標籤。
  String get styleLabel {
    final a = attack;
    final d = defense;
    if (!hasStyleData) return '未有戰績';
    if (a >= 0.62 && a - d >= 0.12) return '超攻擊型';
    if (d >= 0.62 && d - a >= 0.12) return '超防守型';
    if (a >= 0.55 && a - d >= 0.04) return '攻擊型';
    if (d >= 0.55 && d - a >= 0.04) return '防守型';
    return '均衡型';
  }
}

/// 由已篩模式嘅牌局計個人戰績。
PlayStyleStats playStyleOf(String playerId, Iterable<SessionRecord> records) {
  var games = 0, firsts = 0, seconds = 0;
  var wins = 0, losses = 0, evens = 0, net = 0;
  var winSum = 0, lossSum = 0;
  var hu = 0, zimo = 0, chong = 0, handCount = 0;
  var dealerHands = 0, dealerWins = 0;
  final recentPlaces = <int>[];

  final mine = [
    for (final r in records)
      if (r.includes(playerId)) r,
  ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  for (final r in mine) {
    final n = r.nets[playerId] ?? 0;
    games += 1;
    net += n;
    final place = placementOf(playerId, r.nets);
    if (place > 0) recentPlaces.add(place);
    if (place == 1) firsts += 1;
    if (place == 2) seconds += 1;
    switch (outcomeOf(n)) {
      case Outcome.win:
        wins += 1;
        winSum += n;
      case Outcome.loss:
        losses += 1;
        lossSum += n;
      case Outcome.even:
        evens += 1;
    }
    final c = r.counts[playerId];
    if (c != null) {
      hu += c.hu;
      zimo += c.zimo;
      chong += c.chong;
      dealerHands += c.dealerHands;
      dealerWins += c.dealerWins;
    }
    if (r.handCount > 0) handCount += r.handCount;
  }

  return PlayStyleStats(
    games: games,
    firsts: firsts,
    seconds: seconds,
    wins: wins,
    losses: losses,
    evens: evens,
    net: net,
    winSum: winSum,
    lossSum: lossSum,
    hu: hu,
    zimo: zimo,
    chong: chong,
    handCount: handCount,
    dealerHands: dealerHands,
    dealerWins: dealerWins,
    recentPlacements: recentPlaces.take(5).toList(),
  );
}

/// 由伺服器 play-style JSON 讀 recentPlacements（新→舊，1=一位）；冇就空。
List<int> parseRecentPlacements(Object? raw) {
  if (raw is! List) return const [];
  final out = <int>[];
  for (final e in raw) {
    final n = e is num ? e.toInt() : int.tryParse('$e');
    if (n == null || n < 1) continue;
    out.add(n.clamp(1, 4));
    if (out.length >= 5) break;
  }
  return out;
}

/// 若 API 有帶 recentPlacements，用佢覆蓋 [base] 嘅走势（好友遠端檔）。
PlayStyleStats withRecentPlacements(PlayStyleStats base, List<int> places) {
  if (places.isEmpty) return base;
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
    recentPlacements: places.take(5).toList(),
  );
}

/// 由座位＋逐鋪贏家重建莊家連莊（開枱東位＝座位 0）。
///
/// [seatIds] 開枱四位；[hands] 按鋪序：每鋪贏家 id 列表（流局／炸糊空）；
/// [swaps] afterHand 之後換人。
({Map<String, int> dealerHands, Map<String, int> dealerWins})
    reconstructDealerStats({
  required List<String> seatIds,
  required List<List<String>> hands,
  List<({int afterHand, int seat, String outId, String inId})> swaps = const [],
}) {
  final seats = List<String>.of(seatIds);
  if (seats.length != 4) {
    return (dealerHands: const {}, dealerWins: const {});
  }
  var dealerSeat = 0;
  final dHands = <String, int>{};
  final dWins = <String, int>{};
  void applySwapsAfter(int handIndex1Based) {
    for (final w in swaps) {
      if (w.afterHand != handIndex1Based) continue;
      if (w.seat < 0 || w.seat >= seats.length) continue;
      if (seats[w.seat] == w.outId || seats[w.seat] == w.inId) {
        seats[w.seat] = w.inId;
      } else {
        seats[w.seat] = w.inId;
      }
    }
  }

  for (var i = 0; i < hands.length; i++) {
    final dealerId = seats[dealerSeat];
    dHands[dealerId] = (dHands[dealerId] ?? 0) + 1;
    final winners = hands[i];
    if (winners.contains(dealerId)) {
      dWins[dealerId] = (dWins[dealerId] ?? 0) + 1;
      // 連莊：唔轉莊
    } else {
      dealerSeat = (dealerSeat + 1) % 4;
    }
    applySwapsAfter(i + 1);
  }
  return (dealerHands: dHands, dealerWins: dWins);
}
