import 'models.dart';
import 'paoma.dart';
import 'rules.dart';

class ScoreException implements Exception {
  ScoreException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Pure function: one hand event → per-player money + stat increments.
class ScoreEngine {
  const ScoreEngine(this.rules);
  final RuleSet rules;

  HandResult score({
    required int index,
    required List<Player> players,
    required HandDraft draft,
  }) {
    if (players.length < 3) {
      throw ScoreException('至少需要 3 名玩家');
    }
    _validate(players, draft);

    final bags = {for (final p in players) p.id: _Bag(p.id)};

    switch (draft.type) {
      case HandType.draw:
        break;
      case HandType.falseHu:
        _applyFalseHu(bags, players, draft);
      case HandType.penalty:
        throw ScoreException('罰則請用專用 API，MVP 未開放手動金額');
      case HandType.selfDraw:
        _applySelfDraw(bags, players, draft);
      case HandType.discard:
        _applyDiscard(bags, players, draft);
      case HandType.poker:
        throw ScoreException('德州請用 PokerTable.recordHand，唔好經 ScoreEngine');
    }

    return HandResult(
      index: index,
      type: draft.type,
      winnerIds: List.unmodifiable(draft.winnerIds),
      discarderId: draft.discarderId,
      faan: draft.faan,
      baoPlayerId: draft.baoPlayerId,
      note: draft.note,
      horses: rules.isPaoma && draft.type == HandType.selfDraw ? draft.horses : 0,
      deltas: [
        for (final p in players)
          PlayerDelta(
            playerId: p.id,
            amount: bags[p.id]!.amount,
            hu: bags[p.id]!.hu,
            chong: bags[p.id]!.chong,
            zimo: bags[p.id]!.zimo,
          ),
      ],
    );
  }

  void _validate(List<Player> players, HandDraft draft) {
    final ids = players.map((p) => p.id).toSet();
    if (ids.length != players.length) {
      throw ScoreException('座位玩家 ID 重複，請重新開枱');
    }
    if (draft.type == HandType.draw) return;
    if (draft.type == HandType.falseHu) {
      final d = draft.discarderId;
      if (d == null || !ids.contains(d)) {
        throw ScoreException('未選擇炸糊者');
      }
      return;
    }

    if (draft.winnerIds.isEmpty) {
      throw ScoreException('未選擇食糊者');
    }
    if (draft.winnerIds.toSet().length != draft.winnerIds.length) {
      throw ScoreException('食糊者唔可以重複');
    }
    for (final id in draft.winnerIds) {
      if (!ids.contains(id)) throw ScoreException('食糊者不在本局');
    }
    if (rules.isPaoma) {
      if (draft.type == HandType.selfDraw &&
          (draft.horses < 0 || draft.horses > rules.paoma.horses)) {
        throw ScoreException('中馬數要 0–${rules.paoma.horses}');
      }
    } else {
      if (draft.faan < 0) {
        throw ScoreException('番數唔可以係負數');
      }
      if (draft.faan < rules.minFaan) {
        throw ScoreException('未達最低番數（${rules.minFaan} 番起糊）');
      }
    }
    if (draft.type == HandType.discard) {
      final d = draft.discarderId;
      if (d == null || !ids.contains(d)) {
        throw ScoreException('未選擇出銃者');
      }
      if (draft.winnerIds.contains(d)) {
        throw ScoreException('出銃者不能同時食糊');
      }
    }
    if (draft.type == HandType.selfDraw && draft.winnerIds.length != 1) {
      throw ScoreException('自摸只能有一名食糊者');
    }
    if (draft.baoPlayerId != null) {
      if (draft.type != HandType.selfDraw) {
        throw ScoreException('包自摸只適用於自摸');
      }
      if (!ids.contains(draft.baoPlayerId)) {
        throw ScoreException('包自摸者不在本局');
      }
      if (draft.winnerIds.contains(draft.baoPlayerId)) {
        throw ScoreException('食糊者唔可以包自己自摸');
      }
    }
  }

  void _applyFalseHu(
    Map<String, _Bag> bags,
    List<Player> players,
    HandDraft draft,
  ) {
    final offender = draft.discarderId!;
    final each = rules.falseHuEachFor(players.length - 1);
    for (final p in players) {
      if (p.id == offender) continue;
      bags[p.id]!.amount += each;
      bags[offender]!.amount -= each;
    }
  }

