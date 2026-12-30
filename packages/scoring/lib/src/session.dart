import 'models.dart';
import 'paoma.dart';
import 'rules.dart';
import 'score_engine.dart';
import 'settlement.dart';

/// 中途換人：打完 [afterHand] 鋪之後，[seat] 號位由 [outgoing] 換成 [incoming]。
///
/// 之前嘅鋪仍然計 [outgoing]，之後嘅鋪計 [incoming]。
class SeatSwap {
  const SeatSwap({
    required this.afterHand,
    required this.seat,
    required this.outgoing,
    required this.incoming,
    this.seq = 0,
  });

  /// 同槓／追豬共用嘅次序號。
  final int seq;
  final int afterHand;
  final int seat;
  final Player outgoing;
  final Player incoming;
}

/// 流水入面一行：一鋪或者一次換人。
sealed class SessionEvent {
  const SessionEvent();
}

class HandEvent extends SessionEvent {
  const HandEvent(this.hand, this.runningTotals);

  final HandResult hand;

  /// 打完呢鋪之後，每個參與者（包括已離場）嘅累計淨額。
  final Map<String, int> runningTotals;
}

class SwapEvent extends SessionEvent {
  const SwapEvent(this.swap, {this.paired});
  final SeatSwap swap;

  /// 場上互換座位時，與 [swap] 成對嘅後半筆紀錄（非 null 表示兩人對調，而非離場換人）。
  final SeatSwap? paired;

  bool get isExchange => paired != null;
}

/// 槓／追豬（唔算一鋪）。
class ExtraEvent extends SessionEvent {
  const ExtraEvent(this.extra, this.runningTotals);
  final ExtraPayment extra;
  final Map<String, int> runningTotals;
}

/// In-memory table. Source of truth is the hand list (+ seat swaps);
/// totals are replayed.
class GameSession {
  GameSession({
    required this.id,
    required List<Player> players,
    RuleSet rules = RuleSet.hongKongFull,
    this.title = '今晚牌局',
    this.groupId,
    this.status = SessionStatus.playing,
    DateTime? startedAt,
    this.settledAt,
  })  : _initialPlayers = List.of(players),
        _seats = List.of(players),
        rules = rules,
        engine = ScoreEngine(rules),
        startedAt = startedAt ?? DateTime.now();

  final String id;
  String title;

  /// 開枱時嘅座位（德州實時加人亦會附加於此）。
  final List<Player> _initialPlayers;
  List<Player> get initialPlayers => List.unmodifiable(_initialPlayers);
  List<Player> _seats;
  final RuleSet rules;
  final ScoreEngine engine;
  String? groupId;
  SessionStatus status;
  DateTime startedAt;
  DateTime? settledAt;

  final List<HandResult> hands = [];

  /// 換人紀錄（按發生次序）。
  final List<SeatSwap> swaps = [];

  /// 槓同追豬（按發生次序）。
  final List<ExtraPayment> extras = [];

  int _nextSeq() {
    var m = 0;
    for (final s in swaps) {
      if (s.seq > m) m = s.seq;
    }
    for (final e in extras) {
      if (e.seq > m) m = e.seq;
    }
    return m + 1;
  }

  bool get isSettled => status == SessionStatus.settled;

  /// 而家坐喺枱嘅人（座位次序）。記鋪只可以用呢班人。
  List<Player> get players => List.unmodifiable(_seats);

  /// 德州撲克：進行中實時加人入新座位。
  Player addPokerPlayer(Player incoming) {
    if (isSettled) throw ScoreException('已找數，唔可以再加人');
    if (!rules.isPoker) throw ScoreException('只有德州撲克可以直接加座位');
    if (incoming.name.trim().isEmpty) throw ScoreException('未填新玩家名');
    if (_seats.any((p) => p.id == incoming.id)) {
      throw ScoreException('${incoming.name} 已經坐咗喺枱');
    }
    if (_seats.length >= 12) {
      throw ScoreException('德州牌枱最多 12 人');
    }
    _initialPlayers.add(incoming);
    _seats.add(incoming);
    return incoming;
  }

