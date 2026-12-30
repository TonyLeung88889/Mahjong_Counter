/// 戰績計算：純 Dart，唔掂 Flutter／資料庫，方便單元測試。
///
/// 單位係「一場牌局」，唔係一鋪：一場淨贏 > 0 就當贏，< 0 當輸，= 0 當和。
library;

import 'package:scoring/scoring.dart' show GameMode;

class TransferRecord {
  const TransferRecord({
    required this.fromId,
    required this.toId,
    required this.amount,
  });

  final String fromId;
  final String toId;

  /// 金額（可以有 1 位小數；由一場淨額比例分拆得出）。
  final num amount;
}

/// 一場已找數嘅牌局（本機或者伺服器同步返嚟）。
/// 一場入面嘅換人（用參與者 id）。
class SwapRecord {
  const SwapRecord({
    required this.afterHand,
    required this.seat,
    required this.outId,
    required this.inId,
  });
  final int afterHand;
  final int seat;
  final String outId;
  final String inId;
}

/// 一個人喺一場嘅食糊／自摸／出銃次數（同可選莊家統計）。
class PlayerCounts {
  const PlayerCounts({
    this.hu = 0,
    this.zimo = 0,
    this.chong = 0,
    this.dealerHands = 0,
    this.dealerWins = 0,
  });
  final int hu;
  final int zimo;
  final int chong;

  /// 坐莊鋪數（本機由座位＋贏家重建；雲端舊資料可能 0）。
  final int dealerHands;

  /// 坐莊時贏（連莊）。
  final int dealerWins;
}

class SessionRecord {
  const SessionRecord({
    required this.id,
    required this.title,
    required this.startedAt,
    required this.nets,
    required this.names,
    this.groupName,
    this.groupId,
    this.transfers = const [],
    this.remote = false,
    this.swaps = const [],
    this.mode,
    this.counts = const {},
    this.handCount = 0,
    this.live = false,
    this.settledAt,
  });

  /// 港麻／跑馬仔；舊伺服器資料可能冇（null，只計入「全部」）。
  final GameMode? mode;

  /// 參與者 id → 食糊／自摸／出銃（舊資料可能冇）。
  final Map<String, PlayerCounts> counts;

  /// 呢場總鋪數（流局都計）；0 = 未知。
  final int handCount;

  /// 進行中（未找數）。
  final bool live;

  /// 找數時間（上傳伺服器用嚟標完場）。
  final DateTime? settledAt;

  /// 中途換人；有就代表參與者可能多過四個。
  final List<SwapRecord> swaps;

  final String id;
  final String title;
  final String? groupName;

  /// 圈子 id（上傳 guild 統計用）。
  final String? groupId;
  final DateTime startedAt;

  /// 參與者 id → 呢場淨輸贏。
  final Map<String, int> nets;

  /// 參與者 id → 顯示名。
  final Map<String, String> names;

  /// 呢場兩兩之間嘅淨流向（由一場淨額比例分拆，見 [pairFlowsFromNets]）。
  final List<TransferRecord> transfers;

  /// 只喺伺服器有、本機冇嘅牌局。
  final bool remote;

  bool includes(String playerId) => nets.containsKey(playerId);

  /// [a] 喺呢場由 [b] 實際收到嘅淨額（正數 = b 俾 a；負數 = a 俾 b）。
  num netBetween(String a, String b) {
    num sum = 0;
    for (final t in transfers) {
      if (t.fromId == b && t.toId == a) sum += t.amount;
      if (t.fromId == a && t.toId == b) sum -= t.amount;
    }
    return sum;
  }
}

/// 戰績頁嘅玩法篩選。
enum ModeFilter {
  all('全部'),
  hongKong('清章'),
  paoma('跑馬仔'),
  poker('德州');

  const ModeFilter(this.label);
  final String label;

  bool accepts(GameMode? mode) => switch (this) {
        ModeFilter.all => true,
        ModeFilter.hongKong => mode == GameMode.hongKong,
        ModeFilter.paoma => mode == GameMode.paoma,
        ModeFilter.poker => mode == GameMode.poker,
      };

  /// 伺服器 `?mode=` 參數（全部 = 唔加）。
  String? get wireValue => switch (this) {
        ModeFilter.all => null,
        ModeFilter.hongKong => GameMode.hongKong.name,
        ModeFilter.paoma => GameMode.paoma.name,
        ModeFilter.poker => GameMode.poker.name,
      };
}

