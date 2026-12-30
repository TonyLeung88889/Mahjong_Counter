/// §33 德州撲克計分引擎（純 Dart，前後端／測試共用）。
library;

import 'models.dart';

class PokerTransfer {
  const PokerTransfer({required this.fromId, required this.toId, required this.amountCents});
  final String fromId;
  final String toId;
  /// minor units
  final int amountCents;
  double get amountDollars => amountCents / 100.0;
}

/// 同 §33：chips / no_chips。
enum PokerMode { chips, noChips }

enum PokerVariant { texasHoldem }

enum PokerSeatStatus { active, stoodUp, left }

enum PokerStreet { preflop, flop, turn, river, showdown }

enum PokerActionType { fold, check, call, bet, raiseTo, allIn, postBlind, postAnte, postStraddle }

/// Ante 模式（對照 TDA RP-11 / WSOP 標準）：
/// - [none]：無 Ante
/// - [bigBlindAnte]：大盲 Ante（由大盲單獨落一份死錢，預設 = 大盲；依 TDA RP-11 先落大盲再落 Ante）
/// - [everyone]：傳統全枱每人落一份死錢 Ante（舊場相容）
enum PokerAnteMode { none, bigBlindAnte, everyone }

/// 開枱一次鎖定嘅設定。
class PokerConfig {
  const PokerConfig({
    PokerMode? mode,
    PokerMode? track, // legacy
    this.variant = PokerVariant.texasHoldem,
    int? buyInChips,
    int? chipsPerBuyIn, // legacy
    int? buyInMoneyCents,
    int? buyInMoney, // legacy dollars
    this.smallBlind = 1,
    this.bigBlind = 2,
    this.ante = 0,
    PokerAnteMode? anteMode,
    this.straddleEnabled = false,
    this.allowRebuy = true,
    this.currency = 'HKD',
    this.moneyPrecision = 2,
  })  : mode = mode ?? track ?? PokerMode.chips,
        buyInChips = buyInChips ?? chipsPerBuyIn ?? 1000,
        buyInMoneyCents = buyInMoneyCents ??
            ((buyInMoney ?? 100) * 100),
        anteMode = anteMode ?? (ante > 0 ? PokerAnteMode.everyone : PokerAnteMode.none);

  final PokerMode mode;
  final PokerVariant variant;
  final int buyInChips;
  final int buyInMoneyCents; // minor units
  final int smallBlind;
  final int bigBlind;
  final int ante;
  final PokerAnteMode anteMode;
  final bool straddleEnabled;
  final bool allowRebuy;
  final String currency;
  final int moneyPrecision;

  // --- 舊 UI 兼容 ---
  int get chipsPerBuyIn => buyInChips;
  int get buyInMoney => buyInMoneyCents ~/ 100;
  PokerMode get track => mode;
  int chipsToMoney(int chips) => (chipsToMoneyCents(chips) / 100).round();
  int moneyToChips(int money) => moneyCentsToChips(money * 100);

  /// money_per_chip in cents per chip.
  double get moneyPerChipCents =>
      buyInChips <= 0 ? 0 : buyInMoneyCents / buyInChips;

  int chipsToMoneyCents(int chips) {
    if (buyInChips <= 0) return 0;
    return ((chips * buyInMoneyCents) / buyInChips).round();
  }

  int moneyCentsToChips(int moneyCents) {
    if (buyInMoneyCents <= 0) return 0;
    return ((moneyCents * buyInChips) / buyInMoneyCents).round();
  }

  String formatMoney(int cents) {
    final sign = cents < 0 ? '-' : '';
    final a = cents.abs();
    final whole = a ~/ 100;
    final frac = (a % 100).toString().padLeft(2, '0');
    return '$sign\$$whole.$frac';
  }

  /// 實際 Ante 金額：大盲 Ante 預設等於 bigBlind（如 ante > 0 則用 ante）。
  int get effectiveAnteAmount => switch (anteMode) {
        PokerAnteMode.none => 0,
        PokerAnteMode.bigBlindAnte => ante > 0 ? ante : bigBlind,
        PokerAnteMode.everyone => ante,
      };

  PokerConfig copyWith({
    PokerMode? mode,
    PokerVariant? variant,
    int? buyInChips,
    int? buyInMoneyCents,
    int? buyInMoney,
    int? smallBlind,
    int? bigBlind,
    int? ante,
    PokerAnteMode? anteMode,
    bool? straddleEnabled,
    bool? allowRebuy,
    String? currency,
    int? moneyPrecision,
  }) =>
      PokerConfig(
        mode: mode ?? this.mode,
        variant: variant ?? this.variant,
        buyInChips: buyInChips ?? this.buyInChips,
        buyInMoneyCents: buyInMoneyCents ??
            (buyInMoney != null ? buyInMoney * 100 : this.buyInMoneyCents),
        smallBlind: smallBlind ?? this.smallBlind,
        bigBlind: bigBlind ?? this.bigBlind,
        ante: ante ?? this.ante,
        anteMode: anteMode ?? this.anteMode,
        straddleEnabled: straddleEnabled ?? this.straddleEnabled,
        allowRebuy: allowRebuy ?? this.allowRebuy,
        currency: currency ?? this.currency,
        moneyPrecision: moneyPrecision ?? this.moneyPrecision,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode == PokerMode.chips ? 'chips' : 'no_chips',
        'variant': 'texas_holdem',
        'buy_in_chips': buyInChips,
        'buy_in_money': buyInMoneyCents / 100.0,
        'buy_in_money_cents': buyInMoneyCents,
        'money_per_chip': moneyPerChipCents / 100.0,
        'money_precision': moneyPrecision,
        'small_blind': smallBlind,
        'big_blind': bigBlind,
        'ante': ante,
        'ante_mode': switch (anteMode) {
          PokerAnteMode.none => 'none',
          PokerAnteMode.bigBlindAnte => 'big_blind_ante',
          PokerAnteMode.everyone => 'everyone',
        },
        'straddle_enabled': straddleEnabled,
        'straddle_mode': 'doubling',
        'allow_rebuy': allowRebuy,
        'currency': currency,
      };