  /// 還原第 [handIndex] 鋪（1-based）當刻在座玩家名單。
  List<Player> seatsAtHand(int handIndex) {
    final s = List<Player>.of(_initialPlayers);
    final ordered = swaps.toList()
      ..sort((a, b) => a.afterHand != b.afterHand
          ? a.afterHand.compareTo(b.afterHand)
          : a.seq.compareTo(b.seq));
    for (final w in ordered) {
      if (w.afterHand < handIndex && w.seat >= 0 && w.seat < s.length) {
        s[w.seat] = w.incoming;
      }
    }
    return List.unmodifiable(s);
  }

  /// 呢場所有打過嘅人：開枱四位 + 中途入替，唔重複。找數同戰績用呢個。
  List<Player> get participants {
    final seen = <String>{};
    return [
      for (final p in [..._initialPlayers, ...swaps.map((s) => s.incoming)])
        if (seen.add(p.id)) p,
    ];
  }

  /// 已經離咗枱嘅參與者。
  List<Player> get departed {
    final seated = _seats.map((p) => p.id).toSet();
    return [
      for (final p in participants)
        if (!seated.contains(p.id)) p,
    ];
  }

  void restoreHands(Iterable<HandResult> stored) =>
      restore(hands: stored, swaps: List.of(swaps), extras: List.of(extras));

  /// 由資料庫重建：鋪同換人一齊還原，座位按換人次序重放。
  void restore({
    required Iterable<HandResult> hands,
    Iterable<SeatSwap> swaps = const [],
    Iterable<ExtraPayment> extras = const [],
  }) {
    this.hands
      ..clear()
      ..addAll(hands);
    final list = swaps.toList()
      ..sort((a, b) => a.afterHand != b.afterHand
          ? a.afterHand.compareTo(b.afterHand)
          : a.seq.compareTo(b.seq));
    this.extras
      ..clear()
      ..addAll(extras.toList()
        ..sort((a, b) => a.afterHand != b.afterHand
            ? a.afterHand.compareTo(b.afterHand)
            : a.seq.compareTo(b.seq)));
    this.swaps.clear();
    _seats = List.of(initialPlayers);
    for (final s in list) {
      _seats[s.seat] = s.incoming;
      this.swaps.add(s);
    }
  }

  Map<String, PlayerStanding> standings() {
    final map = <String, PlayerStanding>{
      for (final p in participants) p.id: PlayerStanding(player: p),
    };
    for (final d in [
      for (final h in hands) ...h.deltas,
      for (final e in extras) ...e.deltas,
    ]) {
      final current = map[d.playerId] ??
          PlayerStanding(player: Player(id: d.playerId, name: d.playerId));
      map[d.playerId] = current.add(d);
    }
    return map;
  }

  int get nextIndex => hands.length + 1;

  /// 而家獎池餘額（跟最後一鋪 [HandResult.jackpotPoolAfter] 減未 Undo 嘅退回）。
  /// 關 Jackpot／舊場＝0。
  int get jackpotPool {
    if (!rules.jackpotEnabled || rules.isPaoma || rules.isPoker) return 0;
    var pool = hands.isEmpty ? 0 : hands.last.jackpotPoolAfter;
    for (final e in extras) {
      if (e.kind != ExtraKind.jackpotRefund) continue;
      if (e.afterHand != hands.length) continue;
      for (final d in e.deltas) {
        pool -= d.amount;
      }
    }
    return pool < 0 ? 0 : pool;
  }

  HandResult record(HandDraft draft) {
    final scored = engine.score(
      index: nextIndex,
      players: _seats,
      draft: draft,
    );
    final prevPool = hands.isEmpty ? 0 : hands.last.jackpotPoolAfter;
    final result = _withJackpotForSeats(scored, _seats, prevPool);
    hands.add(result);
    return result;
  }