  void _applySelfDraw(
    Map<String, _Bag> bags,
    List<Player> players,
    HandDraft draft,
  ) {
    final winner = draft.winnerIds.single;
    final losers = [
      for (final p in players)
        if (p.id != winner) p.id,
    ];

    bags[winner]!.hu += 1;
    bags[winner]!.zimo += 1;

    // 港麻 zimoRuleVersion≥3：共收 = round(出銃×倍數)，再摊輸家；舊版／跑馬：每家固定份。
    if (!rules.isPaoma && rules.zimoRuleVersion >= 3) {
      final total = rules.selfDrawTotal(draft.faan);
      if (draft.baoPlayerId != null) {
        final bao = draft.baoPlayerId!;
        bags[bao]!.chong += 1;
        bags[bao]!.amount -= total;
        bags[winner]!.amount += total;
        return;
      }
      final n = losers.length;
      if (n == 0) return;
      final base = total ~/ n;
      var leftover = total - base * n;
      for (final id in losers) {
        final pay = base + (leftover > 0 ? 1 : 0);
        if (leftover > 0) leftover--;
        bags[id]!.amount -= pay;
        bags[winner]!.amount += pay;
      }
      return;
    }

    final unit = rules.isPaoma
        ? rules.paoma.selfDrawEach(draft.horses)
        : rules.selfDrawShare(draft.faan);

    if (draft.baoPlayerId != null) {
      final bao = draft.baoPlayerId!;
      final total = unit * losers.length;
      bags[bao]!.chong += 1;
      bags[bao]!.amount -= total;
      bags[winner]!.amount += total;
      return;
    }

    for (final id in losers) {
      bags[id]!.amount -= unit;
      bags[winner]!.amount += unit;
    }
  }

  void _applyDiscard(
    Map<String, _Bag> bags,
    List<Player> players,
    HandDraft draft,
  ) {
    final discarder = draft.discarderId!;
    bags[discarder]!.chong += 1;

    final multiWin = draft.winnerIds.length > 1;

    for (final winner in draft.winnerIds) {
      bags[winner]!.hu += 1;
      if (rules.isPaoma) {
        // 跑馬仔自摸先有馬：出銃唔計馬
        final payout = rules.paoma.discardPayoutFor(
          0,
          opponents: players.length - 1,
        );
        bags[discarder]!.amount -= payout;
        bags[winner]!.amount += payout;
        continue;
      }
      final payout = rules.payoutForFaan(draft.faan);
      final others = [
        for (final p in players)
          if (p.id != winner && p.id != discarder) p.id,
      ];

      // 港式標準：一炮多響由出銃者全包所有贏家，旁家唔使俾錢、贏家之間亦唔互俾。
      if (multiWin || rules.chongMode == ChongMode.full) {
        bags[discarder]!.amount -= payout;
        bags[winner]!.amount += payout;
      } else {
        _splitHalf(bags, winner, discarder, others, payout);
      }
    }
  }

  /// 半銃：出銃者付一半，其餘一半由另外幾家平分。
  /// 單數尾數一律由出銃者消化：出銃者嗰半向上取整，其餘家只付自己
  /// 份數嘅整數部分，分剩嘅都歸出銃者，所以其他人永遠唔會多過公平份額，
  /// 而總數仍然係零和。
  void _splitHalf(
    Map<String, _Bag> bags,
    String winner,
    String discarder,
    List<String> others,
    int payout,
  ) {
    final discarderShare = payout - payout ~/ 2;
    final rest = payout - discarderShare;
    bags[discarder]!.amount -= discarderShare;

    if (others.isEmpty) {
      bags[discarder]!.amount -= rest;
    } else {
      final each = rest ~/ others.length;
      final leftover = rest - each * others.length;
      for (final id in others) {
        bags[id]!.amount -= each;
      }
      bags[discarder]!.amount -= leftover;
    }
    bags[winner]!.amount += payout;
  }
}

extension ExtraScoring on ScoreEngine {
  /// 槓／追豬 → 每人金額。[players] 係而家坐喺枱嘅人。
  List<PlayerDelta> scoreExtra({
    required List<Player> players,
    required ExtraKind kind,
    required String actorId,
    String? fromId,
  }) {
    final ids = players.map((p) => p.id).toList();
    if (!ids.contains(actorId)) {
      throw ScoreException(kind == ExtraKind.chasePig ? '未揀被追豬嘅人' : '未揀開槓嘅人');
    }
    final p = rules.paoma;
    final amounts = {for (final id in ids) id: 0};
    final others = [
      for (final id in ids)
        if (id != actorId) id
    ];
    switch (kind) {
      case ExtraKind.kongDiscard:
        if (fromId == null || !ids.contains(fromId)) {
          throw ScoreException('未揀放槓嘅人');
        }
        if (fromId == actorId) throw ScoreException('唔可以自己放槓俾自己');
        amounts[fromId] = -p.kongDiscard;
        amounts[actorId] = p.kongDiscard;
      case ExtraKind.kongExposed:
      case ExtraKind.kongConcealed:
        final each = kind == ExtraKind.kongExposed
            ? p.kongExposedEach
            : p.kongConcealedEach;
        for (final id in others) {
          amounts[id] = -each;
        }
        amounts[actorId] = each * others.length;
      case ExtraKind.chasePig:
        for (final id in others) {
          amounts[id] = p.pigEach;
        }
        amounts[actorId] = -p.pigEach * others.length;
      case ExtraKind.pokerBuyIn:
        throw ScoreException('德州買入請用 PokerTable.recordBuyIn');
      case ExtraKind.settleAdjust:
        throw ScoreException('找數調整請用 recordSettleAdjust');
      case ExtraKind.jackpotRefund:
        throw ScoreException('獎池退回請用 GameSession.refundJackpotPool');
    }
    return [
      for (final id in ids) PlayerDelta(playerId: id, amount: amounts[id]!),
    ];
  }
}

class _Bag {
  _Bag(this.id);
  final String id;
  int amount = 0;
  int hu = 0;
  int chong = 0;
  int zimo = 0;
}