  factory PokerConfig.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const PokerConfig();
    final modeRaw = j['mode']?.toString() ?? j['track']?.toString() ?? 'chips';
    final chips = (j['buy_in_chips'] as num?)?.toInt() ??
        (j['chipsPerBuyIn'] as num?)?.toInt() ??
        1000;
    int moneyCents;
    if (j['buy_in_money_cents'] is num) {
      moneyCents = (j['buy_in_money_cents'] as num).toInt();
    } else if (j['buy_in_money'] is num) {
      moneyCents = ((j['buy_in_money'] as num) * 100).round();
    } else if (j['buyInMoney'] is num) {
      moneyCents = ((j['buyInMoney'] as num) * 100).round();
    } else {
      moneyCents = 10000;
    }
    final anteVal = (j['ante'] as num?)?.toInt() ?? 0;
    final anteModeRaw = j['ante_mode']?.toString();
    final PokerAnteMode parsedAnteMode;
    if (anteModeRaw == 'big_blind_ante' || anteModeRaw == 'bigBlindAnte') {
      parsedAnteMode = PokerAnteMode.bigBlindAnte;
    } else if (anteModeRaw == 'everyone') {
      parsedAnteMode = PokerAnteMode.everyone;
    } else if (anteModeRaw == 'none') {
      parsedAnteMode = PokerAnteMode.none;
    } else {
      parsedAnteMode = anteVal > 0 ? PokerAnteMode.everyone : PokerAnteMode.none;
    }
    return PokerConfig(
      mode: modeRaw == 'no_chips' || modeRaw == 'hands' || modeRaw == 'noChips'
          ? PokerMode.noChips
          : PokerMode.chips,
      buyInChips: chips,
      buyInMoneyCents: moneyCents,
      smallBlind: (j['small_blind'] as num?)?.toInt() ?? 1,
      bigBlind: (j['big_blind'] as num?)?.toInt() ?? 2,
      ante: anteVal,
      anteMode: parsedAnteMode,
      straddleEnabled: j['straddle_enabled'] == true,
      allowRebuy: j['allow_rebuy'] != false,
      currency: j['currency'] as String? ?? 'HKD',
      moneyPrecision: (j['money_precision'] as num?)?.toInt() ?? 2,
    );
  }
}

/// 兼容舊名。
typedef PokerRules = PokerConfig;

({int chips, int moneyCents}) rebuyConvert({
  required PokerConfig config,
  int? chips,
  int? moneyCents,
  int? money, // dollars whole — legacy
}) {
  final mc = moneyCents ?? (money == null ? null : money * 100);
  if (chips != null && mc == null) {
    return (chips: chips, moneyCents: config.chipsToMoneyCents(chips));
  }
  if (mc != null && chips == null) {
    return (chips: config.moneyCentsToChips(mc), moneyCents: mc);
  }
  if (chips != null && mc != null) {
    return (chips: chips, moneyCents: mc);
  }
  throw ArgumentError('要填籌碼或金額其一');
}

class PokerBuyIn {
  const PokerBuyIn({
    required this.playerId,
    required this.chips,
    required this.moneyCents,
  });
  final String playerId;
  final int chips;
  final int moneyCents;
}

class SettleChipsResult {
  const SettleChipsResult({
    required this.netMoneyCents,
    required this.cashoutCents,
    this.ok = true,
    this.error,
  });
  final Map<String, int> netMoneyCents;
  final Map<String, int> cashoutCents;
  final bool ok;
  final String? error;
}