  /// 修改過往第 [handIndex] 鋪（1-based），毋須復原後面鋪數。
  /// 回傳所有有更新嘅 [HandResult]（一般只有該鋪；若開啟 Jackpot 則包含其後重算嘅鋪數）。
  List<HandResult> updateHand(int handIndex, HandDraft draft) {
    if (isSettled) throw ScoreException('已找數，唔可以再改');
    final pos = hands.indexWhere((h) => h.index == handIndex);
    if (pos < 0) throw ScoreException('搵唔到第 $handIndex 鋪');
    final seats = seatsAtHand(handIndex);
    final scored = engine.score(
      index: handIndex,
      players: seats,
      draft: draft,
    );
    final prevPool = pos == 0 ? 0 : hands[pos - 1].jackpotPoolAfter;
    final updated = _withJackpotForSeats(scored, seats, prevPool);
    hands[pos] = updated;
    final changed = <HandResult>[updated];
    if (rules.jackpotEnabled && !rules.isPaoma && !rules.isPoker) {
      var runningPool = updated.jackpotPoolAfter;
      for (var i = pos + 1; i < hands.length; i++) {
        final h = hands[i];
        final hSeats = seatsAtHand(h.index);
        final reBase = engine.score(
          index: h.index,
          players: hSeats,
          draft: HandDraft(
            type: h.type,
            winnerIds: h.winnerIds,
            discarderId: h.discarderId,
            faan: h.faan,
            baoPlayerId: h.baoPlayerId,
            note: h.note,
            horses: h.horses,
          ),
        );
        final recomputed = _withJackpotForSeats(reBase, hSeats, runningPool);
        hands[i] = recomputed;
        runningPool = recomputed.jackpotPoolAfter;
        changed.add(recomputed);
      }
    }
    return changed;
  }

  /// 將注入／派發併入 [base] deltas；關＝原樣。
  HandResult _withJackpotForSeats(
    HandResult base,
    List<Player> seats,
    int prevPool,
  ) {
    if (!rules.jackpotEnabled || rules.isPaoma || rules.isPoker) return base;
    final ante = rules.effectiveJackpotAnte;
    if (seats.isEmpty || ante < 1) return base;

    final injectTotal = ante * seats.length;
    var pool = prevPool + injectTotal;

    final shouldAward = (base.type == HandType.selfDraw ||
            base.type == HandType.discard) &&
        base.winnerIds.isNotEmpty &&
        pool > 0;
    var awardTotal = 0;
    final awardOf = <String, int>{};
    if (shouldAward) {
      awardTotal = pool;
      final winners = base.winnerIds;
      final n = winners.length;
      final share = awardTotal ~/ n;
      var left = awardTotal - share * n;
      for (final id in winners) {
        final add = share + (left > 0 ? 1 : 0);
        if (left > 0) left--;
        awardOf[id] = add;
      }
      pool = 0;
    }

    final amounts = <String, int>{
      for (final d in base.deltas) d.playerId: d.amount,
    };
    for (final p in seats) {
      amounts[p.id] = (amounts[p.id] ?? 0) - ante;
    }
    for (final e in awardOf.entries) {
      amounts[e.key] = (amounts[e.key] ?? 0) + e.value;
    }

    // 確保在座每位都有 delta 行（注入後可能原本 0）
    for (final p in seats) {
      amounts.putIfAbsent(p.id, () => 0);
    }

    final meta = {for (final d in base.deltas) d.playerId: d};
    final orderedIds = <String>[
      for (final p in seats) p.id,
      for (final id in amounts.keys)
        if (!seats.any((p) => p.id == id)) id,
    ];
    return HandResult(
      index: base.index,
      type: base.type,
      winnerIds: base.winnerIds,
      discarderId: base.discarderId,
      faan: base.faan,
      baoPlayerId: base.baoPlayerId,
      note: base.note,
      horses: base.horses,
      jackpotInject: injectTotal,
      jackpotAward: awardTotal,
      jackpotPoolAfter: pool,
      deltas: [
        for (final id in orderedIds)
          PlayerDelta(
            playerId: id,
            amount: amounts[id] ?? 0,
            hu: meta[id]?.hu ?? 0,
            chong: meta[id]?.chong ?? 0,
            zimo: meta[id]?.zimo ?? 0,
          ),
      ],
    );
  }

