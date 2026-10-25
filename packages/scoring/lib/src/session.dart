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
  const SwapEvent(this.swap);
  final SeatSwap swap;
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
  })  : initialPlayers = List.unmodifiable(players),
        _seats = List.of(players),
        rules = rules,
        engine = ScoreEngine(rules),
        startedAt = startedAt ?? DateTime.now();

  final String id;
  String title;

  /// 開枱時嘅座位。
  final List<Player> initialPlayers;
  List<Player> _seats;
  final RuleSet rules;
  final ScoreEngine engine;
  String? groupId;
  SessionStatus status;
  final DateTime startedAt;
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

  /// 呢場所有打過嘅人：開枱四位 + 中途入替，唔重複。找數同戰績用呢個。
  List<Player> get participants {
    final seen = <String>{};
    return [
      for (final p in [...initialPlayers, ...swaps.map((s) => s.incoming)])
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

  HandResult record(HandDraft draft) {
    final result = engine.score(
      index: nextIndex,
      players: _seats,
      draft: draft,
    );
    hands.add(result);
    return result;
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

  /// 還原最後一次換人，座位交返原本嗰位。
  SeatSwap? undoSwap() {
    final s = _lastExtraEvent;
    if (s is! SeatSwap) return null;
    swaps.remove(s);
    _seats[s.seat] = s.outgoing;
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

  /// 換入嚟坐 [playerId] 嘅最近一次換人（用嚟顯示「替阿明」）。
  SeatSwap? swapInto(String playerId) {
    for (final s in swaps.reversed) {
      if (s.incoming.id == playerId) return s;
    }
    return null;
  }

  /// 完整流水：每鋪（連累計）、換人、槓／追豬，按發生次序。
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

  List<Transfer> settlement() => settle(nets());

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