/// 所有戰績（總數、每場、每月／年、好友對帳）都先用呢個篩，保持一致。
List<SessionRecord> filterByMode(
  Iterable<SessionRecord> records,
  ModeFilter filter,
) =>
    [
      for (final r in records)
        if (filter.accepts(r.mode)) r,
    ];

GameMode? parseGameMode(Object? wire) {
  for (final m in GameMode.values) {
    if (m.name == wire) return m;
  }
  return null;
}

enum Outcome { win, loss, even }

Outcome outcomeOf(int net) =>
    net > 0 ? Outcome.win : (net < 0 ? Outcome.loss : Outcome.even);

class MySession {
  const MySession(this.session, this.net);
  final SessionRecord session;
  final int net;
  Outcome get outcome => outcomeOf(net);
}

class Tally {
  int games = 0;
  int wins = 0;
  int losses = 0;
  int evens = 0;
  int net = 0;

  void add(int sessionNet) {
    games += 1;
    net += sessionNet;
    switch (outcomeOf(sessionNet)) {
      case Outcome.win:
        wins += 1;
      case Outcome.loss:
        losses += 1;
      case Outcome.even:
        evens += 1;
    }
  }

  /// 0–1；未打過係 0。
  double get winRate => games == 0 ? 0 : wins / games;
}

class PlayerSummary {
  PlayerSummary({
    required this.tally,
    required this.sessions,
    this.biggestWin,
    this.biggestLoss,
  });

  final Tally tally;

  /// 新到舊。
  final List<MySession> sessions;

  /// 贏得最多嗰場（冇贏過就 null）。
  final MySession? biggestWin;

  /// 輸得最多嗰場（冇輸過就 null）。
  final MySession? biggestLoss;

  int get games => tally.games;
  int get wins => tally.wins;
  int get losses => tally.losses;
  int get evens => tally.evens;
  int get net => tally.net;
  double get winRate => tally.winRate;
}

