import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../net/api_client.dart';
import 'bot_ai.dart';
import 'discard_reader.dart';
import 'hand_evaluator.dart';
import 'mahjong_tile.dart';

/// 單一玩家狀態（0=你，1=下家 AI，2=對家 AI，3=上家 AI）。
class TrainerPlayer {
  TrainerPlayer({
    required this.seat,
    required this.name,
    required this.isHuman,
    required this.closedTiles,
    List<Meld>? melds,
    List<int>? discards,
    List<int>? flowers,
    this.lastWaits = const [],
    this.lastLiveOuts = 0,
    this.lastPlan,
  })  : melds = melds ?? <Meld>[],
        discards = discards ?? <int>[],
        flowers = flowers ?? <int>[];

  final int seat;
  final String name;
  final bool isHuman;
  final List<int> closedTiles;
  final List<Meld> melds;
  final List<int> discards;
  final List<int> flowers;

  /// 上一次叫糊狀態（用於偵測「首次叫糊」同「摸牌後轉張」）。
  List<WaitInfo> lastWaits;
  int lastLiveOuts;
  BotPlan? lastPlan;

  Map<String, dynamic> toJson() => {
        'seat': seat,
        'name': name,
        'isHuman': isHuman,
        'closedTiles': closedTiles,
        'melds': [
          for (final m in melds)
            {
              'type': m.type.index,
              'tiles': m.tiles,
              'fromSeat': m.fromSeat,
            },
        ],
        'discards': discards,
        'flowers': flowers,
        'lastWaits': [for (final w in lastWaits) _waitToJson(w)],
        'lastLiveOuts': lastLiveOuts,
        if (lastPlan != null)
          'lastPlan': {
            'strategy': lastPlan!.strategy.index,
            'targetSuit': lastPlan!.targetSuit?.index,
            if (lastPlan!.tableNote != null) 'tableNote': lastPlan!.tableNote,
          },
      };

  static TrainerPlayer fromJson(Map<String, dynamic> j) {
    final planMap = j['lastPlan'] as Map<String, dynamic>?;
    return TrainerPlayer(
      seat: (j['seat'] as num).toInt(),
      name: j['name'] as String,
      isHuman: j['isHuman'] as bool,
      closedTiles: [
        for (final x in (j['closedTiles'] as List)) (x as num).toInt(),
      ],
      melds: [
        for (final m in (j['melds'] as List? ?? const []))
          Meld(
            type: MeldType.values[(m['type'] as num).toInt()],
            tiles: [for (final t in (m['tiles'] as List)) (t as num).toInt()],
            fromSeat: (m['fromSeat'] as num?)?.toInt(),
          ),
      ],
      discards: [
        for (final x in (j['discards'] as List? ?? const []))
          (x as num).toInt(),
      ],
      flowers: [
        for (final x in (j['flowers'] as List? ?? const []))
          (x as num).toInt(),
      ],
      lastWaits: [
        for (final w in (j['lastWaits'] as List? ?? const []))
          _waitFromJson(w as Map<String, dynamic>),
      ],
      lastLiveOuts: (j['lastLiveOuts'] as num?)?.toInt() ?? 0,
      lastPlan: planMap == null
          ? null
          : BotPlan(
              strategy: BotStrategy.values[(planMap['strategy'] as num).toInt()],
              targetSuit: planMap['targetSuit'] == null
                  ? null
                  : TileSuit.values[(planMap['targetSuit'] as num).toInt()],
              tableNote: planMap['tableNote'] as String?,
            ),
    );
  }
}

Map<String, dynamic> _waitToJson(WaitInfo w) => {
      'tile': w.tile,
      'shape': w.shape.index,
      'faan': w.faan,
      'yakuNames': w.yakuNames,
    };

WaitInfo _waitFromJson(Map<String, dynamic> j) => WaitInfo(
      tile: (j['tile'] as num).toInt(),
      shape: WaitShape.values[(j['shape'] as num).toInt()],
      faan: (j['faan'] as num).toInt(),
      yakuNames: [
        for (final s in (j['yakuNames'] as List? ?? const [])) s as String,
      ],
    );

/// 叫糊與轉張里程碑（完局復盤的核心教學資料）。
class TenpaiMilestone {
  const TenpaiMilestone({
    required this.turnNumber,
    required this.seat,
    required this.playerName,
    required this.isFirstTenpai,
    required this.discardedTile,
    required this.drawnTile,
    required this.previousWaits,
    required this.previousLiveOuts,
    required this.newWaits,
    required this.newLiveOuts,
    required this.planLabel,
    required this.reason,
    required this.principle,
    required this.closedSnapshot,
  });

  final int turnNumber;
  final int seat;
  final String playerName;
  final bool isFirstTenpai; // true = 首次叫糊；false = 摸牌後轉張
  final int discardedTile;
  final int? drawnTile;
  final List<WaitInfo> previousWaits;
  final int previousLiveOuts;
  final List<WaitInfo> newWaits;
  final int newLiveOuts;
  final String planLabel;
  final String reason;
  final String principle;
  final List<int> closedSnapshot;

  Map<String, dynamic> toJson() => {
        'turnNumber': turnNumber,
        'seat': seat,
        'playerName': playerName,
        'isFirstTenpai': isFirstTenpai,
        'discardedTile': discardedTile,
        'drawnTile': drawnTile,
        'previousWaits': [for (final w in previousWaits) _waitToJson(w)],
        'previousLiveOuts': previousLiveOuts,
        'newWaits': [for (final w in newWaits) _waitToJson(w)],
        'newLiveOuts': newLiveOuts,
        'planLabel': planLabel,
        'reason': reason,
        'principle': principle,
        'closedSnapshot': closedSnapshot,
      };

  static TenpaiMilestone fromJson(Map<String, dynamic> j) => TenpaiMilestone(
        turnNumber: (j['turnNumber'] as num).toInt(),
        seat: (j['seat'] as num).toInt(),
        playerName: j['playerName'] as String,
        isFirstTenpai: j['isFirstTenpai'] as bool,
        discardedTile: (j['discardedTile'] as num).toInt(),
        drawnTile: (j['drawnTile'] as num?)?.toInt(),
        previousWaits: [
          for (final w in (j['previousWaits'] as List? ?? const []))
            _waitFromJson(w as Map<String, dynamic>),
        ],
        previousLiveOuts: (j['previousLiveOuts'] as num?)?.toInt() ?? 0,
        newWaits: [
          for (final w in (j['newWaits'] as List? ?? const []))
            _waitFromJson(w as Map<String, dynamic>),
        ],
        newLiveOuts: (j['newLiveOuts'] as num?)?.toInt() ?? 0,
        planLabel: j['planLabel'] as String? ?? '',
        reason: j['reason'] as String? ?? '',
        principle: j['principle'] as String? ?? '',
        closedSnapshot: [
          for (final t in (j['closedSnapshot'] as List? ?? const []))
            (t as num).toInt(),
        ],
      );
}

/// 逐巡回放快照（用於復盤滑桿，還原每一巡 4 家手牌同牌河）。
class TurnSnapshot {
  const TurnSnapshot({
    required this.stepIndex,
    required this.turnNumber,
    required this.actorSeat,
    required this.summary,
    required this.hands,
    required this.melds,
    required this.discards,
    required this.wallRemaining,
    this.reason,
  });

  final int stepIndex;
  final int turnNumber;
  final int actorSeat;
  final String summary;
  final List<List<int>> hands;
  final List<List<Meld>> melds;
  final List<List<int>> discards;
  final int wallRemaining;
  final String? reason;

  Map<String, dynamic> toJson() => {
        'stepIndex': stepIndex,
        'turnNumber': turnNumber,
        'actorSeat': actorSeat,
        'summary': summary,
        'hands': hands,
        'melds': [
          for (final seatMelds in melds)
            [
              for (final m in seatMelds)
                {
                  'type': m.type.index,
                  'tiles': m.tiles,
                  'fromSeat': m.fromSeat,
                },
            ],
        ],
        'discards': discards,
        'wallRemaining': wallRemaining,
        if (reason != null) 'reason': reason,
      };

  static TurnSnapshot fromJson(Map<String, dynamic> j) => TurnSnapshot(
        stepIndex: (j['stepIndex'] as num).toInt(),
        turnNumber: (j['turnNumber'] as num).toInt(),
        actorSeat: (j['actorSeat'] as num).toInt(),
        summary: j['summary'] as String? ?? '',
        hands: [
          for (final h in (j['hands'] as List))
            [for (final t in (h as List)) (t as num).toInt()],
        ],
        melds: [
          for (final seatMelds in (j['melds'] as List))
            [
              for (final m in (seatMelds as List))
                Meld(
                  type: MeldType.values[(m['type'] as num).toInt()],
                  tiles: [
                    for (final t in (m['tiles'] as List)) (t as num).toInt(),
                  ],
                  fromSeat: (m['fromSeat'] as num?)?.toInt(),
                ),
            ],
        ],
        discards: [
          for (final d in (j['discards'] as List))
            [for (final t in (d as List)) (t as num).toInt()],
        ],
        wallRemaining: (j['wallRemaining'] as num).toInt(),
        reason: j['reason'] as String?,
      );
}

/// 助手模式即時引導建議（只用公開牌河＋副露＋玩家手牌計算，絕不偷睇對手暗牌）。
class HumanAssistantHint {
  const HumanAssistantHint({
    this.recommendedTile,
    required this.recommendedLabel,
    required this.planSummary,
    required this.rangeGuidance,
    required this.bestMoveReason,
    this.dangerWarning,
  });

  final int? recommendedTile;
  final String recommendedLabel;
  final String planSummary;
  final String rangeGuidance;
  final String bestMoveReason;
  final String? dangerWarning;
}

/// 玩家唔跟助手建議（或主動記低思路）時記錄嘅判斷邏輯，會連同牌局匯出畀 AI 核對對錯。
class HumanOverrideNote {
  const HumanOverrideNote({
    required this.turnNumber,
    this.recommendedTile,
    required this.recommendedAction,
    required this.recommendedReason,
    required this.chosenAction,
    required this.userReason,
    required this.handSnapshot,
  });

  final int turnNumber;
  final int? recommendedTile;
  final String recommendedAction;
  final String recommendedReason;
  final String chosenAction;
  final String userReason;
  final List<int> handSnapshot;

  Map<String, dynamic> toJson() => {
        'turnNumber': turnNumber,
        'recommendedTile': recommendedTile,
        'recommendedAction': recommendedAction,
        'recommendedReason': recommendedReason,
        'chosenAction': chosenAction,
        'userReason': userReason,
        'handSnapshot': handSnapshot,
      };

  static HumanOverrideNote fromJson(Map<String, dynamic> j) =>
      HumanOverrideNote(
        turnNumber: (j['turnNumber'] as num?)?.toInt() ?? 1,
        recommendedTile: (j['recommendedTile'] as num?)?.toInt(),
        recommendedAction: j['recommendedAction'] as String? ?? '',
        recommendedReason: j['recommendedReason'] as String? ?? '',
        chosenAction: j['chosenAction'] as String? ?? '',
        userReason: j['userReason'] as String? ?? '',
        handSnapshot: [
          for (final t in (j['handSnapshot'] as List? ?? const []))
            (t as num).toInt(),
        ],
      );
}

/// 玩家目前可揀嘅搶牌操作（食糊／明槓／碰／上）。
class PendingHumanClaim {
  const PendingHumanClaim({
    required this.discardedTile,
    required this.fromSeat,
    required this.canRon,
    required this.ronScore,
    required this.canPong,
    this.canKong = false,
    required this.chowCombos,
  });

