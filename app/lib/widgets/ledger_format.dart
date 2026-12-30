import 'package:scoring/scoring.dart';

/// 流水文字（純函數，冇 Flutter 依賴，方便測試）。

/// 「阿明 食糊 · 你 出銃」/「阿強 自摸」/「流局」/「阿美 炸糊」。
String handHeadline(HandResult h, String Function(String id) name) {
  switch (h.type) {
    case HandType.draw:
      return '流局';
    case HandType.falseHu:
      return '${name(h.discarderId ?? '')} 炸糊';
    case HandType.penalty:
      return '罰款';
    case HandType.selfDraw:
      final bao = h.baoPlayerId == null ? '' : ' · ${name(h.baoPlayerId!)} 包自摸';
      return '${name(h.winnerIds.first)} 自摸$bao';
    case HandType.discard:
      final w = h.winnerIds.map(name).join('、');
      final multi = h.winnerIds.length > 1 ? '（一炮多響）' : '';
      return '$w 食糊$multi · ${name(h.discarderId ?? '')} 出銃';
    case HandType.poker:
      final w = h.winnerIds.map(name).join('、');
      return '德州 · $w 贏';
  }
}

/// 「3番」/「雞糊」/「中 2 馬」；流局冇。
String? handScoreLabel(HandResult h, RuleSet rules) {
  if (h.type == HandType.draw) return null;
  if (h.type == HandType.poker) return null;
  if (rules.isPaoma) {
    if (h.type == HandType.falseHu) return '全中馬';
    return h.horses == 0 ? '冇中馬' : '中 ${h.horses} 馬';
  }
  if (h.faan == 0) return '雞糊';
  return '${h.faan}番';
}

/// 「第6鋪後：阿明 → 阿強 換人」，或場上互換時「第6鋪後：阿明 ↔ 阿強 互換座位」。
String swapLine(SeatSwap s, {SeatSwap? paired}) => paired != null
    ? '第${s.afterHand}鋪後：${s.outgoing.name} ↔ ${s.incoming.name} 互換座位'
    : '第${s.afterHand}鋪後：${s.outgoing.name} → ${s.incoming.name} 換人';

/// 「阿強 暗槓 · 三家各 $20」/「阿明 放槓俾阿強 $20」/「阿美 被追豬 · 俾三家各 $10」。
String extraLine(ExtraPayment e, String Function(String id) name) {
  final actor = name(e.actorId);
  final gain = e.amountOf(e.actorId);
  switch (e.kind) {
    case ExtraKind.kongDiscard:
      return '${name(e.fromId ?? '')} 放槓俾 $actor · \$$gain';
    case ExtraKind.kongExposed:
    case ExtraKind.kongConcealed:
      final payers = e.deltas.where((d) => d.amount < 0).toList();
      final each = payers.isEmpty ? 0 : -payers.first.amount;
      return '$actor ${extraKindLabel(e.kind)} · ${payers.length}家各 \$$each';
    case ExtraKind.chasePig:
      final takers = e.deltas.where((d) => d.amount > 0).toList();
      final each = takers.isEmpty ? 0 : takers.first.amount;
      return '$actor 被追豬 · 俾${takers.length}家各 \$$each';
    case ExtraKind.settleAdjust:
      return '找數調整金額';
    case ExtraKind.pokerBuyIn:
      return '$actor 德州買入';
    case ExtraKind.jackpotRefund:
      return '獎池退回（場結清）';
  }
}

/// 「獎池：注入 $4 · 派發 $4 → 餘 $0」；無關 Jackpot 就 null。
String? jackpotLedgerLine(HandResult h) {
  if (h.jackpotInject == 0 && h.jackpotAward == 0 && h.jackpotPoolAfter == 0) {
    return null;
  }
  final parts = <String>[];
  if (h.jackpotInject > 0) parts.add('注入 \$${h.jackpotInject}');
  if (h.jackpotAward > 0) parts.add('派發 \$${h.jackpotAward}');
  parts.add('餘 \$${h.jackpotPoolAfter}');
  return '獎池：${parts.join(' · ')}';
}

/// 一行嘅 +/− 文字。
String deltaText(int n) => n > 0 ? '+\$$n' : (n < 0 ? '−\$${n.abs()}' : '0');
