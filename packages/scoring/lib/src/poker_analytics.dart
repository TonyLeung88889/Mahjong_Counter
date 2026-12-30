/// GGPoker Smart HUD & PokerCraft 風格德州撲克技術分析引擎（純 Dart）。
/// 支援從手牌備註內嵌的 `pkmeta:` 遙測資料解析 VPIP、PFR、ATS、3-Bet、
/// C-Bet（CB / FCB / CCB / RCB）、WTSD、WMSD、TAF、BB/100、藍紅線與位置拆解。
library;

import 'dart:convert';

import 'models.dart';
import 'paoma.dart';
import 'poker.dart';
import 'sanitizer.dart';
import 'session.dart';

const String pokerTelemetryPrefix = 'pkmeta:';
const int maxPokerTelemetryBytes = 8 * 1024;
const int maxPokerTelemetrySeats = 12;

/// 單筆德州行動遙測。
class PokerTelemetryAction {
  const PokerTelemetryAction({
    required this.playerId,
    required this.street,
    required this.type,
    this.amount = 0,
  });

  final String playerId;

  /// 'preflop' | 'flop' | 'turn' | 'river'
  final String street;

  /// 'fold' | 'check' | 'call' | 'bet' | 'raise' | 'allIn'
  final String type;
  final int amount;

  Map<String, dynamic> toJson() => {
        'p': playerId,
        's': street,
        't': type,
        if (amount > 0) 'a': amount,
      };

  static const Set<String> _validStreets = {
    'preflop',
    'flop',
    'turn',
    'river',
  };
  static const Set<String> _validTypes = {
    'fold',
    'check',
    'call',
    'bet',
    'raise',
    'allIn',
  };

  static PokerTelemetryAction? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final p = raw['p']?.toString() ?? '';
    final s = raw['s']?.toString() ?? '';
    final t = raw['t']?.toString() ?? '';
    final a = (raw['a'] as num?)?.toInt() ?? 0;
    if (p.isEmpty || p.length > 64) return null;
    if (!_validStreets.contains(s) || !_validTypes.contains(t)) return null;
    return PokerTelemetryAction(
      playerId: sanitizeSingleLine(p, maxLength: 64),
      street: s,
      type: t,
      amount: a < 0 ? 0 : a,
    );
  }
}

/// 單手德州撲克遙測（以 `pkmeta:{json}` 存入 `HandResult.note`，保持向後相容）。
class PokerHandTelemetry {
  const PokerHandTelemetry({
    required this.seatIds,
    required this.buttonIndex,
    required this.bigBlind,
    required this.wentToShowdown,
    required this.actions,
    this.reachedStreet = 'preflop',
    this.userNote,
  });

  final List<String> seatIds;
  final int buttonIndex;
  final int bigBlind;
  final bool wentToShowdown;
  final String reachedStreet;
  final List<PokerTelemetryAction> actions;
  final String? userNote;

  Map<String, dynamic> toJson() => {
        'v': 1,
        'seats': seatIds.take(maxPokerTelemetrySeats).toList(),
        'btn': buttonIndex,
        'bb': bigBlind,
        'sd': wentToShowdown,
        'st': reachedStreet,
        'act': [for (final a in actions.take(120)) a.toJson()],
      };

  static PokerHandTelemetry? fromJson(Map<String, dynamic> j, {String? userNote}) {
    final seatsRaw = j['seats'];
    if (seatsRaw is! List || seatsRaw.isEmpty || seatsRaw.length > maxPokerTelemetrySeats) {
      return null;
    }
    final seats = <String>[
      for (final s in seatsRaw)
        if (s is String && s.isNotEmpty) sanitizeSingleLine(s, maxLength: 64),
    ];
    if (seats.length < 2) return null;
    final btn = ((j['btn'] as num?)?.toInt() ?? 0).clamp(0, seats.length - 1);
    final bb = (j['bb'] as num?)?.toInt() ?? 2;
    final sd = j['sd'] == true;
    final st = j['st']?.toString() ?? 'preflop';
    final actRaw = j['act'];
    final acts = <PokerTelemetryAction>[];
    if (actRaw is List) {
      for (final item in actRaw.take(120)) {
        final parsed = PokerTelemetryAction.fromJson(item);
        if (parsed != null) acts.add(parsed);
      }
    }
    return PokerHandTelemetry(
      seatIds: List.unmodifiable(seats),
      buttonIndex: btn,
      bigBlind: bb > 0 ? bb : 2,
      wentToShowdown: sd,
      reachedStreet: st,
      actions: List.unmodifiable(acts),
      userNote: userNote,
    );
  }
}

