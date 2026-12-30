/// 年度回顧（每年 1 月 1 日 Recap）：總贏、總輸、淨輸贏、年度稱號與焦點統計。
library;

import 'session_stats.dart';

class AnnualTitle {
  const AnnualTitle({
    required this.title,
    required this.emoji,
    required this.subtitle,
  });

  final String title;
  final String emoji;
  final String subtitle;
}

class AnnualRecap {
  const AnnualRecap({
    required this.year,
    required this.games,
    required this.wins,
    required this.losses,
    required this.evens,
    required this.totalWon,
    required this.totalLost,
    required this.net,
    required this.winRate,
    required this.award,
    this.biggestWin,
    this.biggestLoss,
    this.bestMonth,
    this.worstMonth,
    this.topDonor,
    this.topNemesis,
  });

  final int year;
  final int games;
  final int wins;
  final int losses;
  final int evens;

  /// 全年所有贏錢場次合計（≥ 0）。
  final int totalWon;

  /// 全年所有輸錢場次合計（以正數儲存，顯示為負數；≥ 0）。
  final int totalLost;

  /// 全年淨輸贏（totalWon - totalLost）。
  final int net;

  /// 0–1。
  final double winRate;

  /// 年度稱號。
  final AnnualTitle award;

  final MySession? biggestWin;
  final MySession? biggestLoss;
  final PeriodStat? bestMonth;
  final PeriodStat? worstMonth;

  /// 佢輸最多俾你（net > 0）。
  final FriendBalance? topDonor;

  /// 你輸最多俾佢（net < 0）。
  final FriendBalance? topNemesis;
}

/// 列出用戶有已找數紀錄嘅年份（新到舊）。
List<int> availableRecapYears(
  String meId,
  Iterable<SessionRecord> records,
) {
  final years = <int>{};
  for (final r in records) {
    if (!r.includes(meId)) continue;
    years.add(r.startedAt.toLocal().year);
  }
  final list = years.toList()..sort((a, b) => b.compareTo(a));
  return list;
}

/// 判斷而家係咪元旦年度回顧期間（1 月 1 日至 1 月 14 日）。
bool isNewYearRecapWindow(DateTime now) => now.month == 1 && now.day <= 14;

/// 若處於元旦期間且上一年有戰績又未標記已睇，回傳應顯示嘅年份（否則 null）。
int? pendingJan1RecapYear(
  DateTime now,
  Iterable<int> availableYears, {
  Set<int> seenYears = const {},
}) {
  if (!isNewYearRecapWindow(now)) return null;
  final prev = now.year - 1;
  if (seenYears.contains(prev)) return null;
  if (!availableYears.contains(prev)) return null;
  return prev;
}

/// 根據全年戰績頒發港式麻雀稱號。
AnnualTitle awardForRecap({
  required int games,
  required int totalWon,
  required int totalLost,
  required int net,
  required double winRate,
}) {
  if (games == 0) {
    return const AnnualTitle(
      title: '隱世高人',
      emoji: '隱',
      subtitle: '呢一年未開過枱，零輸零贏已經贏咗一半',
    );
  }
  if (net > 0 && winRate >= 0.70 && games >= 5) {
    return const AnnualTitle(
      title: '雀神降世',
      emoji: '神',
      subtitle: '全年勝率破七成，牌友見到你開枱都要先抖一抖',
    );
  }
  if (net > 0 && winRate >= 0.55) {
    return const AnnualTitle(
      title: '長勝將軍',
      emoji: '將',
      subtitle: '牌運同技術兼備，全場最穩食糊王',
    );
  }
  if (net > 0 && totalLost > 0 && totalWon >= totalLost * 1.5) {
    return const AnnualTitle(
      title: '大殺四方',
      emoji: '殺',
      subtitle: '贏得夠狠、收得夠靚，年尾荷包漲卜卜',
    );
  }
  if (net > 0) {
    return const AnnualTitle(
      title: '穩健贏家',
      emoji: '穩',
      subtitle: '有贏有輸，但笑到最後嗰個依然係你',
    );
  }
  if (net == 0) {
    return const AnnualTitle(
      title: '太極宗師',
      emoji: '和',
      subtitle: '打足一年唔輸唔贏，佛系養生、志在參與',
    );
  }
  if (games >= 10 && winRate <= 0.30) {
    return const AnnualTitle(
      title: '慈善雀王',
      emoji: '善',
      subtitle: '全年默默派彩，牌友圈最佳年度贊助商',
    );
  }
  if (totalWon > 0 && totalLost >= totalWon * 2) {
    return const AnnualTitle(
      title: '散財童子',
      emoji: '散',
      subtitle: '逢打必派錢，新一年記住換過張旺椅',
    );
  }
  if (winRate >= 0.45) {
    return const AnnualTitle(
      title: '只差一隻',
      emoji: '聽',
      subtitle: '其實贏過唔少場，可惜關鍵局輸多咗少少',
    );
  }
  return const AnnualTitle(
    title: '熱血陪打員',
    emoji: '友',
    subtitle: '勝負乃兵家常事，最緊要係同班朋友開開心心',
  );
}

/// 計算指定年份嘅年度回顧。
AnnualRecap buildAnnualRecap(
  String meId,
  Iterable<SessionRecord> records,
  int year,
) {
  final yearRecords = filterByPeriod(records, year: year);
  final summary = summarize(meId, yearRecords);
  var totalWon = 0;
  var totalLost = 0;
  for (final s in summary.sessions) {
    if (s.net > 0) {
      totalWon += s.net;
    } else if (s.net < 0) {
      totalLost += -s.net;
    }
  }
  final months = monthlyStats(meId, yearRecords);
  PeriodStat? bestMonth;
  PeriodStat? worstMonth;
  for (final m in months) {
    if (m.net > 0 && (bestMonth == null || m.net > bestMonth.net)) {
      bestMonth = m;
    }
    if (m.net < 0 && (worstMonth == null || m.net < worstMonth.net)) {
      worstMonth = m;
    }
  }
  final friends = friendBalances(meId, yearRecords);
  FriendBalance? topDonor;
  FriendBalance? topNemesis;
  for (final f in friends) {
    if (f.net > 0 && (topDonor == null || f.net > topDonor.net)) {
      topDonor = f;
    }
    if (f.net < 0 && (topNemesis == null || f.net < topNemesis.net)) {
      topNemesis = f;
    }
  }
  final award = awardForRecap(
    games: summary.games,
    totalWon: totalWon,
    totalLost: totalLost,
    net: summary.net,
    winRate: summary.winRate,
  );
  return AnnualRecap(
    year: year,
    games: summary.games,
    wins: summary.wins,
    losses: summary.losses,
    evens: summary.evens,
    totalWon: totalWon,
    totalLost: totalLost,
    net: summary.net,
    winRate: summary.winRate,
    award: award,
    biggestWin: summary.biggestWin,
    biggestLoss: summary.biggestLoss,
    bestMonth: bestMonth,
    worstMonth: worstMonth,
    topDonor: topDonor,
    topNemesis: topNemesis,
  );
}
