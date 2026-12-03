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

/// 進行中一手嘅主池／邊池（有人 all-in 唔同貢獻層先會有多個）。
List<SidePot> pokerLiveSidePots({
  required Map<String, int> contributions,
  required Set<String> folded,
}) {
  return buildSidePots(contribution: contributions, folded: folded);
}