/// 將遙測與可選人類備註編碼為 `HandResult.note`。
String encodePokerHandNote(PokerHandTelemetry telemetry, {String? userNote}) {
  final cleanUser = userNote == null ? '' : sanitizeSingleLine(userNote, maxLength: 160);
  final payload = '$pokerTelemetryPrefix${jsonEncode(telemetry.toJson())}';
  if (utf8.encode(payload).length > maxPokerTelemetryBytes) {
    return cleanUser;
  }
  return cleanUser.isEmpty ? payload : '$cleanUser\n$payload';
}

/// 安全解析 `HandResult.note` 內的 `pkmeta:` 遙測（8 KB 上限、欄位白名單、畸形時靜默忽略）。
PokerHandTelemetry? decodePokerHandNote(String? note) {
  if (note == null || note.isEmpty) return null;
  final idx = note.indexOf(pokerTelemetryPrefix);
  if (idx < 0) return null;
  final rawJson = note.substring(idx + pokerTelemetryPrefix.length).trim();
  if (utf8.encode(rawJson).length > maxPokerTelemetryBytes) return null;
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) return null;
    final prefix = note.substring(0, idx).trim();
    return PokerHandTelemetry.fromJson(
      decoded,
      userNote: prefix.isEmpty ? null : prefix,
    );
  } catch (_) {
    return null;
  }
}

/// 供流水介面顯示用：隱藏底層 `pkmeta:{...}` JSON，只回傳乾淨嘅人類備註（若有）。
String? formatPokerHandNoteForDisplay(String? note) {
  if (note == null || note.isEmpty) return null;
  final idx = note.indexOf(pokerTelemetryPrefix);
  if (idx < 0) return note;
  final human = note.substring(0, idx).trim();
  return human.isEmpty ? null : human;
}

/// 依人數與 Button 座位計算標準德州位置名（BTN / SB / BB / UTG / MP / CO）。
String pokerPositionName({
  required int seatIndex,
  required int buttonIndex,
  required int tableSize,
}) {
  if (tableSize <= 2) {
    return seatIndex == buttonIndex ? 'BTN/SB' : 'BB';
  }
  final rel = (seatIndex - buttonIndex + tableSize) % tableSize;
  if (rel == 0) return 'BTN';
  if (rel == 1) return 'SB';
  if (rel == 2) return 'BB';
  if (rel == tableSize - 1) return 'CO';
  if (rel == 3) return 'UTG';
  return 'MP';
}

/// 單一位置嘅盈利表現。
class PokerPositionStats {
  const PokerPositionStats({
    required this.position,
    required this.hands,
    required this.netChips,
    required this.bbPer100,
    required this.vpip,
    required this.pfr,
  });

  final String position;
  final int hands;
  final int netChips;
  final double bbPer100;
  final double? vpip;
  final double? pfr;
}

/// GGPoker Smart HUD 風格單一玩家指標。
class PokerHudStats {
  const PokerHudStats({
    required this.playerId,
    required this.playerName,
    required this.handsTotal,
    required this.trackedHands,
    required this.totalNetChips,
    required this.bbPer100,
    required this.showdownNetChips,
    required this.nonShowdownNetChips,
    required this.vpip,
    required this.pfr,
    required this.ats,
    required this.threeBet,
    required this.cBet,
    required this.foldToCBet,
    required this.callCBet,
    required this.raiseCBet,
    required this.wtsd,
    required this.wmsd,
    required this.taf,
    required this.archetype,
    required this.positions,
  });

