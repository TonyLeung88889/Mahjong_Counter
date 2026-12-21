import 'dart:convert';

import 'models.dart';
import 'session.dart';

/// 跑馬仔多人輪換：單次自動換人指示。
class PaomaRotationSwap {
  const PaomaRotationSwap({
    required this.seat,
    required this.outgoing,
    required this.incoming,
  });

  final int seat;
  final Player outgoing;
  final Player incoming;
}

/// 跑馬仔多人輪換狀態（>4 人參加時使用）。
///
/// - [waitingQueue] 按等候時間排序：索引 0 為**最久沒有玩**的玩家，新換落來的食糊者排到隊尾。
/// - [dealerSeat] 為目前莊家座位（0–3），決定雙響／多響時邊個位置最接近莊家。
class PaomaRotationState {
  const PaomaRotationState({
    this.enabled = false,
    this.dealerSeat = 0,
    this.waitingQueue = const [],
  });

  final bool enabled;
  final int dealerSeat;
  final List<Player> waitingQueue;

  bool get isActive => enabled && waitingQueue.isNotEmpty;

  PaomaRotationState copyWith({
    bool? enabled,
    int? dealerSeat,
    List<Player>? waitingQueue,
  }) =>
      PaomaRotationState(
        enabled: enabled ?? this.enabled,
        dealerSeat: (dealerSeat ?? this.dealerSeat) % 4,
        waitingQueue: waitingQueue == null
            ? this.waitingQueue
            : List.unmodifiable(waitingQueue),
      );

  /// 臨時加候補玩家去隊尾（已喺隊列或已入座會自動去重）。
  PaomaRotationState addBenchPlayer(
    Player player, {
    Iterable<String> seatedIds = const [],
  }) {
    final seated = seatedIds.toSet();
    if (seated.contains(player.id) ||
        waitingQueue.any((p) => p.id == player.id)) {
      return this;
    }
    return copyWith(waitingQueue: [...waitingQueue, player]);
  }

  /// 移除指定候補玩家。
  PaomaRotationState removeBenchPlayer(String playerId) {
    return copyWith(
      waitingQueue: [
        for (final p in waitingQueue)
          if (p.id != playerId) p,
      ],
    );
  }

  /// 手動換人後同步候補隊列：入座者移出隊列，離座者排到隊尾。
  PaomaRotationState syncAfterManualSwap(
    SeatSwap swap, {
    required List<Player> currentSeats,
  }) {
    final seatedIds = {for (final p in currentSeats) p.id};
    final nextQueue = <Player>[
      for (final p in waitingQueue)
        if (p.id != swap.incoming.id && !seatedIds.contains(p.id)) p,
    ];
    if (!seatedIds.contains(swap.outgoing.id) &&
        !nextQueue.any((p) => p.id == swap.outgoing.id)) {
      nextQueue.add(swap.outgoing);
    }
    return copyWith(waitingQueue: nextQueue);
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'dealerSeat': dealerSeat,
        'waitingQueue': [for (final p in waitingQueue) p.toJson()],
      };

  String encode() => jsonEncode(toJson());

  static PaomaRotationState? tryDecode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map<String, dynamic>) return null;
      return PaomaRotationState.fromJson(m);
    } on Object {
      return null;
    }
  }

  factory PaomaRotationState.fromJson(Map<String, dynamic> j) =>
      PaomaRotationState(
        enabled: j['enabled'] == true,
        dealerSeat: ((j['dealerSeat'] as num?)?.toInt() ?? 0) % 4,
        waitingQueue: [
          for (final raw in (j['waitingQueue'] as List? ?? const []))
            if (raw is Map<String, dynamic>) Player.fromJson(raw),
        ],
      );
}

/// 計算一鋪結束後嘅輪換計劃與下鋪狀態。
class PaomaRotationStep {
  const PaomaRotationStep({
    required this.swaps,
    required this.nextState,
  });

  final List<PaomaRotationSwap> swaps;
  final PaomaRotationState nextState;
}

/// 計算距離莊家嘅座位距離：0＝莊家本身、1＝下家、2＝對家、3＝上家。
int dealerProximity(int seat, int dealerSeat) =>
    ((seat - dealerSeat) % 4 + 4) % 4;

/// 跑馬仔食糊自動輪換演算：
/// - 單人食糊（自摸／出銃）：食糊者換落隊尾，由隊首（最久冇玩）入座。
/// - 雙響（或多響）：按座位距離目前莊家由近至遠排序（`dealerProximity`），
///   最久冇玩嘅候補先換入最接近莊家嘅食糊位，其餘依序入座；食糊者按次序排到隊尾。
/// - 若候補人數少於食糊人數（例如 5 人局雙響只有 1 位候補），只替換最接近莊家嘅食糊位。
PaomaRotationStep planPaomaRotation({
  required PaomaRotationState state,
  required List<Player> seats,
  required HandResult hand,
}) {
  if (seats.length != 4) {
    return PaomaRotationStep(swaps: const [], nextState: state);
  }

  final isWin =
      (hand.type == HandType.discard || hand.type == HandType.selfDraw) &&
          hand.winnerIds.isNotEmpty;
  final dealerId = seats[state.dealerSeat % 4].id;
  final dealerWon = isWin && hand.winnerIds.contains(dealerId);
  final nextDealer =
      (!isWin || dealerWon) ? state.dealerSeat % 4 : (state.dealerSeat + 1) % 4;

  if (!state.enabled || !isWin || state.waitingQueue.isEmpty) {
    return PaomaRotationStep(
      swaps: const [],
      nextState: state.copyWith(dealerSeat: nextDealer),
    );
  }

  // 搵出食糊座位，按最接近目前莊家排序（莊家 0 < 下家 1 < 對家 2 < 上家 3）
  final winningSeats = <int>[
    for (var i = 0; i < seats.length; i++)
      if (hand.winnerIds.contains(seats[i].id)) i,
  ]..sort(
      (a, b) => dealerProximity(a, state.dealerSeat)
          .compareTo(dealerProximity(b, state.dealerSeat)),
    );

  final queue = List<Player>.of(state.waitingQueue);
  final swaps = <PaomaRotationSwap>[];
  final outgoingToBack = <Player>[];

  for (final seatIdx in winningSeats) {
    if (queue.isEmpty) break;
    final incoming = queue.removeAt(0);
    final outgoing = seats[seatIdx];
    swaps.add(PaomaRotationSwap(
      seat: seatIdx,
      outgoing: outgoing,
      incoming: incoming,
    ));
    outgoingToBack.add(outgoing);
  }

  queue.addAll(outgoingToBack);

  return PaomaRotationStep(
    swaps: swaps,
    nextState: state.copyWith(
      dealerSeat: nextDealer,
      waitingQueue: queue,
    ),
  );
}