/// AC-PK-01..04 / 19 / 27：有籌碼散場。
SettleChipsResult settleChipsPokerSession({
  required PokerConfig config,
  required List<PokerBuyIn> buyIns,
  required Map<String, int> finalChips,
}) {
  for (final b in buyIns) {
    if (b.chips < 0 || b.moneyCents < 0) {
      return const SettleChipsResult(
        netMoneyCents: {},
        cashoutCents: {},
        ok: false,
        error: '買入籌碼或金額唔可以係負數',
      );
    }
  }
  for (final e in finalChips.entries) {
    if (e.value < 0) {
      return const SettleChipsResult(
        netMoneyCents: {},
        cashoutCents: {},
        ok: false,
        error: '最終籌碼唔可以係負數',
      );
    }
  }
  final totalBuyChips = <String, int>{};
  final totalBuyMoney = <String, int>{};
  for (final b in buyIns) {
    totalBuyChips[b.playerId] = (totalBuyChips[b.playerId] ?? 0) + b.chips;
    totalBuyMoney[b.playerId] =
        (totalBuyMoney[b.playerId] ?? 0) + b.moneyCents;
  }
  final sumFinal = finalChips.values.fold<int>(0, (a, b) => a + b);
  final sumBuy = totalBuyChips.values.fold<int>(0, (a, b) => a + b);
  if (sumFinal != sumBuy) {
    return SettleChipsResult(
      netMoneyCents: const {},
      cashoutCents: const {},
      ok: false,
      error: '最終籌碼總數（$sumFinal）≠ 買入總數（$sumBuy）',
    );
  }
  final cashout = <String, int>{};
  final nets = <String, int>{};
  for (final id in {...totalBuyChips.keys, ...finalChips.keys}) {
    final fc = finalChips[id] ?? 0;
    final co = config.chipsToMoneyCents(fc);
    cashout[id] = co;
    nets[id] = co - (totalBuyMoney[id] ?? 0);
  }
  final sumNet = nets.values.fold<int>(0, (a, b) => a + b);
  if (sumNet.abs() > 1) {
    // allow 1 cent rounding; else block
    return SettleChipsResult(
      netMoneyCents: nets,
      cashoutCents: cashout,
      ok: false,
      error: '淨額合計唔係 0（而家 ${config.formatMoney(sumNet)}）',
    );
  }
  return SettleChipsResult(netMoneyCents: nets, cashoutCents: cashout);
}

/// 兼容舊 API（整數 \$）。
Map<String, int> settleChipsNets({
  required PokerConfig rules,
  required Map<String, int> finalChips,
  required Map<String, int> moneyIn,
}) {
  return {
    for (final id in {...finalChips.keys, ...moneyIn.keys})
      id: rules.chipsToMoney(finalChips[id] ?? 0) - (moneyIn[id] ?? 0),
  };
}

// ---------- Side pots & hand settle ----------

class SidePot {
  const SidePot({
    required this.amount,
    required this.eligible,
  });
  final int amount;
  final Set<String> eligible;
}

class HandPayout {
  const HandPayout({
    required this.sidePots,
    required this.payouts,
    required this.netByPlayer,
  });
  final List<SidePot> sidePots;
  final Map<String, int> payouts; // chips won
  final Map<String, int> netByPlayer; // contribution delta this hand
}

/// 按總貢獻分層；每層只有未 fold 且有貢獻到該層嘅人可贏。
List<SidePot> buildSidePots({
  required Map<String, int> contribution,
  required Set<String> folded,
}) {
  final levels = contribution.values.where((v) => v > 0).toSet().toList()
    ..sort();
  if (levels.isEmpty) return const [];
  final pots = <SidePot>[];
  var prev = 0;
  for (final level in levels) {
    final layer = level - prev;
    if (layer <= 0) continue;
    final contributors = [
      for (final e in contribution.entries)
        if (e.value >= level) e.key,
    ];
    final amount = layer * contributors.length;
    final eligible = {
      for (final id in contributors)
        if (!folded.contains(id)) id,
    };
    if (amount > 0) {
      pots.add(SidePot(amount: amount, eligible: eligible));
    }
    prev = level;
  }
  return pots;
}

/// 多人分池平均分；除不盡俾 [remainderSeat]（button 左邊第一位贏家）。
Map<String, int> splitPotEvenly({
  required int amount,
  required List<String> winners,
  required String? remainderTo,
}) {
  if (winners.isEmpty || amount <= 0) return const {};
  final base = amount ~/ winners.length;
  var rem = amount - base * winners.length;
  final out = {for (final w in winners) w: base};
  if (rem > 0) {
    final prefer = remainderTo != null && winners.contains(remainderTo)
        ? remainderTo
        : winners.first;
    out[prefer] = (out[prefer] ?? 0) + rem;
  }
  return out;
}

/// button 左邊第一位（座位順時針下一位喺 winners 入面）。
String? firstWinnerLeftOfButton({
  required List<String> seatOrder,
  required int buttonIndex,
  required List<String> winners,
}) {
  if (winners.isEmpty || seatOrder.isEmpty) return null;
  final set = winners.toSet();
  for (var i = 1; i <= seatOrder.length; i++) {
    final id = seatOrder[(buttonIndex + i) % seatOrder.length];
    if (set.contains(id)) return id;
  }
  return winners.first;
}