  /// 場結算前：剩餘獎池平均退回在座；已 0／已退過就 null。
  ExtraPayment? refundJackpotPool() {
    if (isSettled) throw ScoreException('已找數，唔可以再改');
    final pool = jackpotPool;
    if (pool <= 0) return null;
    final seats = _seats;
    if (seats.isEmpty) return null;
    final n = seats.length;
    final share = pool ~/ n;
    var left = pool - share * n;
    final deltas = <PlayerDelta>[];
    for (final p in seats) {
      final add = share + (left > 0 ? 1 : 0);
      if (left > 0) left--;
      if (add != 0) {
        deltas.add(PlayerDelta(playerId: p.id, amount: add));
      }
    }
    if (deltas.isEmpty) return null;
    final e = ExtraPayment(
      afterHand: hands.length,
      seq: _nextSeq(),
      kind: ExtraKind.jackpotRefund,
      actorId: seats.first.id,
      deltas: deltas,
    );
    extras.add(e);
    return e;
  }

  /// 換人：[seat] 號位（0–3）由而家坐嗰個換成 [incoming]。
  SeatSwap swap({required int seat, required Player incoming}) {
    if (isSettled) throw ScoreException('已找數，唔可以再換人');
    if (seat < 0 || seat >= _seats.length) {
      throw ScoreException('冇呢個座位');
    }
    if (_seats.any((p) => p.id == incoming.id)) {
      throw ScoreException('${incoming.name} 已經坐咗喺枱');
    }
    if (incoming.name.trim().isEmpty) throw ScoreException('未填新玩家名');
    final s = SeatSwap(
      afterHand: hands.length,
      seat: seat,
      outgoing: _seats[seat],
      incoming: incoming,
      seq: _nextSeq(),
    );
    _seats[seat] = incoming;
    swaps.add(s);
    return s;
  }

  /// 場上兩位玩家互換座位：[seatA] 同 [seatB] 對調。
  /// 以一對相連 [SeatSwap] 記錄，兼容現有資料庫／同步／上家方位重放。
  List<SeatSwap> exchangeSeats({required int seatA, required int seatB}) {
    if (isSettled) throw ScoreException('已找數，唔可以再換位');
    if (seatA < 0 ||
        seatA >= _seats.length ||
        seatB < 0 ||
        seatB >= _seats.length) {
      throw ScoreException('冇呢個座位');
    }
    if (seatA == seatB) {
      throw ScoreException('同一個座位唔使換位');
    }
    final a = _seats[seatA];
    final b = _seats[seatB];
    final seq1 = _nextSeq();
    final s1 = SeatSwap(
      afterHand: hands.length,
      seat: seatA,
      outgoing: a,
      incoming: b,
      seq: seq1,
    );
    final s2 = SeatSwap(
      afterHand: hands.length,
      seat: seatB,
      outgoing: b,
      incoming: a,
      seq: seq1 + 1,
    );
    _seats[seatA] = b;
    _seats[seatB] = a;
    swaps.add(s1);
    swaps.add(s2);
    return [s1, s2];
  }

  /// 判斷 [s] 係咪場上互換座位嘅後半筆紀錄；如係，回傳相配嘅前半筆。
  SeatSwap? pairedExchangeOf(SeatSwap s) {
    final idx = swaps.indexOf(s);
    if (idx <= 0) return null;
    final prev = swaps[idx - 1];
    if (prev.afterHand != s.afterHand) return null;
    if (prev.seat == s.seat) return null;
    if (prev.outgoing.id != s.incoming.id ||
        prev.incoming.id != s.outgoing.id) {
      return null;
    }
    final hasBetweenExtra = extras.any(
      (e) => e.afterHand == s.afterHand && e.seq > prev.seq && e.seq < s.seq,
    );
    if (hasBetweenExtra) return null;
    return prev;
  }