List<SessionRecord> _mine(String meId, Iterable<SessionRecord> records) {
  final list = [
    for (final r in records)
      if (r.includes(meId)) r,
  ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  return list;
}

PlayerSummary summarize(String meId, Iterable<SessionRecord> records) {
  final tally = Tally();
  final sessions = <MySession>[];
  MySession? best;
  MySession? worst;
  for (final r in _mine(meId, records)) {
    final s = MySession(r, r.nets[meId] ?? 0);
    sessions.add(s);
    tally.add(s.net);
    if (s.net > 0 && (best == null || s.net > best.net)) best = s;
    if (s.net < 0 && (worst == null || s.net < worst.net)) worst = s;
  }
  return PlayerSummary(
    tally: tally,
    sessions: sessions,
    biggestWin: best,
    biggestLoss: worst,
  );
}

class PeriodStat {
  PeriodStat({required this.year, this.month});

  final int year;

  /// 1–12；年度統計係 null。
  final int? month;
  final Tally tally = Tally();

  String get label => month == null ? '$year年' : '$year年$month月';
  int get games => tally.games;
  int get wins => tally.wins;
  int get losses => tally.losses;
  int get evens => tally.evens;
  int get net => tally.net;
  double get winRate => tally.winRate;
}

List<PeriodStat> _byPeriod(
  String meId,
  Iterable<SessionRecord> records, {
  required bool monthly,
}) {
  final map = <int, PeriodStat>{};
  for (final r in _mine(meId, records)) {
    final d = r.startedAt.toLocal();
    final key = monthly ? d.year * 100 + d.month : d.year;
    final p = map.putIfAbsent(
      key,
      () => PeriodStat(year: d.year, month: monthly ? d.month : null),
    );
    p.tally.add(r.nets[meId] ?? 0);
  }
  final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
  return [for (final k in keys) map[k]!];
}

/// 每月：新到舊。
List<PeriodStat> monthlyStats(String meId, Iterable<SessionRecord> records) =>
    _byPeriod(meId, records, monthly: true);

/// 每年：新到舊。
List<PeriodStat> yearlyStats(String meId, Iterable<SessionRecord> records) =>
    _byPeriod(meId, records, monthly: false);

class FriendBalance {
  FriendBalance({required this.otherId, required this.name});

  final String otherId;
  String name;

  /// 一齊打過幾多場。
  int games = 0;

  /// 由一場淨額比例分拆：正數 = 佢輸咗俾你；負數 = 你輸咗俾佢。
  num net = 0;

  /// 一齊打嗰啲場，你自己嘅總淨輸贏。
  int myNetInShared = 0;

  DateTime? lastPlayed;

  /// 最近一場一齊打嘅局名（同名未連結臨時玩家區分用）。
  String? latestSessionTitle;
}

/// 你同每個牌友嘅輸贏，以場計。按金額大細排（輸得最多／贏得最多行先）。
List<FriendBalance> friendBalances(
  String meId,
  Iterable<SessionRecord> records,
) {
  final map = <String, FriendBalance>{};
  for (final r in _mine(meId, records)) {
    for (final other in r.nets.keys) {
      if (other == meId) continue;
      final b = map.putIfAbsent(
        other,
        () => FriendBalance(otherId: other, name: r.names[other] ?? other),
      );
      b.games += 1;
      b.net += r.netBetween(meId, other);
      b.myNetInShared += r.nets[meId] ?? 0;
      if (b.lastPlayed == null || r.startedAt.isAfter(b.lastPlayed!)) {
        b.lastPlayed = r.startedAt;
        b.name = r.names[other] ?? b.name;
        b.latestSessionTitle = r.title;
      }
    }
  }
  final list = map.values.toList()
    ..sort((a, b) {
      final c = b.net.abs().compareTo(a.net.abs());
      if (c != 0) return c;
      return b.games.compareTo(a.games);
    });
  return list;
}

class SharedSession {
  const SharedSession({
    required this.session,
    required this.myNet,
    required this.theirNet,
    required this.between,
  });

  final SessionRecord session;
  final int myNet;
  final int theirNet;

  /// 正數 = 佢俾你。
  final num between;
}

class HeadToHeadPeriod {
  HeadToHeadPeriod({
    required this.year,
    this.month,
    required this.sessions,
  });

  final int year;

  /// 1–12；年度統計係 null。
  final int? month;

  /// 該時段一齊打過嘅場（新到舊）。
  final List<SharedSession> sessions;

  String get key => month == null
      ? '$year'
      : '${year.toString().padLeft(4, '0')}-${month!.toString().padLeft(2, '0')}';

  String get label => month == null ? '$year年' : '$year年$month月';

  int get games => sessions.length;

  /// 正數 = 佢總共俾咗你；負數 = 你總共輸咗俾佢。
  num get net => sessions.fold<num>(0, (s, e) => s + e.between);

  int get myNet => sessions.fold(0, (s, e) => s + e.myNet);
  int get theirNet => sessions.fold(0, (s, e) => s + e.theirNet);
  int get myBetter => sessions.where((e) => e.myNet > e.theirNet).length;
  int get theirBetter => sessions.where((e) => e.theirNet > e.myNet).length;
}

class HeadToHead {
  HeadToHead({required this.otherId, required this.sessions});

  final String otherId;

  /// 新到舊。
  final List<SharedSession> sessions;

  int get games => sessions.length;

  /// 正數 = 佢總共俾咗你；負數 = 你總共俾咗佢。
  num get net => sessions.fold<num>(0, (s, e) => s + e.between);

  int get myNet => sessions.fold(0, (s, e) => s + e.myNet);
  int get theirNet => sessions.fold(0, (s, e) => s + e.theirNet);

  /// 同場比較，你嗰場淨額高過佢就算你勝。
  int get myBetter => sessions.where((e) => e.myNet > e.theirNet).length;
  int get theirBetter => sessions.where((e) => e.theirNet > e.myNet).length;

  /// 每年對戰統計（新到舊）。
  List<HeadToHeadPeriod> get byYear {
    final map = <int, List<SharedSession>>{};
    for (final s in sessions) {
      final y = s.session.startedAt.toLocal().year;
      map.putIfAbsent(y, () => <SharedSession>[]).add(s);
    }
    final years = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final y in years) HeadToHeadPeriod(year: y, sessions: map[y]!),
    ];
  }

  /// 每年每月對戰統計（新到舊）。
  List<HeadToHeadPeriod> get byMonth {
    final map = <int, List<SharedSession>>{};
    final meta = <int, ({int year, int month})>{};
    for (final s in sessions) {
      final d = s.session.startedAt.toLocal();
      final k = d.year * 100 + d.month;
      map.putIfAbsent(k, () => <SharedSession>[]).add(s);
      meta[k] = (year: d.year, month: d.month);
    }
    final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final k in keys)
        HeadToHeadPeriod(
          year: meta[k]!.year,
          month: meta[k]!.month,
          sessions: map[k]!,
        ),
    ];
  }

  /// 有對戰紀錄嘅年份（新到舊）。
  List<int> get availableYears => [for (final p in byYear) p.year];
}