  final String playerId;
  final String playerName;
  final int handsTotal;
  final int trackedHands;
  final int totalNetChips;
  final double bbPer100;

  /// 藍線（Showdown Winnings）
  final int showdownNetChips;

  /// 紅線（Non-Showdown Winnings）
  final int nonShowdownNetChips;

  // Smart HUD 核心指標（0.0–1.0；無樣本時為 null）
  final double? vpip;
  final double? pfr;
  final double? ats;
  final double? threeBet;
  final double? cBet;
  final double? foldToCBet;
  final double? callCBet;
  final double? raiseCBet;
  final double? wtsd;
  final double? wmsd;

  /// Total Aggression Factor = (Bet + Raise) / Call
  final double? taf;

  /// 牌風原型（例如 TAG 緊兇、LAG 鬆兇、Nit 岩石、Calling Station 跟注站）
  final String archetype;

  final List<PokerPositionStats> positions;
}

/// 德州撲克整體分析報告。
class PokerAnalyticsReport {
  const PokerAnalyticsReport({
    required this.sessionCount,
    required this.totalHands,
    required this.trackedHands,
    required this.players,
    this.coverageNote,
  });

  final int sessionCount;
  final int totalHands;
  final int trackedHands;
  final List<PokerHudStats> players;

  /// 當部分或全部場次為「有籌碼散場」或舊場（無逐手行動遙測）時顯示清楚覆蓋說明。
  final String? coverageNote;
}

class _PosAcc {
  _PosAcc(this.pos);
  final String pos;
  int hands = 0;
  int net = 0;
  double bbSum = 0;
  int vpipNum = 0;
  int pfrNum = 0;
}

class _HudAcc {
  _HudAcc(this.id, this.name);
  final String id;
  String name;
  int handsTotal = 0;
  int trackedHands = 0;
  int totalNet = 0;
  double totalBbWon = 0;
  int sdNet = 0;
  int nonSdNet = 0;

  int vpipOpp = 0;
  int vpipNum = 0;
  int pfrOpp = 0;
  int pfrNum = 0;
  int atsOpp = 0;
  int atsNum = 0;
  int threeBetOpp = 0;
  int threeBetNum = 0;
  int cbOpp = 0;
  int cbNum = 0;
  int facingCbOpp = 0;
  int fcbNum = 0;
  int ccbNum = 0;
  int rcbNum = 0;
  int sawFlop = 0;
  int wentSd = 0;
  int wonSd = 0;
  int aggressiveActs = 0;
  int callActs = 0;

  final Map<String, _PosAcc> positions = {};
}

final RegExp _pokerUuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

bool _isPokerUuid(String s) => _pokerUuidRe.hasMatch(s.trim());

String _resolvePokerName(
  String id,
  String? candidate,
  Map<String, String> playerNames,
) {
  final mapped = playerNames[id]?.trim();
  if (mapped != null && mapped.isNotEmpty && !_isPokerUuid(mapped)) {
    return mapped;
  }
  final clean = candidate?.trim();
  if (clean != null && clean.isNotEmpty && !_isPokerUuid(clean) && clean != id) {
    return clean;
  }
  if (clean != null && clean.isNotEmpty && !_isPokerUuid(clean)) {
    return clean;
  }
  return '未命名牌友';
}