  final int discardedTile;
  final int fromSeat;
  final bool canRon;
  final HkHandScore? ronScore;
  final bool canPong;
  final bool canKong;
  final List<List<int>> chowCombos;

  bool get hasAny => canRon || canKong || canPong || chowCombos.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'discardedTile': discardedTile,
        'fromSeat': fromSeat,
        'canRon': canRon,
        if (ronScore != null)
          'ronScore': {
            'faan': ronScore!.faan,
            'yakuNames': ronScore!.yakuNames,
          },
        'canPong': canPong,
        'canKong': canKong,
        'chowCombos': chowCombos,
      };

  static PendingHumanClaim fromJson(Map<String, dynamic> j) {
    final rs = j['ronScore'] as Map<String, dynamic>?;
    return PendingHumanClaim(
      discardedTile: (j['discardedTile'] as num).toInt(),
      fromSeat: (j['fromSeat'] as num).toInt(),
      canRon: j['canRon'] as bool? ?? false,
      ronScore: rs == null
          ? null
          : HkHandScore(
              faan: (rs['faan'] as num).toInt(),
              yakuNames: [
                for (final s in (rs['yakuNames'] as List? ?? const []))
                  s as String,
              ],
            ),
      canPong: j['canPong'] as bool? ?? false,
      canKong: j['canKong'] as bool? ?? false,
      chowCombos: [
        for (final c in (j['chowCombos'] as List? ?? const []))
          [for (final t in (c as List)) (t as num).toInt()],
      ],
    );
  }
}

class HandOutcome {
  const HandOutcome({
    required this.isDraw,
    this.winnerSeat,
    this.loserSeat,
    this.winTile,
    this.selfDraw = false,
    this.score,
  });

  final bool isDraw;
  final int? winnerSeat;
  final int? loserSeat;
  final int? winTile;
  final bool selfDraw;
  final HkHandScore? score;

  Map<String, dynamic> toJson() => {
        'isDraw': isDraw,
        'winnerSeat': winnerSeat,
        'loserSeat': loserSeat,
        'winTile': winTile,
        'selfDraw': selfDraw,
        if (score != null)
          'score': {
            'faan': score!.faan,
            'yakuNames': score!.yakuNames,
          },
      };

  static HandOutcome fromJson(Map<String, dynamic> j) {
    final s = j['score'] as Map<String, dynamic>?;
    return HandOutcome(
      isDraw: j['isDraw'] as bool? ?? false,
      winnerSeat: (j['winnerSeat'] as num?)?.toInt(),
      loserSeat: (j['loserSeat'] as num?)?.toInt(),
      winTile: (j['winTile'] as num?)?.toInt(),
      selfDraw: j['selfDraw'] as bool? ?? false,
      score: s == null
          ? null
          : HkHandScore(
              faan: (s['faan'] as num).toInt(),
              yakuNames: [
                for (final y in (s['yakuNames'] as List? ?? const []))
                  y as String,
              ],
            ),
    );
  }
}

/// 已儲存嘅對戰紀錄摘要（含完整狀態 JSON，可隨時繼續打或睇復盤）。
class TrainerSavedRecord {
  const TrainerSavedRecord({
    required this.sessionId,
    required this.seedLabel,
    required this.seedInt,
    required this.minFaan,
    this.countMenQing = true,
    this.useFlowers = false,
    required this.turnNumber,
    required this.isFinished,
    required this.summary,
    required this.savedAt,
    required this.rawJson,
  });

  final String sessionId;
  final String seedLabel;
  final int seedInt;
  final int minFaan;
  final bool countMenQing;
  final bool useFlowers;
  final int turnNumber;
  final bool isFinished;
  final String summary;
  final DateTime savedAt;
  final Map<String, dynamic> rawJson;

  static TrainerSavedRecord fromStateJson(Map<String, dynamic> j) {
    return TrainerSavedRecord(
      sessionId: j['sessionId'] as String? ?? (j['seedLabel'] as String? ?? ''),
      seedLabel: j['seedLabel'] as String? ?? '',
      seedInt: (j['seedInt'] as num?)?.toInt() ?? 0,
      minFaan: (j['minFaan'] as num?)?.toInt() ?? 3,
      countMenQing: j['countMenQing'] as bool? ?? true,
      useFlowers: j['useFlowers'] as bool? ?? false,
      turnNumber: (j['turnNumber'] as num?)?.toInt() ?? 1,
      isFinished: j['outcome'] != null,
      summary: j['recordSummary'] as String? ??
          (j['statusMessage'] as String? ?? '進行中'),
      savedAt: DateTime.tryParse(j['savedAt'] as String? ?? '') ??
          DateTime.now(),
      rawJson: j,
    );
  }
}

/// 數牌器快照（只統計公開牌河＋明副露＋自家手牌，絕無偷睇對手暗牌或牌牆）。
class TileCounterSnapshot {
  const TileCounterSnapshot({
    required this.seenCounts,
    required this.remainingCounts,
    required this.lastTiles,
    required this.exhaustedTiles,
    required this.wallRemaining,
  });

  /// 長度 34：每種牌已現張數（0–4）。
  final List<int> seenCounts;

  /// 長度 34：每種牌未現張數（4 - seen，0–4）。
  final List<int> remainingCounts;

  /// 絕張清單（剩 1 張未現）。
  final List<int> lastTiles;

  /// 已斷清單（剩 0 張未現）。
  final List<int> exhaustedTiles;

  final int wallRemaining;
}

/// 港麻人機對戰與實戰讀牌訓練控制器（支援門清開關、花牌補花與花糊、暗槓／明槓／加槓、讀場避撞上家 AI、十番一百帳本、數牌器與自動存檔）。
class TrainerController extends ChangeNotifier {
  TrainerController({
    this.api,
    this.minFaan = 3,
    this.countMenQing = true,
    this.useFlowers = false,
    this.botStepDelay = const Duration(milliseconds: 1100),
    DateTime Function()? clock,
    this.enablePersistence = true,
    bool autoStart = true,
  }) : _clock = clock ?? DateTime.now {
    if (autoStart) {
      startNewHand();
    }
  }

  /// 由已儲存嘅 JSON 建立只讀復盤用控制器（唔影響現正進行嘅場次）。
  factory TrainerController.fromSavedJson(Map<String, dynamic> json) {
    final c = TrainerController(
      enablePersistence: false,
      autoStart: false,
      botStepDelay: Duration.zero,
    );
    c._applyStateJson(json, resumeBotIfNeeded: false);
    return c;
  }

  /// 港麻訓練帳本預設：十番一百（10 番封頂 = $100，出銃全包，自摸 1.5 倍三家攤分）。
  static const RuleSet scoringRules = RuleSet(
    name: '十番一百',
    capFaan: 10,
    capMoney: 100,
    capEnabled: true,
  );

  /// AI 出牌速度檔位（預設中速 1.1s，方便邊打邊記牌／數絕張）。
  static const List<({String label, String shortLabel, Duration delay})>
      speedPresets = [
    (label: '慢 1.8s', shortLabel: '慢', delay: Duration(milliseconds: 1800)),
    (label: '中 1.1s', shortLabel: '中', delay: Duration(milliseconds: 1100)),
    (label: '快 0.45s', shortLabel: '快', delay: Duration(milliseconds: 450)),
  ];

  static const String _storageKey = 'trainer_saved_sessions_v1';
  static const String _rulesPrefsKey = 'trainer_rule_prefs_v1';
  static const String _ledgerPrefsKey = 'trainer_ledger_v1';
  static const String _speedPrefsKey = 'trainer_speed_ms_v1';
  static const int _maxSavedSessions = 30;
  static const List<String> windNames = ['東', '南', '西', '北'];
  static const List<String> defaultNames = ['你（自家）', '下家 AI', '對家 AI', '上家 AI'];

  /// 按「十番一百」計算自家於該局嘅實質盈虧（正數贏錢，負數輸錢）。
  static int humanDeltaForOutcome(HandOutcome? o) {
    if (o == null || o.isDraw) return 0;
    final faan = o.score?.faan ?? 0;
    if (o.selfDraw) {
      if (o.winnerSeat == 0) return scoringRules.selfDrawTotal(faan);
      return -scoringRules.selfDrawShare(faan);
    }
    if (o.winnerSeat == 0) return scoringRules.payoutForFaan(faan);
    if (o.loserSeat == 0) return -scoringRules.payoutForFaan(faan);
    return 0;
  }

  final ApiClient? api;
  final DateTime Function() _clock;
  final bool enablePersistence;
  int minFaan;
  bool countMenQing;
  bool useFlowers;
  Duration botStepDelay;

  String get rulesSummary =>
      '$minFaan番 · ${countMenQing ? '計門清' : '無門清'} · ${useFlowers ? '有花' : '無花'}';