/// 按本地年份／月份篩選牌局；year 或 month 為 null 代表唔限。
List<SessionRecord> filterByPeriod(
  Iterable<SessionRecord> records, {
  int? year,
  int? month,
}) {
  if (year == null && month == null) return records.toList();
  return [
    for (final r in records)
      if ((year == null || r.startedAt.toLocal().year == year) &&
          (month == null || r.startedAt.toLocal().month == month))
        r,
  ];
}

HeadToHead headToHead(
  String meId,
  String otherId,
  Iterable<SessionRecord> records,
) {
  return HeadToHead(
    otherId: otherId,
    sessions: [
      for (final r in _mine(meId, records))
        if (r.includes(otherId))
          SharedSession(
            session: r,
            myNet: r.nets[meId] ?? 0,
            theirNet: r.nets[otherId] ?? 0,
            between: r.netBetween(meId, otherId),
          ),
    ],
  );
}

/// 頭像冇相時用嘅縮寫：中文取第一個字，英文取頭兩個字嘅首字母。
String initialsFor(String name) {
  final t = name.trim();
  if (t.isEmpty) return '?';
  final first = t.runes.first;
  final isLatin = first < 0x0250;
  if (!isLatin) return String.fromCharCode(first);
  final words = t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final letters = [
    for (final w in words.take(2)) String.fromCharCode(w.runes.first),
  ];
  return letters.join().toUpperCase();
}

/// 將多個來源嘅牌局合併：同 id 只留第一個（本機優先）。
List<SessionRecord> mergeRecords(
  Iterable<SessionRecord> local,
  Iterable<SessionRecord> remote,
) {
  final seen = <String>{};
  return [
    for (final r in [...local, ...remote])
      if (seen.add(r.id)) r,
  ];
}

/// 將金額四捨五入到 2 位小數（接受總和有極細誤差）。
num round2(num v) {
  final r = (v * 100).round() / 100;
  // 整數用 int，避免 JSON 編出 60.0 被舊伺服器 `amount is! int` 拒收。
  return r == r.roundToDouble() ? r.round() : r;
}

/// 舊別名（保留相容）：四捨五入到 2 位小數。
num round1(num v) => round2(v);

/// 「總共輸給你／贏你」：用**一場淨額**比例分拆，唔係逐鋪流水。
///
/// - 贏家之間唔互轉
/// - 每個輸家將自己嘅輸額按各贏家佔總贏嘅比例分俾各贏家
/// - 每筆 TransferRecord 四捨五入到 2 位小數
///
/// 例：A +100、B +50、C −90、D −60 → 總贏 150
/// C→A 60、C→B 30、D→A 40、D→B 20。
List<TransferRecord> pairFlowsFromNets(Map<String, int> nets) {
  final winners = [
    for (final e in nets.entries)
      if (e.value > 0) e,
  ]..sort((a, b) => a.key.compareTo(b.key));
  final losers = [
    for (final e in nets.entries)
      if (e.value < 0) e,
  ]..sort((a, b) => a.key.compareTo(b.key));
  final totalWin = winners.fold<int>(0, (s, e) => s + e.value);
  if (totalWin <= 0 || losers.isEmpty) return const [];

  final net = <String, num>{}; // 'a|b'（a < b）：正數 = b 俾 a
  void add(String from, String to, num amount) {
    if (amount == 0 || from == to) return;
    amount = round2(amount);
    if (amount == 0) return;
    if (to.compareTo(from) < 0) {
      net.update('$to|$from', (v) => v + amount, ifAbsent: () => amount);
    } else {
      net.update('$from|$to', (v) => v - amount, ifAbsent: () => -amount);
    }
  }

  for (final loser in losers) {
    final loss = -loser.value;
    for (final w in winners) {
      add(loser.key, w.key, loss * (w.value / totalWin));
    }
  }
  return [
    for (final e in net.entries)
      if (e.value != 0)
        () {
          final parts = e.key.split('|');
          final v = round2(e.value);
          return v > 0
              ? TransferRecord(fromId: parts[1], toId: parts[0], amount: v)
              : TransferRecord(fromId: parts[0], toId: parts[1], amount: -v);
        }(),
  ];
}

/// 舊介面：將各鋪加總成淨額再比例分拆（同 [pairFlowsFromNets]）。
/// 保留俾舊測試／呼叫；新邏輯以場淨額為準。
List<TransferRecord> pairFlows(Iterable<Map<String, int>> hands) {
  final nets = <String, int>{};
  for (final hand in hands) {
    for (final e in hand.entries) {
      nets[e.key] = (nets[e.key] ?? 0) + e.value;
    }
  }
  return pairFlowsFromNets(nets);
}