  /// 判斷 [s] 係咪屬於「場上兩人互換座位」嘅其中一筆（前半或後半）。
  bool isPartOfExchange(SeatSwap s) {
    if (pairedExchangeOf(s) != null) return true;
    final idx = swaps.indexOf(s);
    if (idx >= 0 && idx + 1 < swaps.length) {
      return pairedExchangeOf(swaps[idx + 1]) == s;
    }
    return false;
  }

  /// 找數調整：寫入一筆 [ExtraKind.settleAdjust]，令 [nets] 變成目標場淨額。
  /// [deltaByPlayer] 合計必須為 0。
  ExtraPayment recordSettleAdjust(Map<String, int> deltaByPlayer) {
    if (isSettled) throw ScoreException('已找數，唔可以再改');
    var sum = 0;
    for (final v in deltaByPlayer.values) {
      sum += v;
    }
    if (sum != 0) {
      throw ScoreException('找數調整合計必須為 0（而家 $sum）');
    }
    final actorId = deltaByPlayer.keys.isNotEmpty
        ? deltaByPlayer.keys.first
        : (_seats.isNotEmpty ? _seats.first.id : participants.first.id);
    final e = ExtraPayment(
      afterHand: hands.length,
      seq: _nextSeq(),
      kind: ExtraKind.settleAdjust,
      actorId: actorId,
      deltas: [
        for (final e in deltaByPlayer.entries)
          if (e.value != 0) PlayerDelta(playerId: e.key, amount: e.value),
      ],
    );
    if (e.deltas.isEmpty) return e;
    extras.add(e);
    return e;
  }

  /// 記一次槓或者追豬（金額跟 [rules] 嘅跑馬仔設定）。
  ExtraPayment recordExtra({
    required ExtraKind kind,
    required String actorId,
    String? fromId,
  }) {
    if (isSettled) throw ScoreException('已找數，唔可以再改');
    final e = ExtraPayment(
      afterHand: hands.length,
      seq: _nextSeq(),
      kind: kind,
      actorId: actorId,
      fromId: kind == ExtraKind.kongDiscard ? fromId : null,
      deltas: engine.scoreExtra(
        players: _seats,
        kind: kind,
        actorId: actorId,
        fromId: fromId,
      ),
    );
    extras.add(e);
    return e;
  }

  /// 最後一鋪之後最遲發生嘅換人／槓（Undo 會先還原佢）。
  Object? get _lastExtraEvent {
    Object? best;
    var bestSeq = -1;
    for (final s in swaps) {
      if (s.afterHand == hands.length && s.seq >= bestSeq) {
        best = s;
        bestSeq = s.seq;
      }
    }
    for (final e in extras) {
      if (e.afterHand == hands.length && e.seq >= bestSeq) {
        best = e;
        bestSeq = e.seq;
      }
    }
    return best;
  }

  /// 最後一件事係換人（喺最後一鋪之後）。
  bool get lastEventIsSwap => _lastExtraEvent is SeatSwap;

  /// 最後一件事係槓／追豬。
  bool get lastEventIsExtra => _lastExtraEvent is ExtraPayment;

  /// 最後一件事（Undo 會還原嘅嘢）：[SeatSwap]、[ExtraPayment]、
  /// [HandResult] 或者 null。
  Object? get lastEvent =>
      _lastExtraEvent ?? (hands.isEmpty ? null : hands.last);

  /// 還原最後一次換人（若係場上兩人換位則一併還原兩個座位）。
  SeatSwap? undoSwap() {
    final s = _lastExtraEvent;
    if (s is! SeatSwap) return null;
    final paired = pairedExchangeOf(s);
    swaps.remove(s);
    _seats[s.seat] = s.outgoing;
    if (paired != null) {
      swaps.remove(paired);
      _seats[paired.seat] = paired.outgoing;
    }
    return s;
  }

  ExtraPayment? undoExtra() {
    final e = _lastExtraEvent;
    if (e is! ExtraPayment) return null;
    extras.remove(e);
    return e;
  }

  /// 還原最後一件事。如果最後係換人／槓，就還原佢並回傳 null；
  /// 想分清楚先睇 [lastEvent]。
  HandResult? undo() {
    final last = _lastExtraEvent;
    if (last is SeatSwap) {
      undoSwap();
      return null;
    }
    if (last is ExtraPayment) {
      undoExtra();
      return null;
    }
    if (hands.isEmpty) return null;
    return hands.removeLast();
  }