/// 分析一組德州撲克 [GameSession]，輸出 GGPoker Smart HUD & PokerCraft 風格報告。
PokerAnalyticsReport analyzePokerSessions(
  List<GameSession> sessions, {
  Map<String, String> playerNames = const {},
}) {
  final pokerSessions = [
    for (final s in sessions)
      if (s.rules.mode == GameMode.poker) s,
  ];
  final accs = <String, _HudAcc>{};
  var totalHands = 0;
  var trackedHands = 0;
  var hasChipsModeSession = false;

  _HudAcc accFor(String id, String? candidate) {
    final resolved = _resolvePokerName(id, candidate, playerNames);
    final a = accs.putIfAbsent(id, () => _HudAcc(id, resolved));
    if (resolved != '未命名牌友' && (a.name == '未命名牌友' || _isPokerUuid(a.name))) {
      a.name = resolved;
    }
    return a;
  }

  for (final session in pokerSessions) {
    final cfg = session.rules.poker;
    if (cfg.mode == PokerMode.chips) hasChipsModeSession = true;
    final defaultBb = cfg.bigBlind > 0 ? cfg.bigBlind : 2;

    for (final p in session.participants) {
      final a = accFor(p.id, p.name);
      if (p.name.isNotEmpty && !_isPokerUuid(p.name)) a.name = p.name;
    }

    for (final hand in session.hands) {
      totalHands += 1;
      final tel = decodePokerHandNote(hand.note);
      final hasValidTel = tel != null && tel.actions.isNotEmpty;
      final bb = tel?.bigBlind ?? defaultBb;

      for (final d in hand.deltas) {
        final a = accFor(d.playerId, session.playerById(d.playerId).name);
        a.handsTotal += 1;
        a.totalNet += d.amount;
        a.totalBbWon += d.amount / bb;
        if (hasValidTel) {
          if (tel.wentToShowdown) {
            a.sdNet += d.amount;
          } else {
            a.nonSdNet += d.amount;
          }
        }
      }

      if (!hasValidTel) continue;
      trackedHands += 1;
      _accumulateTelemetryHand(accs, session, hand, tel, playerNames);
    }
  }

  double? ratio(int num, int den) => den <= 0 ? null : (num / den).clamp(0.0, 1.0);

  final list = <PokerHudStats>[];
  for (final a in accs.values) {
    if (a.handsTotal < a.trackedHands) a.handsTotal = a.trackedHands;
    final hasTelemetry = a.trackedHands > 0;
    final vpip = hasTelemetry ? ratio(a.vpipNum, a.vpipOpp) : null;
    final pfr = hasTelemetry ? ratio(a.pfrNum, a.pfrOpp) : null;
    final ats = hasTelemetry ? ratio(a.atsNum, a.atsOpp) : null;
    final threeBet = hasTelemetry ? ratio(a.threeBetNum, a.threeBetOpp) : null;
    final cb = hasTelemetry ? ratio(a.cbNum, a.cbOpp) : null;
    final fcb = hasTelemetry ? ratio(a.fcbNum, a.facingCbOpp) : null;
    final ccb = hasTelemetry ? ratio(a.ccbNum, a.facingCbOpp) : null;
    final rcb = hasTelemetry ? ratio(a.rcbNum, a.facingCbOpp) : null;
    final wtsd = hasTelemetry ? ratio(a.wentSd, a.sawFlop) : null;
    final wmsd = hasTelemetry ? ratio(a.wonSd, a.wentSd) : null;
    final double? taf = !hasTelemetry
        ? null
        : (a.callActs > 0
            ? a.aggressiveActs / a.callActs
            : (a.aggressiveActs > 0 ? a.aggressiveActs.toDouble() : null));

    final bb100 =
        a.handsTotal == 0 ? 0.0 : (a.totalBbWon / a.handsTotal) * 100.0;

    final posList = [
      for (final p in a.positions.values)
        PokerPositionStats(
          position: p.pos,
          hands: p.hands,
          netChips: p.net,
          bbPer100: p.hands == 0 ? 0.0 : (p.bbSum / p.hands) * 100.0,
          vpip: p.hands == 0 ? null : p.vpipNum / p.hands,
          pfr: p.hands == 0 ? null : p.pfrNum / p.hands,
        ),
    ]..sort((x, y) => y.netChips.compareTo(x.netChips));

    list.add(PokerHudStats(
      playerId: a.id,
      playerName: a.name,
      handsTotal: a.handsTotal,
      trackedHands: a.trackedHands,
      totalNetChips: a.totalNet,
      bbPer100: bb100,
      showdownNetChips: a.sdNet,
      nonShowdownNetChips: a.nonSdNet,
      vpip: vpip,
      pfr: pfr,
      ats: ats,
      threeBet: threeBet,
      cBet: cb,
      foldToCBet: fcb,
      callCBet: ccb,
      raiseCBet: rcb,
      wtsd: wtsd,
      wmsd: wmsd,
      taf: taf,
      archetype: _classifyPokerArchetype(
        trackedHands: a.trackedHands,
        vpip: vpip,
        pfr: pfr,
        taf: taf,
      ),
      positions: List.unmodifiable(posList),
    ));
  }

  list.sort((a, b) => b.totalNetChips.compareTo(a.totalNetChips));

  String? coverageNote;
  if (pokerSessions.isEmpty) {
    coverageNote = null;
  } else if (totalHands == 0 && hasChipsModeSession) {
    coverageNote = '目前為有籌碼散場紀錄，未有逐手行動遙測；請用無籌碼逐手記分模式即可解鎖完整 Smart HUD（VPIP / PFR / 3-Bet / C-Bet）。';
  } else if (trackedHands < totalHands) {
    coverageNote =
        '已追蹤 $trackedHands / $totalHands 手完整行動遙測（舊場或未記行動手牌不計入 VPIP/PFR 分母）。';
  }

  return PokerAnalyticsReport(
    sessionCount: pokerSessions.length,
    totalHands: totalHands,
    trackedHands: trackedHands,
    players: List.unmodifiable(list),
    coverageNote: coverageNote,
  );
}