HandPayout settlePokerHand({
  required Map<String, int> contribution,
  required Set<String> folded,
  required List<String> winners,
  required List<String> seatOrder,
  required int buttonIndex,
}) {
  // Fold 玩家唔可以贏
  final validWinners = [
    for (final w in winners)
      if (!folded.contains(w)) w,
  ];
  if (validWinners.isEmpty) {
    throw ArgumentError('冇有效贏家（fold 唔可以贏）');
  }
  final pots = buildSidePots(contribution: contribution, folded: folded);
  final payouts = <String, int>{};
  final remTo = firstWinnerLeftOfButton(
    seatOrder: seatOrder,
    buttonIndex: buttonIndex,
    winners: validWinners,
  );
  for (final pot in pots) {
    final eligibleWinners = [
      for (final w in validWinners)
        if (pot.eligible.contains(w)) w,
    ];
    if (eligibleWinners.isEmpty) continue;
    final split = splitPotEvenly(
      amount: pot.amount,
      winners: eligibleWinners,
      remainderTo: remTo,
    );
    for (final e in split.entries) {
      payouts[e.key] = (payouts[e.key] ?? 0) + e.value;
    }
  }
  final net = <String, int>{};
  for (final id in {...contribution.keys, ...payouts.keys}) {
    net[id] = (payouts[id] ?? 0) - (contribution[id] ?? 0);
  }
  return HandPayout(sidePots: pots, payouts: payouts, netByPlayer: net);
}


/// 只剩一名未 fold／未離場 → 自動贏呢手。
String? soleSurvivorId({
  required List<String> seatIds,
  required Set<String> folded,
  Set<String> stoodUp = const {},
}) {
  final alive = [
    for (final id in seatIds)
      if (!folded.contains(id) && !stoodUp.contains(id)) id,
  ];
  return alive.length == 1 ? alive.first : null;
}

/// 每個 side pot 各自揀贏家（可多人平分）；[winnersPerPot] 同 [buildSidePots] 對齊。
HandPayout settlePokerHandPerPots({
  required Map<String, int> contribution,
  required Set<String> folded,
  required List<List<String>> winnersPerPot,
  required List<String> seatOrder,
  required int buttonIndex,
}) {
  final pots = buildSidePots(contribution: contribution, folded: folded);
  final payouts = <String, int>{};
  for (var i = 0; i < pots.length; i++) {
    final pot = pots[i];
    final picked = i < winnersPerPot.length ? winnersPerPot[i] : const <String>[];
    final eligibleWinners = [
      for (final w in picked)
        if (pot.eligible.contains(w) && !folded.contains(w)) w,
    ];
    if (eligibleWinners.isEmpty) continue;
    final remTo = firstWinnerLeftOfButton(
      seatOrder: seatOrder,
      buttonIndex: buttonIndex,
      winners: eligibleWinners,
    );
    final split = splitPotEvenly(
      amount: pot.amount,
      winners: eligibleWinners,
      remainderTo: remTo,
    );
    for (final e in split.entries) {
      payouts[e.key] = (payouts[e.key] ?? 0) + e.value;
    }
  }
  final net = <String, int>{};
  for (final id in {...contribution.keys, ...payouts.keys}) {
    net[id] = (payouts[id] ?? 0) - (contribution[id] ?? 0);
  }
  return HandPayout(sidePots: pots, payouts: payouts, netByPlayer: net);
}

// ---------- Action engine ----------

class PokerPlayerState {
  PokerPlayerState({
    required this.playerId,
    required this.seatNo,
    required this.stack,
    this.status = PokerSeatStatus.active,
    this.totalBuyInChips = 0,
    this.totalBuyInMoneyCents = 0,
    this.betThisStreet = 0,
    this.totalThisHand = 0,
    this.folded = false,
    this.allIn = false,
  });

  final String playerId;
  final int seatNo;
  int stack;
  PokerSeatStatus status;
  int totalBuyInChips;
  int totalBuyInMoneyCents;
  int betThisStreet;
  int totalThisHand;
  bool folded;
  bool allIn;

  PokerPlayerState copy() => PokerPlayerState(
        playerId: playerId,
        seatNo: seatNo,
        stack: stack,
        status: status,
        totalBuyInChips: totalBuyInChips,
        totalBuyInMoneyCents: totalBuyInMoneyCents,
        betThisStreet: betThisStreet,
        totalThisHand: totalThisHand,
        folded: folded,
        allIn: allIn,
      );
}

class PokerAction {
  const PokerAction({
    required this.playerId,
    required this.type,
    this.amountChips = 0,
    this.raiseToChips,
    this.street = PokerStreet.preflop,
    this.clientId,
  });
  final String playerId;
  final PokerActionType type;
  final int amountChips;
  final int? raiseToChips;
  final PokerStreet street;
  final String? clientId;
}

class PokerTableState {
  PokerTableState({
    required this.config,
    required this.seats,
    this.buttonIndex = 0,
    this.handIndex = 0,
    this.street = PokerStreet.preflop,
    this.currentBet = 0,
    this.lastRaiseSize = 0,
    this.pot = 0,
    this.actingIndex = 0,
    this.handInProgress = false,
    this.straddles = const [],
    List<PokerAction>? log,
    Set<String>? seenClientIds,
  })  : log = log ?? [],
        seenClientIds = seenClientIds ?? {};

  final PokerConfig config;
  final List<PokerPlayerState> seats;
  int buttonIndex;
  int handIndex;
  PokerStreet street;
  int currentBet;
  /// 上一口加注幅度；開局＝大盲。Min re-raise to ≥ currentBet + lastRaiseSize，
  /// 同用戶「上個注碼兩倍」：raiseTo ≥ 2 * currentBet（當 lastRaiseSize == currentBet）。
  int lastRaiseSize;
  int pot;
  int actingIndex;
  bool handInProgress;
  List<({int seat, int amount})> straddles;
  final List<PokerAction> log;
  final Set<String> seenClientIds;