  static Future<({int minFaan, bool countMenQing, bool useFlowers})>
      loadRulePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_rulesPrefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return (
            minFaan: (decoded['minFaan'] as num?)?.toInt() ?? 3,
            countMenQing: decoded['countMenQing'] as bool? ?? true,
            useFlowers: decoded['useFlowers'] as bool? ?? true,
          );
        }
      }
    } catch (_) {}
    return (minFaan: 3, countMenQing: true, useFlowers: true);
  }

  static Future<void> saveRulePrefs({
    required int minFaan,
    required bool countMenQing,
    required bool useFlowers,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _rulesPrefsKey,
        jsonEncode({
          'minFaan': minFaan,
          'countMenQing': countMenQing,
          'useFlowers': useFlowers,
        }),
      );
    } catch (_) {}
  }
  int _createdAtMs = 0;

  /// 十番一百累計帳本（自動儲存於本機）。
  int ledgerNetMoney = 0;
  int ledgerHands = 0;
  int ledgerWins = 0;
  int ledgerChongs = 0;
  int? lastHandDelta;
  bool _settledCurrentHand = false;

  String get speedShortLabel {
    final ms = botStepDelay.inMilliseconds;
    if (ms >= 1500) return '慢';
    if (ms <= 650) return '快';
    return '中';
  }

  String get speedFullLabel {
    final ms = botStepDelay.inMilliseconds;
    if (ms >= 1500) return '慢 1.8s';
    if (ms <= 650) return '快 0.45s';
    return '中 1.1s';
  }

  void setBotStepDelay(Duration delay) {
    if (botStepDelay == delay) return;
    botStepDelay = delay;
    if (enablePersistence) {
      _saveSpeedPref(delay).ignore();
    }
    notifyListeners();
  }

  void cycleBotSpeed() {
    final cur = speedShortLabel;
    final next = switch (cur) {
      '中' => speedPresets[0].delay,
      '慢' => speedPresets[2].delay,
      _ => speedPresets[1].delay,
    };
    setBotStepDelay(next);
  }

  static Future<Duration> loadSpeedPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ms = prefs.getInt(_speedPrefsKey);
      if (ms != null && ms >= 200 && ms <= 5000) {
        return Duration(milliseconds: ms);
      }
    } catch (_) {}
    return const Duration(milliseconds: 1100);
  }

  static Future<void> _saveSpeedPref(Duration delay) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_speedPrefsKey, delay.inMilliseconds);
    } catch (_) {}
  }

  Future<void> loadLedger() async {
    if (!enablePersistence) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_ledgerPrefsKey);
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        if (j is Map<String, dynamic>) {
          ledgerNetMoney = (j['netMoney'] as num?)?.toInt() ?? 0;
          ledgerHands = (j['hands'] as num?)?.toInt() ?? 0;
          ledgerWins = (j['wins'] as num?)?.toInt() ?? 0;
          ledgerChongs = (j['chongs'] as num?)?.toInt() ?? 0;
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> _saveLedger() async {
    if (!enablePersistence || _disposed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _ledgerPrefsKey,
        jsonEncode({
          'netMoney': ledgerNetMoney,
          'hands': ledgerHands,
          'wins': ledgerWins,
          'chongs': ledgerChongs,
        }),
      );
    } catch (_) {}
  }

  Future<void> resetLedger() async {
    ledgerNetMoney = 0;
    ledgerHands = 0;
    ledgerWins = 0;
    ledgerChongs = 0;
    lastHandDelta = null;
    await _saveLedger();
    notifyListeners();
  }

  void _settleOutcome(HandOutcome nextOutcome) {
    outcome = nextOutcome;
    if (_settledCurrentHand) return;
    _settledCurrentHand = true;
    final delta = humanDeltaForOutcome(nextOutcome);
    lastHandDelta = delta;
    ledgerNetMoney += delta;
    ledgerHands++;
    if (!nextOutcome.isDraw) {
      if (nextOutcome.winnerSeat == 0) ledgerWins++;
      if (nextOutcome.loserSeat == 0) ledgerChongs++;
    }
    _saveLedger().ignore();
  }

  /// 數牌器快照：嚴格只計公開牌河＋明副露＋自家手牌，助玩家訓練記剩牌與絕張。
  TileCounterSnapshot tileCounterSnapshot() {
    final seen = visibleCountsFor(observerSeat: 0);
    final rem = List<int>.filled(MahjongTile.totalKinds, 0);
    final last = <int>[];
    final exhausted = <int>[];
    for (var t = 0; t < MahjongTile.totalKinds; t++) {
      final r = (4 - seen[t]).clamp(0, 4);
      rem[t] = r;
      if (r == 1) {
        last.add(t);
      } else if (r == 0) {
        exhausted.add(t);
      }
    }
    return TileCounterSnapshot(
      seenCounts: seen,
      remainingCounts: rem,
      lastTiles: last,
      exhaustedTiles: exhausted,
      wallRemaining: wallRemaining,
    );
  }

  late String sessionId;
  late String seedLabel;
  late int seedInt;
  late List<TrainerPlayer> players;
  late List<int> wall;
  int wallCursor = 0;

  int currentSeat = 0;
  int turnNumber = 1;
  int? lastDrawnTile;
  bool lastDrawWasKong = false;
  int? lastDiscardedTile;
  int? lastDiscardSeat;
  String statusMessage = '';

  bool waitingForHumanDiscard = false;
  bool canHumanSelfDraw = false;
  HkHandScore? humanSelfDrawScore;
  PendingHumanClaim? pendingClaim;
  HandOutcome? outcome;

  final List<TenpaiMilestone> milestones = [];
  final List<TurnSnapshot> snapshots = [];
  final List<HumanOverrideNote> overrideNotes = [];

  bool _disposed = false;
  int _turnGen = 0;
  int _dealNonce = 0;
  Future<void> _saveChain = Future<void>.value();

  bool get isFinished => outcome != null;
  int get wallRemaining => math.max(0, wall.length - wallCursor);
  TrainerPlayer get human => players[0];

  /// 玩家自己回合可「暗槓」嘅牌種（手牌持有 4 張，且牌牆仲有補牌）。
  List<int> get humanConcealedKongTiles {
    if (!waitingForHumanDiscard || isFinished || wallRemaining <= 0) {
      return const [];
    }
    final counts = MahjongTile.toCounts(human.closedTiles);
    return [
      for (var t = 0; t < MahjongTile.totalKinds; t++)
        if (counts[t] == 4) t,
    ];
  }

  /// 玩家自己回合可「加槓」嘅牌種（手牌持有第 4 張，對應已有碰牌）。
  List<int> get humanAddKongTiles {
    if (!waitingForHumanDiscard || isFinished || wallRemaining <= 0) {
      return const [];
    }
    final counts = MahjongTile.toCounts(human.closedTiles);
    final out = <int>[];
    for (final m in human.melds) {
      if (m.type == MeldType.pong && counts[m.tiles.first] >= 1) {
        out.add(m.tiles.first);
      }
    }
    return out;
  }

  BotTableContext _tableContextFor(int seat) => BotTableContext(
        mySeat: seat,
        allDiscards: [for (final p in players) p.discards],
        allMelds: [for (final p in players) p.melds],
      );

  /// 讀取所有已儲存嘅訓練對戰紀錄（新至舊）：若已登入雲端會自動同數據庫合併同步。
  static Future<List<TrainerSavedRecord>> loadSavedRecords({
    ApiClient? api,
  }) async {
    final byId = <String, TrainerSavedRecord>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              final rec = TrainerSavedRecord.fromStateJson(item);
              if (rec.sessionId.isNotEmpty) byId[rec.sessionId] = rec;
            }
          }
        }
      }
    } catch (_) {}

    var mergedFromCloud = false;
    if (api != null && api.onlineAccount) {
      try {
        final remoteList = await api.listTrainerSessions();
        for (final row in remoteList) {
          final payload = row['payload'];
          if (payload is! Map<String, dynamic>) continue;
          final rec = TrainerSavedRecord.fromStateJson(payload);
          if (rec.sessionId.isEmpty) continue;
          final existing = byId[rec.sessionId];
          if (existing == null || rec.savedAt.isAfter(existing.savedAt)) {
            byId[rec.sessionId] = rec;
            mergedFromCloud = true;
          }
        }
      } catch (_) {}
    }

    final result = byId.values.toList()
      ..sort((a, b) => b.savedAt.compareTo(a.savedAt));

    if (mergedFromCloud) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final capped = result.take(_maxSavedSessions).toList();
        await prefs.setString(
          _storageKey,
          jsonEncode([for (final r in capped) r.rawJson]),
        );
      } catch (_) {}
    }
    return result;
  }

  /// 刪除指定場次紀錄（同步刪除本機與雲端數據庫）。
  static Future<void> deleteSavedRecord(
    String targetSessionId, {
    ApiClient? api,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final kept = [
            for (final item in decoded)
              if (item is Map<String, dynamic> &&
                  item['sessionId'] != targetSessionId)
                item,
          ];
          await prefs.setString(_storageKey, jsonEncode(kept));
        }
      }
    } catch (_) {}
    if (api != null && api.onlineAccount) {
      try {
        await api.deleteRemoteTrainerSession(targetSessionId);
      } catch (_) {}
    }
  }

  /// 開啟訓練畫面時嘗試自動接續最近 2 小時內「進行中」嘅場次；
  /// 超過 2 小時嘅舊未完成局唔會自動強載（仍可於「對戰紀錄」手動續打），避免重新開啟時重現舊種子。
  Future<bool> tryResumeLatestInProgress() async {
    if (!enablePersistence) return false;
    final now = _clock();
    final list = await loadSavedRecords(api: api);
    for (final rec in list) {
      if (!rec.isFinished &&
          now.difference(rec.savedAt).abs() <= const Duration(hours: 2)) {
        resumeSavedRecord(rec);
        return true;
      }
    }
    return false;
  }

  /// 載入並繼續任何一場已儲存紀錄。
  void resumeSavedRecord(TrainerSavedRecord record) {
    _applyStateJson(record.rawJson, resumeBotIfNeeded: true);
    notifyListeners();
  }

  void _applyStateJson(
    Map<String, dynamic> j, {
    required bool resumeBotIfNeeded,
  }) {
    _turnGen++;
    sessionId = j['sessionId'] as String? ?? (j['seedLabel'] as String? ?? '');
    seedLabel = j['seedLabel'] as String? ?? '';
    seedInt = (j['seedInt'] as num?)?.toInt() ?? 0;
    minFaan = (j['minFaan'] as num?)?.toInt() ?? 3;
    countMenQing = j['countMenQing'] as bool? ?? true;
    useFlowers = j['useFlowers'] as bool? ?? false;
    wall = [for (final x in (j['wall'] as List)) (x as num).toInt()];
    wallCursor = (j['wallCursor'] as num).toInt();
    currentSeat = (j['currentSeat'] as num).toInt();
    turnNumber = (j['turnNumber'] as num).toInt();
    lastDrawnTile = (j['lastDrawnTile'] as num?)?.toInt();
    lastDrawWasKong = j['lastDrawWasKong'] as bool? ?? false;
    lastDiscardedTile = (j['lastDiscardedTile'] as num?)?.toInt();
    lastDiscardSeat = (j['lastDiscardSeat'] as num?)?.toInt();
    statusMessage = j['statusMessage'] as String? ?? '';
    waitingForHumanDiscard = j['waitingForHumanDiscard'] as bool? ?? false;
    canHumanSelfDraw = j['canHumanSelfDraw'] as bool? ?? false;
    final hs = j['humanSelfDrawScore'] as Map<String, dynamic>?;
    humanSelfDrawScore = hs == null
        ? null
        : HkHandScore(
            faan: (hs['faan'] as num).toInt(),
            yakuNames: [
              for (final y in (hs['yakuNames'] as List? ?? const []))
                y as String,
            ],
          );
    final pc = j['pendingClaim'] as Map<String, dynamic>?;
    pendingClaim = pc == null ? null : PendingHumanClaim.fromJson(pc);
    final oc = j['outcome'] as Map<String, dynamic>?;
    outcome = oc == null ? null : HandOutcome.fromJson(oc);
    _settledCurrentHand = outcome != null;
    lastHandDelta = outcome == null ? null : humanDeltaForOutcome(outcome);

    players = [
      for (final p in (j['players'] as List))
        TrainerPlayer.fromJson(p as Map<String, dynamic>),
    ];
    milestones
      ..clear()
      ..addAll([
        for (final m in (j['milestones'] as List? ?? const []))
          TenpaiMilestone.fromJson(m as Map<String, dynamic>),
      ]);
    snapshots
      ..clear()
      ..addAll([
        for (final s in (j['snapshots'] as List? ?? const []))
          TurnSnapshot.fromJson(s as Map<String, dynamic>),
      ]);
    overrideNotes
      ..clear()
      ..addAll([
        for (final n in (j['overrideNotes'] as List? ?? const []))
          HumanOverrideNote.fromJson(n as Map<String, dynamic>),
      ]);

    if (resumeBotIfNeeded &&
        !isFinished &&
        pendingClaim == null &&
        !waitingForHumanDiscard &&
        currentSeat != 0) {
      final bot = players[currentSeat];
      if (bot.closedTiles.length % 3 == 2) {
        _scheduleBotTurn(bot, drawnTile: lastDrawnTile, kongDraw: lastDrawWasKong);
      } else {
        _drawForCurrentSeat();
      }
    }
  }

  String _buildRecordSummary() {
    if (outcome != null) {
      if (outcome!.isDraw) return '流局（共 $turnNumber 巡）';
      final wName = players[outcome!.winnerSeat!].name;
      final winTile = MahjongTile.nameOf(outcome!.winTile!);
      final faan = outcome!.score?.faan ?? 0;
      return '$wName${outcome!.selfDraw ? '自摸' : '食糊'} $winTile（$faan 番）';
    }
    return '進行中 · 第 $turnNumber 巡（餘牌 $wallRemaining）';
  }

  Map<String, dynamic> toStateJson() => {
        'sessionId': sessionId,
        'seedLabel': seedLabel,
        'seedInt': seedInt,
        'minFaan': minFaan,
        'countMenQing': countMenQing,
        'useFlowers': useFlowers,
        'wall': wall,
        'wallCursor': wallCursor,
        'currentSeat': currentSeat,
        'turnNumber': turnNumber,
        'lastDrawnTile': lastDrawnTile,
        'lastDrawWasKong': lastDrawWasKong,
        'lastDiscardedTile': lastDiscardedTile,
        'lastDiscardSeat': lastDiscardSeat,
        'statusMessage': statusMessage,
        'recordSummary': _buildRecordSummary(),
        'savedAt': _clock().toIso8601String(),
        'waitingForHumanDiscard': waitingForHumanDiscard,
        'canHumanSelfDraw': canHumanSelfDraw,
        if (humanSelfDrawScore != null)
          'humanSelfDrawScore': {
            'faan': humanSelfDrawScore!.faan,
            'yakuNames': humanSelfDrawScore!.yakuNames,
          },
        if (pendingClaim != null) 'pendingClaim': pendingClaim!.toJson(),
        if (outcome != null) 'outcome': outcome!.toJson(),
        'players': [for (final p in players) p.toJson()],
        'milestones': [for (final m in milestones) m.toJson()],
        'snapshots': [for (final s in snapshots) s.toJson()],
        'overrideNotes': [for (final n in overrideNotes) n.toJson()],
      };

  Map<String, dynamic> toServerPayload(Map<String, dynamic> stateJson) {
    final nowMs = _clock().millisecondsSinceEpoch;
    String? outcomeType;
    if (outcome != null) {
      if (outcome!.isDraw) {
        outcomeType = 'draw';
      } else if (outcome!.winnerSeat == 0) {
        outcomeType = outcome!.selfDraw ? 'human_zimo' : 'human_ron';
      } else if (outcome!.loserSeat == 0) {
        outcomeType = 'human_chong';
      } else {
        outcomeType = 'bot_win';
      }
    }
    var reachedTenpai = false;
    int? firstTenpaiTurn;
    var waitSwitches = 0;
    for (final m in milestones) {
      if (m.seat != 0) continue;
      if (m.isFirstTenpai) {
        reachedTenpai = true;
        if (firstTenpaiTurn == null || m.turnNumber < firstTenpaiTurn) {
          firstTenpaiTurn = m.turnNumber;
        }
      } else {
        waitSwitches++;
      }
    }
    return {
      'seedLabel': seedLabel,
      'seedInt': seedInt,
      'minFaan': minFaan,
      'status': isFinished ? 'finished' : 'in_progress',
      'turnNumber': turnNumber,
      'summary': _buildRecordSummary(),
      'outcomeType': outcomeType,
      'winnerSeat': outcome?.winnerSeat,
      'loserSeat': outcome?.loserSeat,
      'winFaan': outcome?.score?.faan,
      'humanDiscards': human.discards.length,
      'humanMelds': human.melds.length,
      'humanReachedTenpai': reachedTenpai,
      'humanTenpaiTurn': firstTenpaiTurn,
      'humanWaitSwitches': waitSwitches,
      'payload': stateJson,
      'createdAt': _createdAtMs > 0 ? _createdAtMs : nowMs,
      'updatedAt': nowMs,
    };
  }

  Future<void> saveNow() {
    if (!enablePersistence || _disposed) return Future<void>.value();
    _saveChain = _saveChain.then((_) => _writeCurrentState());
    return _saveChain;
  }

  Future<void> _writeCurrentState() async {
    if (!enablePersistence || _disposed) return;
    final stateJson = toStateJson();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      final list = <Map<String, dynamic>>[];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic> &&
                item['sessionId'] != sessionId) {
              list.add(item);
            }
          }
        }
      }
      list.insert(0, stateJson);
      if (list.length > _maxSavedSessions) {
        list.removeRange(_maxSavedSessions, list.length);
      }
      await prefs.setString(_storageKey, jsonEncode(list));
    } catch (_) {}
    final client = api;
    if (client != null && client.onlineAccount) {
      try {
        await client.putTrainerSession(sessionId, toServerPayload(stateJson));
      } catch (_) {}
    }
  }

  void _persistAsync() {
    if (!enablePersistence || _disposed) return;
    saveNow().ignore();
  }

  /// 一鍵匯出完整結構化牌局紀錄，方便直接貼上 Gemini / ChatGPT / Claude 做深度復盤分析。
  String buildAiAnalysisPrompt() {
    final buf = StringBuffer();
    String fmtTiles(List<int> tiles) =>
        tiles.map(MahjongTile.nameOf).join(' ');
    String fmtMelds(List<Meld> melds) {
      if (melds.isEmpty) return '無副露';
      return melds
          .map((m) => '[${m.label}:${m.tiles.map(MahjongTile.nameOf).join('')}]')
          .join(' ');
    }

    buf.writeln('請你以香港麻雀（清章 $minFaan 番起糊）實戰教練身份，幫我深入復盤以下呢一鋪牌局：');
    buf.writeln('請重點分析：');
    buf.writeln('1. 我（東位／自家）嘅起手規劃、做牌方向（染手／對對糊／門清）與轉折點係咪合理；');
    buf.writeln('2. 面對上家同其餘兩家嘅牌河棄張，我應唔應該避撞、硬撞定靠碰唔靠上；');
    buf.writeln('3. 指出最關鍵 2–3 巡我可以打得更好（或更安全／多飛）嘅選擇同原因。');
    if (overrideNotes.isNotEmpty) {
      buf.writeln(
        '4. 逐項點評我喺「玩家自訂判斷 vs 助手建議」入面寫低嘅思考邏輯，講清楚我唔跟助手建議嘅判斷啱唔啱、有無盲點或其實打得比助手更好。',
      );
    }
    buf.writeln();
    buf.writeln('## 牌局摘要');
    buf.writeln(
      '- 規則：港麻清章 $minFaan 番起糊（${countMenQing ? '計門清' : '無門清'}、${useFlowers ? '有花牌／含花糊' : '無花'}）',
    );
    buf.writeln('- 種子碼：$seedLabel');
    buf.writeln('- 總巡數：$turnNumber 巡（餘牌 $wallRemaining 張）');
    buf.writeln('- 結果：${_buildRecordSummary()}');
    if (outcome?.score != null && outcome!.score!.yakuNames.isNotEmpty) {
      buf.writeln('- 番型：${outcome!.score!.yakuNames.join(' ＋ ')}');
    }
    buf.writeln();

    buf.writeln('## 四家完局手牌與方向');
    for (final p in players) {
      final wind = windNames[p.seat];
      buf.writeln('### ${p.name}（$wind位）');
      if (p.lastPlan != null) {
        final note = p.lastPlan!.tableNote != null
            ? '｜讀場：${p.lastPlan!.tableNote}'
            : '';
        buf.writeln('- 做牌方向：${p.lastPlan!.description}$note');
      }
      if (useFlowers) {
        buf.writeln('- 花牌：${p.flowers.isEmpty ? '無花' : fmtTiles(p.flowers)}');
      }
      buf.writeln('- 副露：${fmtMelds(p.melds)}');
      buf.writeln('- 暗牌：${fmtTiles(p.closedTiles)}');
      buf.writeln('- 牌河：${p.discards.isEmpty ? '無' : fmtTiles(p.discards)}');
      if (p.lastWaits.isNotEmpty) {
        final ws = p.lastWaits
            .map((w) => '${MahjongTile.nameOf(w.tile)}(${w.shape.label})')
            .join('、');
        buf.writeln('- 最後叫糊：$ws（剩 ${p.lastLiveOuts} 飛）');
      }
    }
    buf.writeln();

    if (milestones.isNotEmpty) {
      buf.writeln('## 叫糊與轉張時間軸');
      for (final m in milestones) {
        final tag = m.isFirstTenpai ? '首次叫糊' : '摸牌轉張';
        buf.writeln(
          '- 第 ${m.turnNumber} 巡｜${m.playerName} [$tag]（${m.planLabel}）：${m.reason}（原則：${m.principle}）',
        );
      }
      buf.writeln();
    }

    buf.writeln('## 公開牌河讀牌推算（自家視角）');
    for (var s = 1; s <= 3; s++) {
      final a = publicReadingOf(s);
      buf.writeln('- ${a.playerName}（${windNames[s]}位）：${a.suspectedStyle}');
      for (final clue in a.clues) {
        buf.writeln('  - $clue');
      }
    }
    buf.writeln();

    if (overrideNotes.isNotEmpty) {
      buf.writeln('## 玩家自訂判斷 vs 助手建議（請逐項點評玩家邏輯對唔對）');
      for (final n in overrideNotes) {
        buf.writeln(
          '- 第 ${n.turnNumber} 巡｜助手建議：${n.recommendedAction}（${n.recommendedReason}）｜我方選擇：${n.chosenAction}｜我方理由：${n.userReason}',
        );
      }
      buf.writeln();
    }

    buf.writeln('## 逐巡行動紀錄');
    for (final snap in snapshots) {
      final reasonPart = (snap.reason != null && snap.reason!.isNotEmpty)
          ? ' ｜ 思路：${snap.reason}'
          : '';
      buf.writeln(
        '- [步${snap.stepIndex + 1} / 第${snap.turnNumber}巡] ${snap.summary}$reasonPart',
      );
    }

    return buf.toString().trimRight();
  }

  /// 一鍵匯出所有歷史 AI 對戰場次（跨局風格、勝率、做牌傾向與關鍵叫糊／轉張彙總），直接貼去外部 AI 做整體教練分析。
  static String buildAllRecordsAiPrompt(List<TrainerSavedRecord> records) {
    final buf = StringBuffer();
    String fmtTiles(List<int> tiles) =>
        tiles.map(MahjongTile.nameOf).join(' ');
    String fmtMelds(List<Meld> melds) {
      if (melds.isEmpty) return '無副露';
      return melds
          .map((m) => '[${m.label}:${m.tiles.map(MahjongTile.nameOf).join('')}]')
          .join(' ');
    }
    String fmtTime(DateTime dt) {
      String p2(int n) => n.toString().padLeft(2, '0');
      return '${dt.year}-${p2(dt.month)}-${p2(dt.day)} ${p2(dt.hour)}:${p2(dt.minute)}';
    }

    var finished = 0;
    var humanWins = 0;
    var humanZimo = 0;
    var humanChong = 0;
    var draws = 0;
    var totalWinFaan = 0;

    final controllers = <TrainerController>[];
    for (final rec in records) {
      final c = TrainerController.fromSavedJson(rec.rawJson);
      controllers.add(c);
      final o = c.outcome;
      if (o != null) {
        finished++;
        if (o.isDraw) {
          draws++;
        } else if (o.winnerSeat == 0) {
          humanWins++;
          if (o.selfDraw) humanZimo++;
          totalWinFaan += o.score?.faan ?? 0;
        } else if (o.loserSeat == 0) {
          humanChong++;
        }
      }
    }

    buf.writeln('請你以香港麻雀（清章）長期實戰教練身份，綜合以下我所有 ${records.length} 場 AI 訓練紀錄，幫我做一次跨局深度體檢：');
    buf.writeln('請重點分析：');
    buf.writeln('1. 我嘅整體打法風格、強項與最常重複出現嘅盲點（例如做染手過度戀戰、防守唔夠謹慎、叫糊太慢或飛數偏少）；');
    buf.writeln('2. 我嘅食糊率、出銃率與番數分佈係咪健康，邊類牌局我處理得最好／最易輸；');
    buf.writeln('3. 畀我 3 個最具體、下一鋪即刻可以用得上嘅改進清單。');
    buf.writeln();
    buf.writeln('## 整體統計摘要');
    buf.writeln('- 總場次：${records.length} 場（已完成 $finished 場，進行中 ${records.length - finished} 場）');
    if (finished > 0) {
      final winRate = ((humanWins / finished) * 100).toStringAsFixed(1);
      final chongRate = ((humanChong / finished) * 100).toStringAsFixed(1);
      final avgFaan =
          humanWins > 0 ? (totalWinFaan / humanWins).toStringAsFixed(1) : '0.0';
      buf.writeln(
        '- 自家戰績：食糊 $humanWins 場（自摸 $humanZimo，勝率 $winRate%，平均 $avgFaan 番）｜出銃 $humanChong 場（$chongRate%）｜流局 $draws 場',
      );
    }
    buf.writeln();

    buf.writeln('## 逐場歷史紀錄（新至舊）');
    for (var i = 0; i < records.length; i++) {
      final rec = records[i];
      final c = controllers[i];
      final h = c.human;
      buf.writeln(
        '### 第 ${i + 1} 場｜${fmtTime(rec.savedAt)}｜${rec.isFinished ? '已完成' : '進行中'}（${c.rulesSummary}）',
      );
      buf.writeln('- 種子碼：${rec.seedLabel}｜總巡數：${c.turnNumber} 巡（餘牌 ${c.wallRemaining}）');
      buf.writeln('- 結果：${rec.summary}');
      if (c.outcome?.score != null && c.outcome!.score!.yakuNames.isNotEmpty) {
        buf.writeln('- 番型：${c.outcome!.score!.yakuNames.join(' ＋ ')}');
      }
      if (c.useFlowers) {
        buf.writeln('- 自家花牌：${h.flowers.isEmpty ? '無花' : fmtTiles(h.flowers)}');
      }
      buf.writeln('- 自家副露：${fmtMelds(h.melds)}');
      buf.writeln('- 自家暗牌：${fmtTiles(h.closedTiles)}');
      buf.writeln('- 自家牌河：${h.discards.isEmpty ? '無' : fmtTiles(h.discards)}');
      if (h.lastWaits.isNotEmpty) {
        final ws = h.lastWaits
            .map((w) => '${MahjongTile.nameOf(w.tile)}(${w.shape.label})')
            .join('、');
        buf.writeln('- 自家最後叫糊：$ws（剩 ${h.lastLiveOuts} 飛）');
      }
      final oppSummary = [
        for (var s = 1; s <= 3; s++)
          '${c.players[s].name}：${c.players[s].lastPlan?.description ?? '未定型'}${c.players[s].melds.isEmpty ? '' : ' ${fmtMelds(c.players[s].melds)}'}',
      ].join('；');
      buf.writeln('- 三家 AI 方向：$oppSummary');
      if (c.milestones.isNotEmpty) {
        buf.writeln('- 叫糊／轉張關鍵：');
        for (final m in c.milestones) {
          final tag = m.isFirstTenpai ? '首次叫糊' : '轉張';
          buf.writeln(
            '  - 第 ${m.turnNumber} 巡 ${m.playerName} [$tag]：${m.reason}',
          );
        }
      }
      if (c.overrideNotes.isNotEmpty) {
        buf.writeln('- 玩家自訂判斷 vs 助手建議（請點評邏輯對錯）：');
        for (final n in c.overrideNotes) {
          buf.writeln(
            '  - 第 ${n.turnNumber} 巡 助手「${n.recommendedAction}」 vs 我揀「${n.chosenAction}」｜理由：${n.userReason}',
          );
        }
      }
      buf.writeln();
      c.dispose();
    }

    return buf.toString().trimRight();
  }

  /// 以「今日日期＋時分秒＋毫秒」生成偽隨機種子碼，確保每一鋪開局牌序都唔一樣。
  (String, int) _generateDateTimeSeed() {
    final now = _clock();
    _dealNonce++;
    String p2(int n) => n.toString().padLeft(2, '0');
    String p3(int n) => n.toString().padLeft(3, '0');
    final label =
        '${now.year}${p2(now.month)}${p2(now.day)}-${p2(now.hour)}${p2(now.minute)}${p2(now.second)}-${p3(now.millisecond)}';
    var hash = 0x811C9DC5;
    final raw = '$label-$_dealNonce-${now.microsecondsSinceEpoch}';
    for (final code in raw.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0x7FFFFFFF;
    }
    return (label, hash);
  }

  static String _sanitizeId(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '-');
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  /// 開新一鋪（可傳入指定種子以便重玩同一副牌）。
  void startNewHand({int? customSeed, String? customSeedLabel}) {
    _turnGen++;
    _createdAtMs = _clock().millisecondsSinceEpoch;
    if (customSeed != null) {
      seedInt = customSeed;
      seedLabel = customSeedLabel ?? 'SEED-$customSeed';
      sessionId = _sanitizeId('tr-$seedLabel-${_clock().microsecondsSinceEpoch}');
    } else {
      final (label, seed) = _generateDateTimeSeed();
      seedLabel = label;
      seedInt = seed;
      sessionId = _sanitizeId('tr-$label-$_dealNonce');
    }

    final rng = math.Random(seedInt);
    wall = MahjongTile.fullWall(withFlowers: useFlowers);
    for (var i = wall.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final tmp = wall[i];
      wall[i] = wall[j];
      wall[j] = tmp;
    }
    wallCursor = 0;

    players = [
      for (var s = 0; s < 4; s++)
        TrainerPlayer(
          seat: s,
          name: defaultNames[s],
          isHuman: s == 0,
          closedTiles: [],
        ),
    ];

    for (var r = 0; r < 13; r++) {
      for (var s = 0; s < 4; s++) {
        players[s].closedTiles.add(wall[wallCursor++]);
      }
    }

    currentSeat = 0;
    turnNumber = 1;
    lastDrawnTile = null;
    lastDrawWasKong = false;
    lastDiscardedTile = null;
    lastDiscardSeat = null;
    waitingForHumanDiscard = false;
    canHumanSelfDraw = false;
    humanSelfDrawScore = null;
    pendingClaim = null;
    outcome = null;
    _settledCurrentHand = false;
    lastHandDelta = null;
    milestones.clear();
    snapshots.clear();
    overrideNotes.clear();

    // 開局自動亮花與補花（如有花牌）
    final openingFlowerNotes = <String>[];
    int? openingLastFlowerSeat;
    int? openingLastFlowerTile;
    if (useFlowers) {
      for (final p in players) {
        while (p.closedTiles.any(MahjongTile.isFlower) &&
            wallCursor < wall.length) {
          final found = p.closedTiles.where(MahjongTile.isFlower).toList();
          for (final f in found) {
            p.closedTiles.remove(f);
            p.flowers.add(f);
            openingLastFlowerSeat = p.seat;
            openingLastFlowerTile = f;
            if (wallCursor < wall.length) {
              p.closedTiles.add(wall[wallCursor++]);
            }
          }
        }
        p.flowers.sort();
        if (p.flowers.isNotEmpty) {
          openingFlowerNotes.add(
            '${p.name}（${p.flowers.map(MahjongTile.nameOf).join('')}）',
          );
        }
      }
    }
    for (final p in players) {
      p.closedTiles.sort();
    }

    final flowerSuffix = openingFlowerNotes.isEmpty
        ? ''
        : ' · 開局補花：${openingFlowerNotes.join('、')}';
    _recordSnapshot(
      actorSeat: 0,
      summary: '開局派牌（種子 $seedLabel）$flowerSuffix',
    );

    if (useFlowers &&
        openingLastFlowerSeat != null &&
        _checkFlowerWin(
          actorSeat: openingLastFlowerSeat,
          lastFlowerTile: openingLastFlowerTile,
        )) {
      return;
    }

    _drawForCurrentSeat();
  }

  void setMinFaan(int faan) {
    updateRules(minFaan: faan);
  }

  /// 更新規則設定（起糊番數／門清／花牌）並即時套用於新局。
  void updateRules({
    int? minFaan,
    bool? countMenQing,
    bool? useFlowers,
  }) {
    final nextMin = minFaan ?? this.minFaan;
    final nextMenQing = countMenQing ?? this.countMenQing;
    final nextFlowers = useFlowers ?? this.useFlowers;
    if (nextMin == this.minFaan &&
        nextMenQing == this.countMenQing &&
        nextFlowers == this.useFlowers) {
      return;
    }
    this.minFaan = nextMin;
    this.countMenQing = nextMenQing;
    this.useFlowers = nextFlowers;
    if (enablePersistence) {
      saveRulePrefs(
        minFaan: this.minFaan,
        countMenQing: this.countMenQing,
        useFlowers: this.useFlowers,
      ).ignore();
    }
    startNewHand();
  }

  /// 檢查正常港麻花糊（八仙過海 8 番／七搶一 8 番）；如觸發即時食糊完局並回傳 true。
  bool _checkFlowerWin({
    required int actorSeat,
    int? lastFlowerTile,
  }) {
    if (!useFlowers || isFinished) return false;
    final actor = players[actorSeat];
    final triggerTile = lastFlowerTile ??
        (actor.flowers.isNotEmpty ? actor.flowers.last : MahjongTile.firstFlower);

    // 1. 八仙過海：自家集齊全部 8 隻花 -> 即時自摸 8 番
    if (actor.flowers.length >= 8) {
      const score = HkHandScore(faan: 8, yakuNames: ['花糊（八仙過海）']);
      _settleOutcome(HandOutcome(
        isDraw: false,
        winnerSeat: actorSeat,
        winTile: triggerTile,
        selfDraw: true,
        score: score,
      ));
      waitingForHumanDiscard = false;
      canHumanSelfDraw = false;
      pendingClaim = null;
      statusMessage = '${actor.name} 儲齊八隻花，花糊（八仙過海 8 番）！';
      _recordSnapshot(
        actorSeat: actorSeat,
        summary: '${actor.name} 花糊（八仙過海 8 番）',
        reason: '集齊春夏秋冬梅蘭菊竹共 8 隻花',
      );
      _persistAsync();
      notifyListeners();
      return true;
    }

    // 2. 七搶一：某家已有 7 隻花，另一家拎到第 8 隻花 -> 7 隻花嗰家搶走食花糊 8 番
    TrainerPlayer? sevenPlayer;
    TrainerPlayer? onePlayer;
    for (final p in players) {
      if (p.flowers.length == 7) sevenPlayer = p;
      if (p.flowers.length == 1) onePlayer = p;
    }
    if (sevenPlayer != null && onePlayer != null) {
      final robbedTile = onePlayer.flowers.first;
      const score = HkHandScore(faan: 8, yakuNames: ['花糊（七搶一）']);
      _settleOutcome(HandOutcome(
        isDraw: false,
        winnerSeat: sevenPlayer.seat,
        loserSeat: onePlayer.seat,
        winTile: robbedTile,
        selfDraw: false,
        score: score,
      ));
      waitingForHumanDiscard = false;
      canHumanSelfDraw = false;
      pendingClaim = null;
      statusMessage =
          '${sevenPlayer.name} 七搶一！搶走 ${onePlayer.name} 嘅 ${MahjongTile.nameOf(robbedTile)}，花糊（8 番）！';
      _recordSnapshot(
        actorSeat: sevenPlayer.seat,
        summary:
            '${sevenPlayer.name} 花糊（七搶一，搶走 ${onePlayer.name} ${MahjongTile.nameOf(robbedTile)}，8 番）',
        reason: '集齊 7 隻花並搶走最後第 8 隻花',
      );
      _persistAsync();
      notifyListeners();
      return true;
    }
    return false;
  }

  /// 統計場上所有公開可見牌（4 家牌河 + 4 家明副露），可選擇加入指定觀察者嘅暗牌與暗槓。
  List<int> visibleCountsFor({int? observerSeat}) {
    final counts = List<int>.filled(MahjongTile.totalKinds, 0);
    for (final p in players) {
      for (final t in p.discards) {
        if (!MahjongTile.isFlower(t)) counts[t]++;
      }
      for (final m in p.melds) {
        if (m.isConcealed && observerSeat != null && p.seat != observerSeat) {
          continue;
        }
        for (final t in m.tiles) {
          if (!MahjongTile.isFlower(t)) counts[t]++;
        }
      }
    }
    if (observerSeat != null) {
      for (final t in players[observerSeat].closedTiles) {
        if (!MahjongTile.isFlower(t)) counts[t]++;
      }
    }
    return counts;
  }

  /// 取得指定對手嘅「公開資訊讀牌分析」（只用牌河 + 明副露 + 玩家自己手牌，絕唔偷睇對手暗牌）。
  OpponentReadingAnalysis publicReadingOf(int seat) {
    final p = players[seat];
    return DiscardReader.analyzeOpponent(
      seat: seat,
      playerName: p.name,
      discards: p.discards,
      melds: [for (final m in p.melds) if (!m.isConcealed) m],
      visibleCounts: visibleCountsFor(observerSeat: 0),
    );
  }

  /// 助手模式：純依公開牌河、副露與自家手牌，畀初學者判斷對手範圍與當前最佳決策。
  HumanAssistantHint? getHumanAssistantHint() {
    if (isFinished) return null;
    final readings = [for (var s = 1; s <= 3; s++) publicReadingOf(s)];
    final rangeParts = <String>[];
    String? danger;
    for (final r in readings) {
      if (!r.suspectedStyle.contains('未明顯') && !r.suspectedStyle.contains('平均')) {
        rangeParts.add('${r.playerName}：${r.suspectedStyle}');
        if (danger == null && r.clues.isNotEmpty) {
          danger = '${r.playerName}${r.suspectedStyle}（${r.clues.first}）';
        }
      }
    }
    final rangeGuidance = rangeParts.isEmpty
        ? '三家牌河暫未出現明顯染手或對對糊信號，可先專注整理自己最大面子與搭子效率。'
        : rangeParts.join('；');

    if (canHumanSelfDraw && humanSelfDrawScore != null) {
      return HumanAssistantHint(
        recommendedLabel: '建議自摸（${humanSelfDrawScore!.faan} 番）',
        planSummary: humanSelfDrawScore!.yakuNames.join('＋'),
        rangeGuidance: rangeGuidance,
        bestMoveReason: '已達起糊番數且即時食糊，直接自摸鎖定勝局。',
        dangerWarning: danger,
      );
    }

    final claim = pendingClaim;
    if (claim != null) {
      final tName = MahjongTile.nameOf(claim.discardedTile);
      if (claim.canRon && claim.ronScore != null) {
        return HumanAssistantHint(
          recommendedLabel: '建議食糊 $tName（${claim.ronScore!.faan} 番）',
          planSummary: claim.ronScore!.yakuNames.join('＋'),
          rangeGuidance: rangeGuidance,
          bestMoveReason: '已達起糊番數，直接食糊收下牌局。',
          dangerWarning: danger,
        );
      }
      final ctx = _tableContextFor(0);
      if (claim.canKong &&
          BotAi.shouldExposedKong(
            closedTiles: human.closedTiles,
            melds: human.melds,
            discardedTile: claim.discardedTile,
            seatWind: 0,
            tableContext: ctx,
          )) {
        return HumanAssistantHint(
          recommendedLabel: '建議明槓 $tName',
          planSummary: '明槓補牌加快進張',
          rangeGuidance: rangeGuidance,
          bestMoveReason: '符合現有做牌方向，明槓可多摸一張補牌並維持牌勢。',
          dangerWarning: danger,
        );
      }
      if (claim.canPong &&
          BotAi.shouldPong(
            closedTiles: human.closedTiles,
            melds: human.melds,
            discardedTile: claim.discardedTile,
            seatWind: 0,
            tableContext: ctx,
          )) {
        return HumanAssistantHint(
          recommendedLabel: '建議碰 $tName',
          planSummary: '碰牌提速／鎖定目標花色',
          rangeGuidance: rangeGuidance,
          bestMoveReason: '此牌符合你目前做牌方向，碰牌可顯著縮短聽牌巡數。',
          dangerWarning: danger,
        );
      }
      if (claim.chowCombos.isNotEmpty) {
        final bestChow = BotAi.chooseChow(
          closedTiles: human.closedTiles,
          melds: human.melds,
          discardedTile: claim.discardedTile,
          seatWind: 0,
          tableContext: ctx,
        );
        if (bestChow != null) {
          final cText = bestChow.map(MahjongTile.nameOf).join('+');
          return HumanAssistantHint(
            recommendedLabel: '建議上 $tName（用 $cText）',
            planSummary: '上牌推進主花色順子',
            rangeGuidance: rangeGuidance,
            bestMoveReason: '可配合手牌湊出目標花色順子，推進叫糊進度。',
            dangerWarning: danger,
          );
        }
      }
      return HumanAssistantHint(
        recommendedLabel: '建議按「過」',
        planSummary: '保留門清／避免破壞主花色結構',
        rangeGuidance: rangeGuidance,
        bestMoveReason: '呢張副露會限制番數或破壞主花色／門清，先過牌等更佳進張。',
        dangerWarning: danger,
      );
    }

    if (!waitingForHumanDiscard) return null;

    final decision = BotAi.chooseDiscard(
      closedTiles: human.closedTiles,
      melds: human.melds,
      visibleCounts: visibleCountsFor(observerSeat: 0),
      seatWind: 0,
      minFaan: minFaan,
      countMenQing: countMenQing,
      useFlowers: useFlowers,
      flowers: human.flowers,
      previousWaits: human.lastWaits,
      previousLiveOuts: human.lastLiveOuts,
      drawnTile: lastDrawnTile,
      tableContext: _tableContextFor(0),
    );
    final tName = MahjongTile.nameOf(decision.discardTile);
    final planNote = decision.plan.tableNote != null
        ? '${decision.plan.description}（${decision.plan.tableNote}）'
        : decision.plan.description;
    return HumanAssistantHint(
      recommendedTile: decision.discardTile,
      recommendedLabel: '建議打 $tName',
      planSummary: '方向：$planNote',
      rangeGuidance: rangeGuidance,
      bestMoveReason: '${decision.reason}（${decision.principle}）',
      dangerWarning: danger,
    );
  }

  /// 記錄玩家唔跟助手建議（或自行註記）嘅判斷理由，並寫入存檔與 AI 匯出文字。
  void recordHumanOverrideNote({
    int? recommendedTile,
    required String recommendedAction,
    required String recommendedReason,
    required String chosenAction,
    required String userReason,
  }) {
    final trimmed = userReason.trim();
    if (trimmed.isEmpty) return;
    overrideNotes.add(
      HumanOverrideNote(
        turnNumber: turnNumber,
        recommendedTile: recommendedTile,
        recommendedAction: recommendedAction,
        recommendedReason: recommendedReason,
        chosenAction: chosenAction,
        userReason: trimmed,
        handSnapshot: List<int>.from(human.closedTiles),
      ),
    );
    _persistAsync();
    notifyListeners();
  }

  /// 取得玩家自己目前嘅叫糊列表（13-3k 張狀態）。
  List<WaitInfo> humanCurrentWaits() {
    if (human.closedTiles.length % 3 != 1) return const [];
    return HandEvaluator.findWaits(
      closedTiles: human.closedTiles,
      melds: human.melds,
      seatWind: 0,
      minFaan: minFaan,
      countMenQing: countMenQing,
      useFlowers: useFlowers,
      flowers: human.flowers,
    );
  }

  void _drawForCurrentSeat({bool isKongDraw = false}) {
    if (_disposed || isFinished) return;
    final player = players[currentSeat];
    final drawnFlowers = <int>[];
    late int tile;

    while (true) {
      if (wallCursor >= wall.length) {
        _settleOutcome(const HandOutcome(isDraw: true));
        statusMessage = '牌牆摸完，本局流局！撳「復盤分析」睇晒四家手牌同叫糊時間軸。';
        _recordSnapshot(actorSeat: currentSeat, summary: '牌牆摸完，流局');
        _persistAsync();
        notifyListeners();
        return;
      }
      final next = wall[wallCursor++];
      if (useFlowers && MahjongTile.isFlower(next)) {
        player.flowers.add(next);
        player.flowers.sort();
        drawnFlowers.add(next);
        _recordSnapshot(
          actorSeat: currentSeat,
          summary: '${player.name} 摸花 ${MahjongTile.nameOf(next)} 並補牌',
        );
        if (_checkFlowerWin(actorSeat: currentSeat, lastFlowerTile: next)) {
          return;
        }
        continue;
      }
      tile = next;
      break;
    }

    player.closedTiles.add(tile);
    lastDrawnTile = tile;
    lastDrawWasKong = isKongDraw;

    if (player.isHuman) {
      canHumanSelfDraw = false;
      humanSelfDrawScore = null;
      final counts = MahjongTile.toCounts(player.closedTiles);
      if (HandEvaluator.isWinningHand(counts, player.melds.length)) {
        final score = HandEvaluator.evaluateHkFaan(
          closedCounts: counts,
          melds: player.melds,
          winTile: tile,
          selfDraw: true,
          seatWind: 0,
          kongDraw: isKongDraw,
          countMenQing: countMenQing,
          useFlowers: useFlowers,
          flowers: player.flowers,
        );
        if (score.faan >= minFaan) {
          canHumanSelfDraw = true;
          humanSelfDrawScore = score;
        }
      }
      waitingForHumanDiscard = true;
      final flowerPrefix = drawnFlowers.isEmpty
          ? ''
          : '補花（${drawnFlowers.map(MahjongTile.nameOf).join('')}）後';
      final drawVerb = isKongDraw ? '槓後補牌摸到' : '摸到';
      statusMessage = canHumanSelfDraw
          ? '你$flowerPrefix$drawVerb ${MahjongTile.nameOf(tile)}，可以${isKongDraw ? '槓上開花' : '自摸'}（${humanSelfDrawScore!.faan} 番）！'
          : '第 $turnNumber 巡：你$flowerPrefix$drawVerb ${MahjongTile.nameOf(tile)}，請揀一張牌打出。';
      _persistAsync();
      notifyListeners();
      return;
    }

    statusMessage = '${player.name} 思考中…';
    notifyListeners();
    _scheduleBotTurn(player, drawnTile: tile, kongDraw: isKongDraw);
  }

  Future<void> _scheduleBotTurn(
    TrainerPlayer bot, {
    int? drawnTile,
    bool kongDraw = false,
  }) async {
    if (_disposed || isFinished) return;
    final gen = ++_turnGen;
    if (botStepDelay > Duration.zero) {
      await Future<void>.delayed(botStepDelay);
    }
    if (_disposed || isFinished || gen != _turnGen) return;

    // 1. 檢查機械人自摸（含槓上開花）
    if (drawnTile != null) {
      final counts = MahjongTile.toCounts(bot.closedTiles);
      if (HandEvaluator.isWinningHand(counts, bot.melds.length)) {
        final score = HandEvaluator.evaluateHkFaan(
          closedCounts: counts,
          melds: bot.melds,
          winTile: drawnTile,
          selfDraw: true,
          seatWind: bot.seat,
          kongDraw: kongDraw,
          countMenQing: countMenQing,
          useFlowers: useFlowers,
          flowers: bot.flowers,
        );
        if (score.faan >= minFaan) {
          _settleOutcome(HandOutcome(
            isDraw: false,
            winnerSeat: bot.seat,
            winTile: drawnTile,
            selfDraw: true,
            score: score,
          ));
          statusMessage =
              '${bot.name} ${kongDraw ? '槓上開花' : '自摸'} ${MahjongTile.nameOf(drawnTile)}（${score.yakuNames.join('＋')} ${score.faan} 番）！';
          _recordSnapshot(
            actorSeat: bot.seat,
            summary:
                '${bot.name} ${kongDraw ? '槓上開花' : '自摸'} ${MahjongTile.nameOf(drawnTile)}（${score.faan} 番）',
            reason: score.yakuNames.join('＋'),
          );
          _persistAsync();
          notifyListeners();
          return;
        }
      }
    }

    final tableCtx = _tableContextFor(bot.seat);

    // 2. 檢查機械人暗槓／加槓（需牌牆仲有補牌）
    if (drawnTile != null && wallRemaining > 0) {
      final concealedKongTile = BotAi.chooseConcealedKong(
        closedTiles: bot.closedTiles,
        melds: bot.melds,
        seatWind: bot.seat,
        tableContext: tableCtx,
      );
      if (concealedKongTile != null) {
        for (var k = 0; k < 4; k++) {
          bot.closedTiles.remove(concealedKongTile);
        }
        bot.closedTiles.sort();
        bot.melds.add(Meld(
          type: MeldType.concealedKong,
          tiles: [
            concealedKongTile,
            concealedKongTile,
            concealedKongTile,
            concealedKongTile,
          ],
        ));
        statusMessage = '${bot.name} 暗槓並補牌！';
        _recordSnapshot(
          actorSeat: bot.seat,
          summary: '${bot.name} 暗槓 ${MahjongTile.nameOf(concealedKongTile)}',
          reason: '保留門前清並補摸一張牌',
        );
        _persistAsync();
        notifyListeners();
        _drawForCurrentSeat(isKongDraw: true);
        return;
      }

      final addKongTile = BotAi.chooseAddKong(
        closedTiles: bot.closedTiles,
        melds: bot.melds,
        seatWind: bot.seat,
      );
      if (addKongTile != null) {
        bot.closedTiles.remove(addKongTile);
        bot.closedTiles.sort();
        final idx = bot.melds.indexWhere(
          (m) => m.type == MeldType.pong && m.tiles.first == addKongTile,
        );
        if (idx >= 0) {
          final old = bot.melds[idx];
          bot.melds[idx] = Meld(
            type: MeldType.kong,
            tiles: [addKongTile, addKongTile, addKongTile, addKongTile],
            fromSeat: old.fromSeat,
          );
          statusMessage = '${bot.name} 加槓 ${MahjongTile.nameOf(addKongTile)} 並補牌！';
          _recordSnapshot(
            actorSeat: bot.seat,
            summary: '${bot.name} 加槓 ${MahjongTile.nameOf(addKongTile)}',
          );
          _persistAsync();
          notifyListeners();
          _drawForCurrentSeat(isKongDraw: true);
          return;
        }
      }
    }

    // 3. 機械人揀牌打出（帶全場牌河讀牌資訊）
    final decision = BotAi.chooseDiscard(
      closedTiles: bot.closedTiles,
      melds: bot.melds,
      visibleCounts: visibleCountsFor(observerSeat: bot.seat),
      seatWind: bot.seat,
      minFaan: minFaan,
      countMenQing: countMenQing,
      useFlowers: useFlowers,
      flowers: bot.flowers,
      previousWaits: bot.lastWaits,
      previousLiveOuts: bot.lastLiveOuts,
      drawnTile: drawnTile,
      tableContext: tableCtx,
    );
    bot.lastPlan = decision.plan;
    _executeDiscard(
      bot,
      decision.discardTile,
      drawnTile: drawnTile,
      decision: decision,
    );
  }

  /// 玩家宣告自摸。
  void declareSelfDraw() {
    if (!canHumanSelfDraw || humanSelfDrawScore == null || isFinished) return;
    final winTile = lastDrawnTile ?? human.closedTiles.last;
    _settleOutcome(HandOutcome(
      isDraw: false,
      winnerSeat: 0,
      winTile: winTile,
      selfDraw: true,
      score: humanSelfDrawScore,
    ));
    waitingForHumanDiscard = false;
    canHumanSelfDraw = false;
    statusMessage =
        '你${lastDrawWasKong ? '槓上開花' : '自摸'} ${MahjongTile.nameOf(winTile)}（${humanSelfDrawScore!.yakuNames.join('＋')} ${humanSelfDrawScore!.faan} 番）！';
    _recordSnapshot(
      actorSeat: 0,
      summary:
          '你${lastDrawWasKong ? '槓上開花' : '自摸'} ${MahjongTile.nameOf(winTile)}（${humanSelfDrawScore!.faan} 番）',
    );
    _persistAsync();
    notifyListeners();
  }

  /// 玩家自己回合宣告「暗槓」（手持 4 張，保留門前清並補摸一張）。
  void declareHumanConcealedKong(int tile) {
    if (!waitingForHumanDiscard || isFinished || wallRemaining <= 0) return;
    final counts = MahjongTile.toCounts(human.closedTiles);
    if (counts[tile] < 4) return;
    waitingForHumanDiscard = false;
    canHumanSelfDraw = false;
    humanSelfDrawScore = null;
    for (var i = 0; i < 4; i++) {
      human.closedTiles.remove(tile);
    }
    human.closedTiles.sort();
    human.melds.add(Meld(
      type: MeldType.concealedKong,
      tiles: [tile, tile, tile, tile],
    ));
    statusMessage = '你暗槓 ${MahjongTile.nameOf(tile)}，正在補牌…';
    _recordSnapshot(
      actorSeat: 0,
      summary: '你暗槓 ${MahjongTile.nameOf(tile)}',
    );
    _persistAsync();
    _drawForCurrentSeat(isKongDraw: true);
  }

  /// 玩家自己回合宣告「加槓」（把手中第 4 張加到已有碰牌並補摸一張）。
  void declareHumanAddKong(int tile) {
    if (!waitingForHumanDiscard || isFinished || wallRemaining <= 0) return;
    final idx = human.melds.indexWhere(
      (m) => m.type == MeldType.pong && m.tiles.first == tile,
    );
    if (idx < 0 || !human.closedTiles.contains(tile)) return;
    waitingForHumanDiscard = false;
    canHumanSelfDraw = false;
    humanSelfDrawScore = null;
    human.closedTiles.remove(tile);
    human.closedTiles.sort();
    final old = human.melds[idx];
    human.melds[idx] = Meld(
      type: MeldType.kong,
      tiles: [tile, tile, tile, tile],
      fromSeat: old.fromSeat,
    );
    statusMessage = '你加槓 ${MahjongTile.nameOf(tile)}，正在補牌…';
    _recordSnapshot(
      actorSeat: 0,
      summary: '你加槓 ${MahjongTile.nameOf(tile)}',
    );
    _persistAsync();
    _drawForCurrentSeat(isKongDraw: true);
  }

  /// 玩家打出一張牌。
  void discardHumanTile(int tile) {
    if (!waitingForHumanDiscard || isFinished) return;
    if (!human.closedTiles.contains(tile)) return;
    waitingForHumanDiscard = false;
    canHumanSelfDraw = false;
    humanSelfDrawScore = null;
    lastDrawWasKong = false;
    _executeDiscard(human, tile, drawnTile: lastDrawnTile);
  }

  void _executeDiscard(
    TrainerPlayer actor,
    int tile, {
    int? drawnTile,
    BotDecision? decision,
  }) {
    actor.closedTiles.remove(tile);
    actor.closedTiles.sort();
    actor.discards.add(tile);
    lastDiscardedTile = tile;
    lastDiscardSeat = actor.seat;

    final waitsAfter = decision != null
        ? decision.waitsAfter
        : HandEvaluator.findWaits(
            closedTiles: actor.closedTiles,
            melds: actor.melds,
            seatWind: actor.seat,
            minFaan: minFaan,
            countMenQing: countMenQing,
            useFlowers: useFlowers,
            flowers: actor.flowers,
          );
    final liveOutsAfter = decision != null
        ? decision.liveOutsAfter
        : HandEvaluator.countLiveOuts(
            waitsAfter,
            visibleCountsFor(observerSeat: actor.seat),
          );

    if (waitsAfter.isNotEmpty) {
      final prevSet = {for (final w in actor.lastWaits) w.tile};
      final nextSet = {for (final w in waitsAfter) w.tile};
      final isFirst = actor.lastWaits.isEmpty;
      final switched = !isFirst &&
          (prevSet.length != nextSet.length || !prevSet.containsAll(nextSet));

      if (isFirst || switched) {
        final waitText = waitsAfter
            .map((w) => '${MahjongTile.nameOf(w.tile)}（${w.shape.label}）')
            .join('、');
        final reason = decision?.reason ??
            (isFirst
                ? '打走 ${MahjongTile.nameOf(tile)} 開始叫糊，聽 $waitText（共 $liveOutsAfter 飛）。'
                : '摸入 ${drawnTile != null ? MahjongTile.nameOf(drawnTile) : ''} 後轉張，打走 ${MahjongTile.nameOf(tile)} 改聽 $waitText（共 $liveOutsAfter 飛）。');
        final principle = decision?.principle ??
            (liveOutsAfter > actor.lastLiveOuts
                ? '多飛優先：剩餘飛數增加 ${liveOutsAfter - actor.lastLiveOuts} 飛。'
                : '依牌河生熟張與聽牌形狀調整叫糊。');
        milestones.add(TenpaiMilestone(
          turnNumber: turnNumber,
          seat: actor.seat,
          playerName: actor.name,
          isFirstTenpai: isFirst,
          discardedTile: tile,
          drawnTile: drawnTile,
          previousWaits: List<WaitInfo>.from(actor.lastWaits),
          previousLiveOuts: actor.lastLiveOuts,
          newWaits: List<WaitInfo>.from(waitsAfter),
          newLiveOuts: liveOutsAfter,
          planLabel: decision?.plan.description ?? '自選打法',
          reason: reason,
          principle: principle,
          closedSnapshot: List<int>.from(actor.closedTiles),
        ));
      }
      actor.lastWaits = waitsAfter;
      actor.lastLiveOuts = liveOutsAfter;
    } else {
      actor.lastWaits = const [];
      actor.lastLiveOuts = 0;
    }

    _recordSnapshot(
      actorSeat: actor.seat,
      summary: '${actor.name} 打出 ${MahjongTile.nameOf(tile)}',
      reason: decision?.reason,
    );
    _persistAsync();

    _resolveClaimsAfterDiscard(fromSeat: actor.seat, tile: tile);
  }

  void _resolveClaimsAfterDiscard({
    required int fromSeat,
    required int tile,
  }) {
    HkHandScore? humanRonScore;
    if (fromSeat != 0) {
      final counts = MahjongTile.toCounts([...human.closedTiles, tile]);
      if (HandEvaluator.isWinningHand(counts, human.melds.length)) {
        final s = HandEvaluator.evaluateHkFaan(
          closedCounts: counts,
          melds: human.melds,
          winTile: tile,
          selfDraw: false,
          seatWind: 0,
          countMenQing: countMenQing,
          useFlowers: useFlowers,
          flowers: human.flowers,
        );
        if (s.faan >= minFaan) humanRonScore = s;
      }
    }

    var humanCanPong = false;
    var humanCanKong = false;
    var humanChows = const <List<int>>[];
    if (fromSeat != 0) {
      final hCounts = MahjongTile.toCounts(human.closedTiles);
      humanCanPong = hCounts[tile] >= 2;
      humanCanKong = hCounts[tile] >= 3 && wallRemaining > 0;
      if ((fromSeat + 1) % 4 == 0) {
        humanChows = BotAi.possibleChows(hCounts, tile);
      }
    }

    if (humanRonScore != null ||
        humanCanKong ||
        humanCanPong ||
        humanChows.isNotEmpty) {
      pendingClaim = PendingHumanClaim(
        discardedTile: tile,
        fromSeat: fromSeat,
        canRon: humanRonScore != null,
        ronScore: humanRonScore,
        canPong: humanCanPong,
        canKong: humanCanKong,
        chowCombos: humanChows,
      );
      statusMessage =
          '${players[fromSeat].name} 打出 ${MahjongTile.nameOf(tile)}，你要唔要行動？';
      _persistAsync();
      notifyListeners();
      return;
    }

    _resolveBotClaimsOrAdvance(fromSeat: fromSeat, tile: tile);
  }

  /// 玩家選擇「食糊」。
  void claimHumanRon() {
    final claim = pendingClaim;
    if (claim == null || !claim.canRon || claim.ronScore == null) return;
    pendingClaim = null;
    human.closedTiles.add(claim.discardedTile);
    human.closedTiles.sort();
    _settleOutcome(HandOutcome(
      isDraw: false,
      winnerSeat: 0,
      loserSeat: claim.fromSeat,
      winTile: claim.discardedTile,
      selfDraw: false,
      score: claim.ronScore,
    ));
    statusMessage =
        '你食糊！${players[claim.fromSeat].name} 出銃 ${MahjongTile.nameOf(claim.discardedTile)}（${claim.ronScore!.yakuNames.join('＋')} ${claim.ronScore!.faan} 番）！';
    _recordSnapshot(
      actorSeat: 0,
      summary:
          '你食糊 ${MahjongTile.nameOf(claim.discardedTile)}（${players[claim.fromSeat].name} 出銃，${claim.ronScore!.faan} 番）',
    );
    _persistAsync();
    notifyListeners();
  }

  /// 玩家選擇「明槓」（手持 3 張搶對手棄牌，並補摸一張）。
  void claimHumanExposedKong() {
    final claim = pendingClaim;
    if (claim == null || !claim.canKong || wallRemaining <= 0) return;
    pendingClaim = null;
    final tile = claim.discardedTile;
    players[claim.fromSeat].discards.removeLast();
    for (var i = 0; i < 3; i++) {
      human.closedTiles.remove(tile);
    }
    human.closedTiles.sort();
    human.melds.add(Meld(
      type: MeldType.kong,
      tiles: [tile, tile, tile, tile],
      fromSeat: claim.fromSeat,
    ));
    currentSeat = 0;
    lastDrawnTile = null;
    statusMessage = '你明槓 ${MahjongTile.nameOf(tile)}，正在補牌…';
    _recordSnapshot(
      actorSeat: 0,
      summary: '你明槓 ${MahjongTile.nameOf(tile)}',
    );
    _persistAsync();
    _drawForCurrentSeat(isKongDraw: true);
  }

  /// 玩家選擇「碰」。
  void claimHumanPong() {
    final claim = pendingClaim;
    if (claim == null || !claim.canPong) return;
    pendingClaim = null;
    final tile = claim.discardedTile;
    players[claim.fromSeat].discards.removeLast();
    human.closedTiles.remove(tile);
    human.closedTiles.remove(tile);
    human.melds.add(Meld(
      type: MeldType.pong,
      tiles: [tile, tile, tile],
      fromSeat: claim.fromSeat,
    ));
    currentSeat = 0;
    lastDrawnTile = null;
    lastDrawWasKong = false;
    waitingForHumanDiscard = true;
    statusMessage = '你碰咗 ${MahjongTile.nameOf(tile)}，請揀一張牌打出。';
    _recordSnapshot(
      actorSeat: 0,
      summary: '你碰 ${MahjongTile.nameOf(tile)}',
    );
    _persistAsync();
    notifyListeners();
  }

  /// 玩家選擇「上」（傳入選用嘅兩張暗牌）。
  void claimHumanChow(List<int> combo) {
    final claim = pendingClaim;
    if (claim == null || combo.length != 2) return;
    pendingClaim = null;
    final tile = claim.discardedTile;
    players[claim.fromSeat].discards.removeLast();
    human.closedTiles.remove(combo[0]);
    human.closedTiles.remove(combo[1]);
    final meldTiles = [combo[0], combo[1], tile]..sort();
    human.melds.add(Meld(
      type: MeldType.chow,
      tiles: meldTiles,
      fromSeat: claim.fromSeat,
    ));
    currentSeat = 0;
    lastDrawnTile = null;
    lastDrawWasKong = false;
    waitingForHumanDiscard = true;
    statusMessage =
        '你上咗 ${meldTiles.map(MahjongTile.nameOf).join('')}，請揀一張牌打出。';
    _recordSnapshot(
      actorSeat: 0,
      summary: '你上 ${meldTiles.map(MahjongTile.nameOf).join('')}',
    );
    _persistAsync();
    notifyListeners();
  }

  /// 玩家選擇「過」。
  void passHumanClaim() {
    final claim = pendingClaim;
    if (claim == null) return;
    pendingClaim = null;
    _resolveBotClaimsOrAdvance(
      fromSeat: claim.fromSeat,
      tile: claim.discardedTile,
    );
  }

  void _resolveBotClaimsOrAdvance({
    required int fromSeat,
    required int tile,
  }) {
    // 1. 檢查機械人食糊
    for (var offset = 1; offset <= 3; offset++) {
      final s = (fromSeat + offset) % 4;
      if (s == 0) continue;
      final bot = players[s];
      final counts = MahjongTile.toCounts([...bot.closedTiles, tile]);
      if (HandEvaluator.isWinningHand(counts, bot.melds.length)) {
        final score = HandEvaluator.evaluateHkFaan(
          closedCounts: counts,
          melds: bot.melds,
          winTile: tile,
          selfDraw: false,
          seatWind: s,
          countMenQing: countMenQing,
          useFlowers: useFlowers,
          flowers: bot.flowers,
        );
        if (score.faan >= minFaan) {
          bot.closedTiles.add(tile);
          bot.closedTiles.sort();
          _settleOutcome(HandOutcome(
            isDraw: false,
            winnerSeat: s,
            loserSeat: fromSeat,
            winTile: tile,
            selfDraw: false,
            score: score,
          ));
          statusMessage =
              '${bot.name} 食糊！${players[fromSeat].name} 出銃 ${MahjongTile.nameOf(tile)}（${score.yakuNames.join('＋')} ${score.faan} 番）！';
          _recordSnapshot(
            actorSeat: s,
            summary:
                '${bot.name} 食糊 ${MahjongTile.nameOf(tile)}（${players[fromSeat].name} 出銃，${score.faan} 番）',
            reason: score.yakuNames.join('＋'),
          );
          _persistAsync();
          notifyListeners();
          return;
        }
      }
    }

    // 2. 檢查機械人明槓
    if (wallRemaining > 0) {
      for (var offset = 1; offset <= 3; offset++) {
        final s = (fromSeat + offset) % 4;
        if (s == 0) continue;
        final bot = players[s];
        if (BotAi.shouldExposedKong(
          closedTiles: bot.closedTiles,
          melds: bot.melds,
          discardedTile: tile,
          seatWind: s,
          tableContext: _tableContextFor(s),
        )) {
          players[fromSeat].discards.removeLast();
          for (var k = 0; k < 3; k++) {
            bot.closedTiles.remove(tile);
          }
          bot.melds.add(Meld(
            type: MeldType.kong,
            tiles: [tile, tile, tile, tile],
            fromSeat: fromSeat,
          ));
          currentSeat = s;
          statusMessage = '${bot.name} 明槓 ${MahjongTile.nameOf(tile)} 並補牌！';
          _recordSnapshot(
            actorSeat: s,
            summary: '${bot.name} 明槓 ${MahjongTile.nameOf(tile)}',
          );
          _persistAsync();
          notifyListeners();
          _drawForCurrentSeat(isKongDraw: true);
          return;
        }
      }
    }

    // 3. 檢查機械人碰牌
    for (var offset = 1; offset <= 3; offset++) {
      final s = (fromSeat + offset) % 4;
      if (s == 0) continue;
      final bot = players[s];
      if (BotAi.shouldPong(
        closedTiles: bot.closedTiles,
        melds: bot.melds,
        discardedTile: tile,
        seatWind: s,
        tableContext: _tableContextFor(s),
      )) {
        players[fromSeat].discards.removeLast();
        bot.closedTiles.remove(tile);
        bot.closedTiles.remove(tile);
        bot.melds.add(Meld(
          type: MeldType.pong,
          tiles: [tile, tile, tile],
          fromSeat: fromSeat,
        ));
        currentSeat = s;
        statusMessage = '${bot.name} 碰 ${MahjongTile.nameOf(tile)}！';
        _recordSnapshot(
          actorSeat: s,
          summary: '${bot.name} 碰 ${MahjongTile.nameOf(tile)}',
        );
        _persistAsync();
        notifyListeners();
        _scheduleBotTurn(bot);
        return;
      }
    }

    // 4. 檢查下家機械人上牌
    final nextSeat = (fromSeat + 1) % 4;
    if (nextSeat != 0) {
      final bot = players[nextSeat];
      final combo = BotAi.chooseChow(
        closedTiles: bot.closedTiles,
        melds: bot.melds,
        discardedTile: tile,
        seatWind: nextSeat,
        tableContext: _tableContextFor(nextSeat),
      );
      if (combo != null) {
        players[fromSeat].discards.removeLast();
        bot.closedTiles.remove(combo[0]);
        bot.closedTiles.remove(combo[1]);
        final meldTiles = [combo[0], combo[1], tile]..sort();
        bot.melds.add(Meld(
          type: MeldType.chow,
          tiles: meldTiles,
          fromSeat: fromSeat,
        ));
        currentSeat = nextSeat;
        statusMessage =
            '${bot.name} 上 ${meldTiles.map(MahjongTile.nameOf).join('')}！';
        _recordSnapshot(
          actorSeat: nextSeat,
          summary: '${bot.name} 上 ${meldTiles.map(MahjongTile.nameOf).join('')}',
        );
        _persistAsync();
        notifyListeners();
        _scheduleBotTurn(bot);
        return;
      }
    }

    // 5. 正常輪到下家摸牌
    currentSeat = nextSeat;
    if (currentSeat == 0) turnNumber++;
    _drawForCurrentSeat();
  }

  void _recordSnapshot({
    required int actorSeat,
    required String summary,
    String? reason,
  }) {
    snapshots.add(TurnSnapshot(
      stepIndex: snapshots.length,
      turnNumber: turnNumber,
      actorSeat: actorSeat,
      summary: summary,
      hands: [for (final p in players) List<int>.from(p.closedTiles)],
      melds: [for (final p in players) List<Meld>.from(p.melds)],
      discards: [for (final p in players) List<int>.from(p.discards)],
      wallRemaining: wallRemaining,
      reason: reason,
    ));
  }

  @override
  void dispose() {
    _disposed = true;
    _turnGen++;
    super.dispose();
  }
}