void _accumulateTelemetryHand(
  Map<String, _HudAcc> accs,
  GameSession session,
  HandResult hand,
  PokerHandTelemetry tel,
  Map<String, String> playerNames,
) {
  final seats = tel.seatIds;
  final n = seats.length;
  final posByPlayer = <String, String>{};
  for (var i = 0; i < n; i++) {
    final id = seats[i];
    posByPlayer[id] = pokerPositionName(
      seatIndex: i,
      buttonIndex: tel.buttonIndex,
      tableSize: n,
    );
    final resolved = _resolvePokerName(
      id,
      session.playerById(id).name,
      playerNames,
    );
    final acc = accs.putIfAbsent(id, () => _HudAcc(id, resolved));
    if (resolved != '未命名牌友' && (acc.name == '未命名牌友' || _isPokerUuid(acc.name))) {
      acc.name = resolved;
    }
    acc.trackedHands += 1;
    acc.vpipOpp += 1;
    acc.pfrOpp += 1;
  }

  final preflopVpip = <String>{};
  final preflopPfr = <String>{};
  final foldedPreflop = <String>{};
  final foldedEver = <String>{};
  String? preflopAggressor;
  var preflopRaises = 0;
  var preflopOpenSeen = false;
  final atsChecked = <String>{};
  final threeBetChecked = <String>{};

  // Preflop scan
  for (final act in tel.actions) {
    final acc = accs[act.playerId];
    if (acc == null) continue;

    if (act.type == 'bet' || act.type == 'raise' || act.type == 'allIn') {
      acc.aggressiveActs += 1;
    } else if (act.type == 'call') {
      acc.callActs += 1;
    }

    if (act.street == 'preflop') {
      final pos = posByPlayer[act.playerId] ?? '';
      // ATS: CO / BTN / SB in unopened pot
      if (!preflopOpenSeen &&
          (pos == 'CO' || pos == 'BTN' || pos == 'SB' || pos == 'BTN/SB') &&
          atsChecked.add(act.playerId)) {
        acc.atsOpp += 1;
        if (act.type == 'raise' || act.type == 'bet' || act.type == 'allIn') {
          acc.atsNum += 1;
        }
      }
      // 3-Bet: facing single open raise
      if (preflopRaises == 1 && threeBetChecked.add(act.playerId)) {
        acc.threeBetOpp += 1;
        if (act.type == 'raise' || act.type == 'allIn') {
          acc.threeBetNum += 1;
        }
      }

      if (act.type == 'call' ||
          act.type == 'bet' ||
          act.type == 'raise' ||
          act.type == 'allIn') {
        preflopVpip.add(act.playerId);
        preflopOpenSeen = true;
      }
      if (act.type == 'raise' || act.type == 'bet' || act.type == 'allIn') {
        preflopPfr.add(act.playerId);
        preflopAggressor = act.playerId;
        preflopRaises += 1;
      }
      if (act.type == 'fold') {
        foldedPreflop.add(act.playerId);
        foldedEver.add(act.playerId);
      }
    } else if (act.type == 'fold') {
      foldedEver.add(act.playerId);
    }
  }

  for (final id in preflopVpip) {
    accs[id]?.vpipNum += 1;
  }
  for (final id in preflopPfr) {
    accs[id]?.pfrNum += 1;
  }

  // Flop & C-Bet scan
  final reachedFlop = tel.reachedStreet == 'flop' ||
      tel.reachedStreet == 'turn' ||
      tel.reachedStreet == 'river' ||
      tel.wentToShowdown ||
      tel.actions.any((a) => a.street != 'preflop');

  if (reachedFlop) {
    for (final id in seats) {
      if (!foldedPreflop.contains(id)) {
        accs[id]?.sawFlop += 1;
      }
    }

    var flopBetOccurred = false;
    var cBetMade = false;
    var cBetChecked = false;
    final facingCbChecked = <String>{};

    for (final act in tel.actions) {
      if (act.street != 'flop') continue;
      final acc = accs[act.playerId];
      if (acc == null) continue;

      if (!flopBetOccurred &&
          act.playerId == preflopAggressor &&
          !cBetChecked) {
        cBetChecked = true;
        acc.cbOpp += 1;
        if (act.type == 'bet' || act.type == 'allIn') {
          acc.cbNum += 1;
          cBetMade = true;
          flopBetOccurred = true;
        }
      } else if (cBetMade &&
          act.playerId != preflopAggressor &&
          facingCbChecked.add(act.playerId)) {
        acc.facingCbOpp += 1;
        if (act.type == 'fold') {
          acc.fcbNum += 1;
        } else if (act.type == 'call') {
          acc.ccbNum += 1;
        } else if (act.type == 'raise' || act.type == 'allIn') {
          acc.rcbNum += 1;
        }
      } else if (act.type == 'bet' ||
          act.type == 'raise' ||
          act.type == 'allIn') {
        flopBetOccurred = true;
      }
    }
  }

  // WTSD / WMSD
  if (tel.wentToShowdown) {
    for (final id in seats) {
      if (!foldedEver.contains(id)) {
        final acc = accs[id];
        if (acc != null) {
          acc.wentSd += 1;
          if (hand.winnerIds.contains(id)) {
            acc.wonSd += 1;
          }
        }
      }
    }
  }

  // Position breakdown
  final deltaByPlayer = {for (final d in hand.deltas) d.playerId: d.amount};
  for (final id in seats) {
    final acc = accs[id];
    final pos = posByPlayer[id];
    if (acc == null || pos == null) continue;
    final pAcc = acc.positions.putIfAbsent(pos, () => _PosAcc(pos));
    final amt = deltaByPlayer[id] ?? 0;
    pAcc.hands += 1;
    pAcc.net += amt;
    pAcc.bbSum += amt / tel.bigBlind;
    if (preflopVpip.contains(id)) pAcc.vpipNum += 1;
    if (preflopPfr.contains(id)) pAcc.pfrNum += 1;
  }
}

String _classifyPokerArchetype({
  required int trackedHands,
  required double? vpip,
  required double? pfr,
  required double? taf,
}) {
  if (trackedHands < 3 || vpip == null || pfr == null) return '樣本累積中';
  final loose = vpip >= 0.30;
  final tight = vpip <= 0.22;
  final agg = pfr >= 0.16 || (taf != null && taf >= 2.0);
  if (tight && agg) return 'TAG 緊兇型';
  if (tight && !agg) return 'Nit 岩石型';
  if (loose && agg) return 'LAG 鬆兇型';
  if (loose && !agg) return '跟注站型';
  return '平衡實戰型';
}