  /// 換入嚟坐 [playerId] 嘅最近一次換人（用嚟顯示「替阿明」；場上互換座位唔計入替）。
  SeatSwap? swapInto(String playerId) {
    for (final s in swaps.reversed) {
      if (s.incoming.id == playerId && !isPartOfExchange(s)) return s;
    }
    return null;
  }

  /// 完整流水：每鋪（連累計）、換人（場上互換會合併為單條）、槓／追豬，按發生次序。
  List<SessionEvent> timeline() {
    final totals = {for (final p in participants) p.id: 0};
    final out = <SessionEvent>[];
    // (afterHand, seq, event)
    final between = <(int, int, Object)>[
      for (final s in swaps) (s.afterHand, s.seq, s),
      for (final e in extras) (e.afterHand, e.seq, e),
    ]..sort(
        (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    var k = 0;
    void flush(int afterHand) {
      while (k < between.length && between[k].$1 <= afterHand) {
        final ev = between[k].$3;
        if (ev is SeatSwap) {
          if (k + 1 < between.length && between[k + 1].$1 == ev.afterHand) {
            final nextEv = between[k + 1].$3;
            if (nextEv is SeatSwap &&
                nextEv.seat != ev.seat &&
                nextEv.outgoing.id == ev.incoming.id &&
                nextEv.incoming.id == ev.outgoing.id) {
              out.add(SwapEvent(ev, paired: nextEv));
              k += 2;
              continue;
            }
          }
          out.add(SwapEvent(ev));
        } else if (ev is ExtraPayment) {
          for (final d in ev.deltas) {
            totals[d.playerId] = (totals[d.playerId] ?? 0) + d.amount;
          }
          out.add(ExtraEvent(ev, Map.unmodifiable(totals)));
        }
        k++;
      }
    }

    flush(0);
    for (var i = 0; i < hands.length; i++) {
      for (final d in hands[i].deltas) {
        totals[d.playerId] = (totals[d.playerId] ?? 0) + d.amount;
      }
      out.add(HandEvent(hands[i], Map.unmodifiable(totals)));
      flush(i + 1);
    }
    return out;
  }

  Map<String, int> nets() => {
        for (final e in standings().entries) e.key: e.value.net,
      };

  /// 找數畫面預覽用淨額：若仍有未退回嘅 Jackpot 獎池（未找數時），
  /// 預先計入平均退回在座玩家嘅金額，確保合計為 0、唔會令找數頁崩潰。
  Map<String, int> netsForSettlement() {
    final map = nets();
    if (isSettled) return map;
    final pool = jackpotPool;
    if (pool <= 0 || _seats.isEmpty) return map;
    final n = _seats.length;
    final share = pool ~/ n;
    var left = pool - share * n;
    for (final p in _seats) {
      final add = share + (left > 0 ? 1 : 0);
      if (left > 0) left--;
      if (add != 0) {
        map[p.id] = (map[p.id] ?? 0) + add;
      }
    }
    return map;
  }

  List<Transfer> settlement() => settle(netsForSettlement());

  /// 原貌找數：逐鋪／槓轉帳串起（見 [originalAppearanceTransfers]）。
  /// 開啟 Jackpot 獎池時單鋪未必零和，改回傳以結算淨額計嘅轉帳以免崩潰。
  List<Transfer> originalSettlement() {
    final groups = <List<PlayerDelta>>[
      for (final h in hands) h.deltas,
      for (final e in extras) e.deltas,
    ];
    try {
      return originalAppearanceTransfers(groups);
    } on StateError {
      return settle(netsForSettlement());
    }
  }

  String settlementText() => formatSettlementText(
        title: '今晚找數（$title）',
        players: participants,
        transfers: settlement(),
      );

  Player playerById(String id) => participants.firstWhere(
        (p) => p.id == id,
        orElse: () => Player(id: id, name: id),
      );
}
