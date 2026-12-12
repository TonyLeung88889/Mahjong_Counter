import 'dart:convert';

import 'package:scoring/scoring.dart';

/// 一手結束時自動／手動派彩嘅可見事件（UI banner）。
class PokerPotAward {
  const PokerPotAward({
    required this.winnerIds,
    required this.winnerNames,
    required this.amount,
    required this.autoFold,
    this.at,
  });

  final List<String> winnerIds;
  final List<String> winnerNames;
  final int amount;
  final bool autoFold;
  final DateTime? at;

  String get headline {
    final who = winnerNames.isEmpty ? '贏家' : winnerNames.join('、');
    if (autoFold) return '$who 贏得 Pot $amount（其餘 Fold）';
    return '$who 贏得 Pot $amount';
  }
}

/// 本機 kv 持久化嘅德州枱狀態（UI／controller；計分引擎用 scoring.PokerTableState）。
class LocalPokerState {
  LocalPokerState({
    required this.buttonIndex,
    required this.actingIndex,
    required this.folded,
    required this.chips,
    required this.moneyIn,
    this.finalChips = const {},
    Set<String>? stoodUp,
    this.handInProgress = false,
    this.pot = 0,
    this.currentBet = 0,
    this.lastRaiseSize = 0,
    this.street = 'preflop',
    this.showdownReady = false,
    Map<String, int>? contributions,
    Map<String, int>? betThisStreet,
    Set<String>? toAct,
    this.actionSeq = 0,
    List<int>? straddleSeats,
    List<PokerTelemetryAction>? handActions,
    List<String>? handActiveSeatIds,
  })  : stoodUp = stoodUp ?? {},
        contributions = contributions ?? {},
        betThisStreet = betThisStreet ?? {},
        toAct = toAct ?? {},
        straddleSeats = List<int>.from(straddleSeats ?? const []),
        handActions = List<PokerTelemetryAction>.from(handActions ?? const []),
        handActiveSeatIds = List<String>.from(handActiveSeatIds ?? const []);

  int buttonIndex;
  int actingIndex;
  Set<String> folded;
  Set<String> stoodUp;
  Map<String, int> chips;
  Map<String, int> moneyIn;
  Map<String, int> finalChips;

  /// 呢手總貢獻（結算／pot 用）。
  Map<String, int> contributions;

  /// 呢一街已下注（Call／Raise matching 用；過街清零）。
  Map<String, int> betThisStreet;

  /// 呢一街尚待行動嘅人；Raise 會重開。
  Set<String> toAct;
  bool handInProgress;
  bool showdownReady;
  int pot;
  int currentBet;

  /// 上一口加注幅度（開局＝大盲）。
  int lastRaiseSize;
  String street;

  /// 已套用到呢個 snapshot 嘅最高 poker action seq（live 同步用）。
  int actionSeq;

  /// 呢手已 post 嘅 straddle 座位（順序 = UTG, UTG+1…）。
  List<int> straddleSeats;

  /// 呢手行動遙測（GGPoker Smart HUD 用，結束一手時寫入 pkmeta:）。
  List<PokerTelemetryAction> handActions;

  /// 呢手開局時在座（未 stoodUp）玩家 id 順序。
  List<String> handActiveSeatIds;

  factory LocalPokerState.initial({
    required List<String> seatIds,
    required PokerRules rules,
  }) {
    final start = rules.buyInChips;
    final money = rules.buyInMoney;
    final chips = {for (final id in seatIds) id: start};
    final moneyIn = {for (final id in seatIds) id: money};
    return LocalPokerState(
      buttonIndex: 0,
      actingIndex: seatIds.length > 1 ? 1 : 0,
      folded: {},
      chips: chips,
      moneyIn: moneyIn,
    );
  }

  Map<String, dynamic> toJson() => {
        'buttonIndex': buttonIndex,
        'actingIndex': actingIndex,
        'folded': folded.toList(),
        'stoodUp': stoodUp.toList(),
        'chips': chips,
        'moneyIn': moneyIn,
        'finalChips': finalChips,
        'contributions': contributions,
        'betThisStreet': betThisStreet,
        'toAct': toAct.toList(),
        'handInProgress': handInProgress,
        'showdownReady': showdownReady,
        'pot': pot,
        'currentBet': currentBet,
        'lastRaiseSize': lastRaiseSize,
        'street': street,
        'actionSeq': actionSeq,
        'straddleSeats': straddleSeats,
        'handActions': [for (final a in handActions) a.toJson()],
        'handActiveSeatIds': handActiveSeatIds,
      };

  factory LocalPokerState.fromJson(Map<String, dynamic> j) => LocalPokerState(
        buttonIndex: (j['buttonIndex'] as num?)?.toInt() ?? 0,
        actingIndex: (j['actingIndex'] as num?)?.toInt() ?? 0,
        folded: {
          for (final x in (j['folded'] as List? ?? const [])) x.toString(),
        },
        stoodUp: {
          for (final x in (j['stoodUp'] as List? ?? const [])) x.toString(),
        },
        chips: {
          for (final e in (j['chips'] as Map? ?? const {}).entries)
            e.key.toString(): (e.value as num).toInt(),
        },
        moneyIn: {
          for (final e in (j['moneyIn'] as Map? ?? const {}).entries)
            e.key.toString(): (e.value as num).toInt(),
        },
        finalChips: {
          for (final e in (j['finalChips'] as Map? ?? const {}).entries)
            e.key.toString(): (e.value as num).toInt(),
        },
        contributions: {
          for (final e in (j['contributions'] as Map? ?? const {}).entries)
            e.key.toString(): (e.value as num).toInt(),
        },
        betThisStreet: {
          for (final e in (j['betThisStreet'] as Map? ?? const {}).entries)
            e.key.toString(): (e.value as num).toInt(),
        },
        toAct: {
          for (final x in (j['toAct'] as List? ?? const [])) x.toString(),
        },
        handInProgress: j['handInProgress'] == true,
        showdownReady: j['showdownReady'] == true,
        pot: (j['pot'] as num?)?.toInt() ?? 0,
        currentBet: (j['currentBet'] as num?)?.toInt() ?? 0,
        lastRaiseSize: (j['lastRaiseSize'] as num?)?.toInt() ?? 0,
        street: j['street']?.toString() ?? 'preflop',
        actionSeq: (j['actionSeq'] as num?)?.toInt() ?? 0,
        straddleSeats: [
          for (final x in (j['straddleSeats'] as List? ?? const []))
            (x as num).toInt(),
        ],
        handActions: [
          for (final x in (j['handActions'] as List? ?? const []))
            if (PokerTelemetryAction.fromJson(x) != null)
              PokerTelemetryAction.fromJson(x)!,
        ],
        handActiveSeatIds: [
          for (final x in (j['handActiveSeatIds'] as List? ?? const []))
            x.toString(),
        ],
      );

  String encode() => jsonEncode(toJson());

  static LocalPokerState? tryDecode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return LocalPokerState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}

String pokerStateKey(String sessionId) => 'poker_state:$sessionId';
