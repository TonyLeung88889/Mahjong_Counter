import 'dart:math' as math;

import 'package:scoring/scoring.dart';

/// Pot 快捷加注：raise-to = currentBet + fraction × (pot + callNeed)，
/// 再夾喺 [minRaiseTo, maxRaiseTo]（最高＝All in）。
int pokerPotRaiseTo({
  required int pot,
  required int currentBet,
  required int have,
  required double fraction,
  required int minRaiseTo,
  required int maxRaiseTo,
}) {
  if (maxRaiseTo <= currentBet) return maxRaiseTo;
  final callNeed = math.max(0, currentBet - have);
  final raiseBy = (fraction * (pot + callNeed)).round();
  final raw = currentBet + raiseBy;
  final lo = math.min(minRaiseTo, maxRaiseTo);
  return raw.clamp(lo, maxRaiseTo);
}

/// 進行中一手嘅主池／邊池（只有真係有人 all-in 唔同貢獻層先會拆分，
/// 未有人 all-in 時一律合併顯示為單一主池）。
List<SidePot> pokerLiveSidePots({
  required Map<String, int> contributions,
  required Set<String> folded,
  Map<String, int>? chips,
  Set<String>? allInIds,
}) {
  final active = [
    for (final e in contributions.entries)
      if (e.value > 0 && !folded.contains(e.key)) e.key,
  ];
  if (active.isEmpty) return const [];
  if (chips != null || allInIds != null) {
    final effectiveAllIn = <String>{
      ...?allInIds,
      if (chips != null)
        for (final id in active)
          if ((chips[id] ?? 0) <= 0) id,
    };
    final maxActive = active.fold<int>(
      0,
      (m, id) => math.max(m, contributions[id] ?? 0),
    );
    final hasShortAllIn = effectiveAllIn.any(
      (id) =>
          (contributions[id] ?? 0) > 0 && (contributions[id] ?? 0) < maxActive,
    );
    if (!hasShortAllIn) {
      final total = contributions.values
          .where((v) => v > 0)
          .fold<int>(0, (a, b) => a + b);
      return total > 0
          ? [SidePot(amount: total, eligible: active.toSet())]
          : const [];
    }
  }
  final raw = buildSidePots(contribution: contributions, folded: folded);
  if (raw.length <= 1) return raw;
  final merged = <SidePot>[raw.first];
  for (var i = 1; i < raw.length; i++) {
    final prev = merged.last;
    final cur = raw[i];
    if (prev.eligible.length == cur.eligible.length &&
        prev.eligible.containsAll(cur.eligible)) {
      merged[merged.length - 1] = SidePot(
        amount: prev.amount + cur.amount,
        eligible: prev.eligible,
      );
    } else {
      merged.add(cur);
    }
  }
  return merged;
}