  List<String> get seatOrder => [for (final s in seats) s.playerId];

  List<PokerPlayerState> get activeSeats => [
        for (final s in seats)
          if (s.status == PokerSeatStatus.active) s,
      ];

  PokerPlayerState? byId(String id) {
    for (final s in seats) {
      if (s.playerId == id) return s;
    }
    return null;
  }

  PokerTableState copy() => PokerTableState(
        config: config,
        seats: [for (final s in seats) s.copy()],
        buttonIndex: buttonIndex,
        handIndex: handIndex,
        street: street,
        currentBet: currentBet,
        lastRaiseSize: lastRaiseSize,
        pot: pot,
        actingIndex: actingIndex,
        handInProgress: handInProgress,
        straddles: List.of(straddles),
        log: List.of(log),
        seenClientIds: Set.of(seenClientIds),
      );
}

class PokerEngineException implements Exception {
  PokerEngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

int _nextActiveIndex(PokerTableState s, int from, {bool includeAllIn = false}) {
  for (var i = 1; i <= s.seats.length; i++) {
    final idx = (from + i) % s.seats.length;
    final p = s.seats[idx];
    if (p.status != PokerSeatStatus.active) continue;
    if (p.folded) continue;
    if (p.allIn && !includeAllIn) continue;
    return idx;
  }
  return from;
}

/// 開新手：post blinds / ante / straddles；行動由最後 straddle 之後開始。
PokerTableState startHand(
  PokerTableState state, {
  List<int> straddleSeats = const [], // seat indices that opt-in, in order
}) {
  if (state.handInProgress) {
    throw PokerEngineException('一手進行中');
  }
  if (state.activeSeats.length < 2) {
    throw PokerEngineException('少於 2 人 active，請散場');
  }
  var s = state.copy();
  s.handIndex += 1;
  s.handInProgress = true;
  s.street = PokerStreet.preflop;
  s.currentBet = 0;
  s.lastRaiseSize = 0;
  s.pot = 0;
  s.straddles = [];
  for (final p in s.seats) {
    p.betThisStreet = 0;
    p.totalThisHand = 0;
    p.folded = false;
    p.allIn = false;
  }

  void post(
    PokerPlayerState p,
    int amount,
    PokerActionType type, {
    bool countsAsBet = true,
  }) {
    final pay = amount > p.stack ? p.stack : amount;
    if (pay <= 0) return;
    p.stack -= pay;
    if (countsAsBet) {
      p.betThisStreet += pay;
      if (p.betThisStreet > s.currentBet) s.currentBet = p.betThisStreet;
    }
    p.totalThisHand += pay;
    s.pot += pay;
    if (p.stack == 0) p.allIn = true;
    s.log.add(PokerAction(playerId: p.playerId, type: type, amountChips: pay));
  }

  final n = s.seats.length;
  // SB / BB relative to button among active
  final activeIdx = [
    for (var i = 0; i < n; i++)
      if (s.seats[i].status == PokerSeatStatus.active) i,
  ];
  if (activeIdx.length < 2) {
    throw PokerEngineException('少於 2 人 active');
  }
  // WSOP / TDA 規則：2 人單挑（Heads-Up）由 Button 落小盲且翻牌前先行動；
  // 3 人或以上則由 Button 下一位 active 落小盲。
  final isHeadsUp = activeIdx.length == 2;
  final sbIdx = isHeadsUp
      ? (activeIdx.contains(s.buttonIndex)
          ? s.buttonIndex
          : _nextActiveIndex(s, s.buttonIndex, includeAllIn: true))
      : _nextActiveIndex(s, s.buttonIndex, includeAllIn: true);
  final bbIdx = _nextActiveIndex(s, sbIdx, includeAllIn: true);

  // 傳統全枱 Ante（死錢：只入彩池，唔計入 betThisStreet / currentBet）
  if (s.config.anteMode == PokerAnteMode.everyone && s.config.ante > 0) {
    for (final p in s.activeSeats) {
      post(p, s.config.ante, PokerActionType.postAnte, countsAsBet: false);
    }
  }

  post(s.seats[sbIdx], s.config.smallBlind, PokerActionType.postBlind);
  post(s.seats[bbIdx], s.config.bigBlind, PokerActionType.postBlind);

  // TDA RP-11 Big Blind Ante（Big-Blind-First）：先落大盲，再以剩餘籌碼落死錢 Ante
  if (s.config.anteMode == PokerAnteMode.bigBlindAnte) {
    final bba = s.config.effectiveAnteAmount;
    if (bba > 0) {
      post(s.seats[bbIdx], bba, PokerActionType.postAnte, countsAsBet: false);
    }
  }

  // 開局上一口加注幅度＝大盲（下一口加注至少加 BB，即 raiseTo ≥ 2×BB）
  s.lastRaiseSize = s.config.bigBlind;

  var lastForced = bbIdx;
  if (s.config.straddleEnabled && straddleSeats.isNotEmpty) {
    var mult = 2;
    for (final seat in straddleSeats) {
      if (seat < 0 || seat >= n) continue;
      final p = s.seats[seat];
      if (p.status != PokerSeatStatus.active || p.folded) continue;
      final amt = s.config.bigBlind * mult;
      final prevBet = s.currentBet;
      post(p, amt, PokerActionType.postStraddle);
      s.straddles = [...s.straddles, (seat: seat, amount: amt)];
      if (s.currentBet > prevBet) {
        s.lastRaiseSize = s.currentBet - prevBet;
      }
      lastForced = seat;
      mult *= 2;
    }
  }

  s.actingIndex = _nextActiveIndex(s, lastForced);
  return s;
}


/// Min raise-to：開注＝大盲；已有注 → 至少上個注碼兩倍（= currentBet + lastRaiseSize，
/// 開局 lastRaiseSize＝BB 時即 2×BB）。All-in 少過最低仍可，但不重開加注。
int pokerMinRaiseTo(PokerTableState s) {
  if (s.currentBet <= 0) {
    return s.config.bigBlind > 0 ? s.config.bigBlind : 1;
  }
  final byInc = s.currentBet + (s.lastRaiseSize > 0 ? s.lastRaiseSize : s.config.bigBlind);
  final byDouble = s.currentBet * 2;
  // 用戶：re-raise ≥ 上個注碼兩倍；同標準 min-raise 取嚴（較大者）
  return byInc > byDouble ? byInc : byDouble;
}

bool pokerRaiseMeetsMin(PokerTableState s, int raiseTo, {required int actorStack, required int actorBetThisStreet}) {
  final need = raiseTo - actorBetThisStreet;
  final isAllIn = need >= actorStack;
  if (isAllIn) return true;
  return raiseTo >= pokerMinRaiseTo(s);
}

PokerTableState applyPokerAction(PokerTableState state, PokerAction action) {
  if (!state.handInProgress) {
    throw PokerEngineException('未開始手牌');
  }
  if (action.clientId != null && state.seenClientIds.contains(action.clientId)) {
    return state; // 去重
  }
  final s = state.copy();
  if (action.clientId != null) s.seenClientIds.add(action.clientId!);

  final actor = s.seats[s.actingIndex];
  if (actor.playerId != action.playerId) {
    throw PokerEngineException('NOT_YOUR_ACTION');
  }
  if (actor.folded || actor.status != PokerSeatStatus.active) {
    throw PokerEngineException('已棄牌／離場');
  }

  void putChips(int need) {
    final pay = need > actor.stack ? actor.stack : need;
    actor.stack -= pay;
    actor.betThisStreet += pay;
    actor.totalThisHand += pay;
    s.pot += pay;
    if (actor.stack == 0) actor.allIn = true;
    if (actor.betThisStreet > s.currentBet) s.currentBet = actor.betThisStreet;
  }

  switch (action.type) {
    case PokerActionType.fold:
      actor.folded = true;
    case PokerActionType.check:
      if (actor.betThisStreet != s.currentBet) {
        throw PokerEngineException('有人已下注，唔可以 check');
      }
    case PokerActionType.call:
      final need = s.currentBet - actor.betThisStreet;
      if (need <= 0) {
        throw PokerEngineException('冇需要 call');
      }
      putChips(need);
    case PokerActionType.bet:
      if (s.currentBet != 0) {
        throw PokerEngineException('已有 bet，請用 raise');
      }
      if (action.amountChips <= 0) {
        throw PokerEngineException('注碼無效');
      }
      final minBet = s.config.bigBlind > 0 ? s.config.bigBlind : 1;
      final betAllIn = action.amountChips >= actor.stack;
      if (!betAllIn && action.amountChips < minBet) {
        throw PokerEngineException('MIN_RAISE');
      }
      final prevBet0 = s.currentBet;
      putChips(action.amountChips);
      if (actor.betThisStreet > prevBet0 &&
          (betAllIn ? actor.betThisStreet >= minBet : true)) {
        if (actor.betThisStreet >= minBet) {
          s.lastRaiseSize = actor.betThisStreet - prevBet0;
        }
      }
    case PokerActionType.raiseTo:
      final to = action.raiseToChips ?? action.amountChips;
      if (to <= s.currentBet) {
        throw PokerEngineException('raise 要高過而家注碼');
      }
      final need = to - actor.betThisStreet;
      if (need <= 0) {
        throw PokerEngineException('raise 要高過而家注碼');
      }
      final prevBet = s.currentBet;
      final prevLast = s.lastRaiseSize > 0 ? s.lastRaiseSize : s.config.bigBlind;
      final minTo = prevBet <= 0
          ? (s.config.bigBlind > 0 ? s.config.bigBlind : 1)
          : (() {
              final byInc = prevBet + prevLast;
              final byDouble = prevBet * 2;
              return byInc > byDouble ? byInc : byDouble;
            })();
      final raiseAllIn = need >= actor.stack;
      if (!raiseAllIn && to < minTo) {
        throw PokerEngineException('MIN_RAISE');
      }
      putChips(need);
      // 達最低加注先更新 lastRaiseSize（全下少過最低唔重開）
      if (actor.betThisStreet >= minTo) {
        s.lastRaiseSize = s.currentBet - prevBet;
      }
    case PokerActionType.allIn:
      final prevAll = s.currentBet;
      final prevLastAll = s.lastRaiseSize > 0 ? s.lastRaiseSize : s.config.bigBlind;
      final minAll = prevAll <= 0
          ? (s.config.bigBlind > 0 ? s.config.bigBlind : 1)
          : (() {
              final byInc = prevAll + prevLastAll;
              final byDouble = prevAll * 2;
              return byInc > byDouble ? byInc : byDouble;
            })();
      putChips(actor.stack);
      if (actor.betThisStreet > prevAll && actor.betThisStreet >= minAll) {
        s.lastRaiseSize = s.currentBet - prevAll;
      }
    case PokerActionType.postBlind:
    case PokerActionType.postAnte:
    case PokerActionType.postStraddle:
      throw PokerEngineException('唔可以手動 post');
  }

  s.log.add(action);
  s.actingIndex = _nextActiveIndex(s, s.actingIndex);
  return s;
}

/// 結束手牌：派彩、更新 stack、轉 button、清 hand。
PokerTableState settleAndAdvance({
  required PokerTableState state,
  required List<String> winners,
  required bool isHost,
}) {
  if (!isHost) throw PokerEngineException('NOT_HOST');
  if (!state.handInProgress) throw PokerEngineException('冇進行中手牌');
  final s = state.copy();
  final contrib = {
    for (final p in s.seats) p.playerId: p.totalThisHand,
  };
  final folded = {
    for (final p in s.seats)
      if (p.folded) p.playerId,
  };
  final result = settlePokerHand(
    contribution: contrib,
    folded: folded,
    winners: winners,
    seatOrder: s.seatOrder,
    buttonIndex: s.buttonIndex,
  );
  for (final e in result.payouts.entries) {
    final p = s.byId(e.key);
    if (p != null) p.stack += e.value;
  }
  s.handInProgress = false;
  s.pot = 0;
  s.currentBet = 0;
  s.lastRaiseSize = 0;
  // button 順移到下一個 active
  s.buttonIndex = _nextActiveIndex(s, s.buttonIndex, includeAllIn: true);
  for (final p in s.seats) {
    p.betThisStreet = 0;
    p.totalThisHand = 0;
    p.folded = false;
    p.allIn = false;
  }
  return s;
}

PokerTableState standUp(PokerTableState state, String playerId) {
  if (state.handInProgress) {
    throw PokerEngineException('一手進行中唔可以 Stand Up');
  }
  final s = state.copy();
  final p = s.byId(playerId);
  if (p == null) throw PokerEngineException('搵唔到玩家');
  p.status = PokerSeatStatus.stoodUp;
  if (s.activeSeats.length < 2) {
    // caller should auto-settle
  }
  return s;
}

PokerTableState rejoin(
  PokerTableState state,
  String playerId, {
  PokerBuyIn? buyIn,
  required bool hostConfirmed,
  required bool isSelfHost,
}) {
  if (!hostConfirmed && !isSelfHost) {
    throw PokerEngineException('需要枱主確認 Rejoin');
  }
  if (state.handInProgress) {
    throw PokerEngineException('一手進行中唔可以 Rejoin');
  }
  final s = state.copy();
  final p = s.byId(playerId);
  if (p == null) throw PokerEngineException('搵唔到玩家');
  p.status = PokerSeatStatus.active;
  if (buyIn != null) {
    if (!s.config.allowRebuy) {
      throw PokerEngineException('唔允許 rebuy');
    }
    p.stack += buyIn.chips;
    p.totalBuyInChips += buyIn.chips;
    p.totalBuyInMoneyCents += buyIn.moneyCents;
  }
  return s;
}

/// 找數精簡轉帳（金額 cents）；最多 n-1 筆。
List<PokerTransfer> buildTransferPlan(Map<String, int> netMoneyCents) {
  final creditors = <MapEntry<String, int>>[];
  final debtors = <MapEntry<String, int>>[];
  for (final e in netMoneyCents.entries) {
    if (e.value > 0) creditors.add(MapEntry(e.key, e.value));
    if (e.value < 0) debtors.add(MapEntry(e.key, -e.value));
  }
  creditors.sort((a, b) => b.value.compareTo(a.value));
  debtors.sort((a, b) => b.value.compareTo(a.value));
  final out = <PokerTransfer>[];
  var i = 0, j = 0;
  final c = creditors.map((e) => MapEntry(e.key, e.value)).toList();
  final d = debtors.map((e) => MapEntry(e.key, e.value)).toList();
  while (i < d.length && j < c.length) {
    final pay = d[i].value < c[j].value ? d[i].value : c[j].value;
    if (pay > 0) {
      out.add(PokerTransfer(fromId: d[i].key, toId: c[j].key, amountCents: pay));
    }
    d[i] = MapEntry(d[i].key, d[i].value - pay);
    c[j] = MapEntry(c[j].key, c[j].value - pay);
    if (d[i].value == 0) i++;
    if (c[j].value == 0) j++;
  }
  return out;
}

/// Straddle 金額：第 k 個（0-based）= BB × 2^(k+1)
int straddleAmount(int bigBlind, int index) =>
    bigBlind * (1 << (index + 1));

// ---------- Legacy thin wrappers used by app UI ----------

HandResult pokerHandResult({
  required int index,
  required List<String> seatIds,
  required List<String> winnerIds,
  int pot = 0,
  Map<String, int>? contribution,
  List<List<String>>? winnersPerPot,
  Set<String>? folded,
  String? note,
  int buttonIndex = 0,
}) {
  final foldSet = folded ?? <String>{};
  Map<String, int> contrib;
  if (contribution != null) {
    contrib = {
      for (final id in seatIds) id: contribution[id] ?? 0,
    };
  } else {
    contrib = {for (final id in seatIds) id: 0};
    // legacy：冇追蹤貢獻時，用 pot 近似攤喺非贏家
    if (pot > 0 && seatIds.length > winnerIds.length) {
      final others = [for (final id in seatIds) if (!winnerIds.contains(id)) id];
      if (others.isNotEmpty) {
        final each = pot ~/ others.length;
        var rem = pot - each * others.length;
        for (final id in others) {
          contrib[id] = each + (rem > 0 ? 1 : 0);
          if (rem > 0) rem--;
        }
      }
    }
  }
  final HandPayout r;
  if (winnersPerPot != null && winnersPerPot.isNotEmpty) {
    r = settlePokerHandPerPots(
      contribution: contrib,
      folded: foldSet,
      winnersPerPot: winnersPerPot,
      seatOrder: seatIds,
      buttonIndex: buttonIndex,
    );
  } else {
    r = settlePokerHand(
      contribution: contrib,
      folded: foldSet,
      winners: winnerIds,
      seatOrder: seatIds,
      buttonIndex: buttonIndex,
    );
  }
  final deltas = <String, int>{};
  final potAmt = contrib.values.fold<int>(0, (a, b) => a + b);
  final effectivePot = potAmt > 0 ? potAmt : pot;
  if (effectivePot > 0 && r.payouts.isEmpty) {
    final split = splitPotEvenly(
      amount: effectivePot,
      winners: winnerIds,
      remainderTo: firstWinnerLeftOfButton(
        seatOrder: seatIds,
        buttonIndex: buttonIndex,
        winners: winnerIds,
      ),
    );
    final others = [for (final id in seatIds) if (!winnerIds.contains(id)) id];
    for (final e in split.entries) {
      deltas[e.key] = e.value;
    }
    if (others.isNotEmpty) {
      final each = effectivePot ~/ others.length;
      var rem = effectivePot - each * others.length;
      for (final id in others) {
        final sub = each + (rem > 0 ? 1 : 0);
        if (rem > 0) rem--;
        deltas[id] = (deltas[id] ?? 0) - sub;
      }
    }
  } else {
    for (final id in seatIds) {
      deltas[id] = r.netByPlayer[id] ?? 0;
    }
  }
  var sum = deltas.values.fold<int>(0, (a, b) => a + b);
  if (sum != 0 && winnerIds.isNotEmpty) {
    deltas[winnerIds.first] = (deltas[winnerIds.first] ?? 0) - sum;
  }
  return HandResult(
    index: index,
    type: HandType.poker,
    winnerIds: List.unmodifiable(winnerIds),
    note: note,
    deltas: [
      for (final id in seatIds)
        PlayerDelta(
          playerId: id,
          amount: deltas[id] ?? 0,
          hu: winnerIds.contains(id) ? 1 : 0,
        ),
    ],
  );
}

class PokerHandFlow {
  PokerHandFlow({required List<String> seatIds, this.buttonIndex = 0})
      : seatIds = List.unmodifiable(seatIds) {
    _acting = _nextFrom(buttonIndex);
  }
  final List<String> seatIds;
  int buttonIndex;
  final Set<String> folded = {};
  final Set<String> stoodUp = {};
  late int _acting;
  String get buttonId => seatIds[buttonIndex];
  String get actingId => seatIds[_acting];
  int get actingIndex => _acting;
  void fold(String id) {
    folded.add(id);
    if (actingId == id) next();
  }
  void next() => _acting = _nextFrom(_acting);
  int _nextFrom(int from) {
    for (var i = 1; i <= seatIds.length; i++) {
      final idx = (from + i) % seatIds.length;
      final id = seatIds[idx];
      if (folded.contains(id) || stoodUp.contains(id)) continue;
      return idx;
    }
    return from;
  }
  void endHandRotateButton() {
    folded.clear(); // 先清 fold，Button 先跳過 stoodUp
    buttonIndex = _nextFrom(buttonIndex);
    _acting = _nextFrom(buttonIndex);
  }
  /// [clearFolded]：兩手之間改 Button 先清；重建 flow 時唔好清。
  void setButton(int index, {bool clearFolded = true}) {
    if (index < 0 || index >= seatIds.length) {
      throw PokerEngineException('Button 座位無效');
    }
    buttonIndex = index;
    if (clearFolded) folded.clear();
    _acting = _nextFrom(buttonIndex);
  }
}

/// 下一條街名；river 之後 null＝攤牌。
String? pokerNextStreet(String street) {
  switch (street) {
    case 'preflop':
      return 'flop';
    case 'flop':
      return 'turn';
    case 'turn':
      return 'river';
    default:
      return null;
  }
}
