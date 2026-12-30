import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'poker_bayesian.dart';
import 'poker_card.dart';
import 'poker_range_gto.dart';

class PokerSeatState {
  PokerSeatState({
    required this.seat,
    required this.name,
    required this.isHuman,
    required this.archetype,
    required this.position,
    required this.stack,
  });

  final int seat;
  final String name;
  final bool isHuman;
  final PokerArchetype archetype;
  PokerPosition position;
  int stack;
  int streetBet = 0;
  int totalCommitted = 0;
  bool folded = false;
  bool allIn = false;
  bool hasActedThisStreet = false;
  final List<int> holeCards = [];
  String lastActionLabel = '';

  bool get inHand => !folded;
  bool get canAct => !folded && !allIn && stack > 0;
}

class HeroDecisionAudit {
  const HeroDecisionAudit({
    required this.street,
    required this.pot,
    required this.toCall,
    required this.heroActionLabel,
    required this.gtoActionLabel,
    required this.verdict,
    required this.isAligned,
    required this.potOddsPercent,
    required this.mdfPercent,
    required this.heroEquityPercent,
    required this.explanation,
  });

  final PokerStreet street;
  final int pot;
  final int toCall;
  final String heroActionLabel;
  final String gtoActionLabel;
  final String verdict;
  final bool isAligned;
  final int potOddsPercent;
  final int mdfPercent;
  final int heroEquityPercent;
  final String explanation;

  Map<String, dynamic> toJson() => {
        'street': street.name,
        'pot': pot,
        'toCall': toCall,
        'heroActionLabel': heroActionLabel,
        'gtoActionLabel': gtoActionLabel,
        'verdict': verdict,
        'isAligned': isAligned,
        'potOddsPercent': potOddsPercent,
        'mdfPercent': mdfPercent,
        'heroEquityPercent': heroEquityPercent,
        'explanation': explanation,
      };
}

/// 玩家唔跟 GTO 助手建議（或主動記低思路）時記錄嘅判斷邏輯，會連同牌局匯出畀 AI 核對對錯。
class PokerOverrideNote {
  const PokerOverrideNote({
    required this.street,
    required this.pot,
    required this.toCall,
    required this.targetOpponent,
    required this.rangeSummary,
    required this.gtoRecommendation,
    required this.chosenAction,
    required this.userReason,
  });

  final PokerStreet street;
  final int pot;
  final int toCall;
  final String targetOpponent;
  final String rangeSummary;
  final String gtoRecommendation;
  final String chosenAction;
  final String userReason;
}

class HeroRangeGuessLog {
  const HeroRangeGuessLog({
    required this.street,
    required this.targetSeat,
    required this.targetName,
    required this.guess,
  });

  final PokerStreet street;
  final int targetSeat;
  final String targetName;
  final RangeReadGuess guess;
}

class PokerSavedRecord {
  const PokerSavedRecord({
    required this.sessionId,
    required this.seedLabel,
    required this.isHeadsUp,
    required this.heroPosition,
    required this.heroCardsLabel,
    required this.boardLabel,
    required this.summary,
    required this.gtoScorePercent,
    required this.savedAt,
    required this.promptText,
    this.heroWon = false,
    this.heroBetsOrRaises = 0,
    this.heroCalls = 0,
    this.heroFolds = 0,
    this.heroChecks = 0,
    this.rangeGuessTotal = 0,
    this.rangeGuessHits = 0,
    this.overrideCount = 0,
  });

  final String sessionId;
  final String seedLabel;
  final bool isHeadsUp;
  final String heroPosition;
  final String heroCardsLabel;
  final String boardLabel;
  final String summary;
  final int gtoScorePercent;
  final DateTime savedAt;
  final String promptText;
  final bool heroWon;
  final int heroBetsOrRaises;
  final int heroCalls;
  final int heroFolds;
  final int heroChecks;
  final int rangeGuessTotal;
  final int rangeGuessHits;
  final int overrideCount;

  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
        'seedLabel': seedLabel,
        'isHeadsUp': isHeadsUp,
        'heroPosition': heroPosition,
        'heroCardsLabel': heroCardsLabel,
        'boardLabel': boardLabel,
        'summary': summary,
        'gtoScorePercent': gtoScorePercent,
        'savedAt': savedAt.toIso8601String(),
        'promptText': promptText,
        'heroWon': heroWon,
        'heroBetsOrRaises': heroBetsOrRaises,
        'heroCalls': heroCalls,
        'heroFolds': heroFolds,
        'heroChecks': heroChecks,
        'rangeGuessTotal': rangeGuessTotal,
        'rangeGuessHits': rangeGuessHits,
        'overrideCount': overrideCount,
      };

  factory PokerSavedRecord.fromJson(Map<String, dynamic> json) {
    return PokerSavedRecord(
      sessionId: (json['sessionId'] as String?) ?? '',
      seedLabel: (json['seedLabel'] as String?) ?? '',
      isHeadsUp: json['isHeadsUp'] == true,
      heroPosition: (json['heroPosition'] as String?) ?? 'BTN',
      heroCardsLabel: (json['heroCardsLabel'] as String?) ?? '',
      boardLabel: (json['boardLabel'] as String?) ?? '',
      summary: (json['summary'] as String?) ?? '',
      gtoScorePercent: (json['gtoScorePercent'] as num?)?.toInt() ?? 100,
      savedAt: DateTime.tryParse((json['savedAt'] as String?) ?? '') ??
          DateTime.now(),
      promptText: (json['promptText'] as String?) ?? '',
      heroWon: json['heroWon'] == true,
      heroBetsOrRaises: (json['heroBetsOrRaises'] as num?)?.toInt() ?? 0,
      heroCalls: (json['heroCalls'] as num?)?.toInt() ?? 0,
      heroFolds: (json['heroFolds'] as num?)?.toInt() ?? 0,
      heroChecks: (json['heroChecks'] as num?)?.toInt() ?? 0,
      rangeGuessTotal: (json['rangeGuessTotal'] as num?)?.toInt() ?? 0,
      rangeGuessHits: (json['rangeGuessHits'] as num?)?.toInt() ?? 0,
      overrideCount: (json['overrideCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 德州撲克讀範圍・抓詐糊・GTO 實戰訓練控制器。
class PokerTrainerController extends ChangeNotifier {
  PokerTrainerController({
    this.isHeadsUp = false,
    this.smallBlind = 1,
    this.bigBlind = 2,
    this.startingStack = 200,
    this.botStepDelay = const Duration(milliseconds: 1100),
    this.enablePersistence = true,
    this.clock,
    bool autoStart = true,
  }) {
    if (autoStart) {
      startNewHand();
    }
  }

  static const _storageKey = 'poker_trainer_records_v1';
  static const _speedPrefKey = 'poker_trainer_speed_ms_v1';
  static const _maxRecords = 40;

  static const List<({String shortLabel, String fullLabel, Duration delay})>
      speedPresets = [
    (
      shortLabel: '慢',
      fullLabel: '慢（1.8秒）',
      delay: Duration(milliseconds: 1800),
    ),
    (
      shortLabel: '中',
      fullLabel: '中（1.1秒）',
      delay: Duration(milliseconds: 1100),
    ),
    (
      shortLabel: '快',
      fullLabel: '快（0.45秒）',
      delay: Duration(milliseconds: 450),
    ),
  ];

  bool isHeadsUp;
  final int smallBlind;
  final int bigBlind;
  final int startingStack;
  Duration botStepDelay;
  final bool enablePersistence;
  final DateTime Function()? clock;

  String get speedShortLabel {
    final ms = botStepDelay.inMilliseconds;
    if (ms >= 1500) return '慢';
    if (ms <= 600) return '快';
    return '中';
  }

  void setBotStepDelay(Duration delay) {
    if (botStepDelay == delay) return;
    botStepDelay = delay;
    notifyListeners();
    if (enablePersistence) {
      unawaited(_saveSpeedPref(delay));
    }
  }

  void cycleBotSpeed() {
    final cur = speedShortLabel;
    final idx = speedPresets.indexWhere((p) => p.shortLabel == cur);
    final next = speedPresets[(idx + 1) % speedPresets.length];
    setBotStepDelay(next.delay);
  }

  static Future<Duration> loadSpeedPref() async {
    final prefs = await SharedPreferences.getInstance();
    final ms = prefs.getInt(_speedPrefKey);
    if (ms == null) return const Duration(milliseconds: 1100);
    return Duration(milliseconds: ms.clamp(300, 3000));
  }

  static Future<void> _saveSpeedPref(Duration delay) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_speedPrefKey, delay.inMilliseconds);
  }

  String sessionId = '';
  String seedLabel = '';
  int seedInt = 0;
  int handCounter = 0;
  int _dealerIndex = 0;
  PokerPosition? lockedHeroPosition;

  List<PokerSeatState> players = [];
  final List<int> deck = [];
  int deckCursor = 0;
  final List<int> board = [];
  PokerStreet street = PokerStreet.preflop;
  int pot = 0;
  int currentBet = 0;
  int minRaise = 2;
  int currentActorSeat = 0;
  int focusedOpponentSeat = 1;
  int? _pinnedOpponentSeat;
  bool isFinished = false;
  bool waitingForHuman = false;
  String statusMessage = '';
  List<int> winnerSeats = [];
  String resultSummary = '';

  final List<PokerActionRecord> actionLog = [];
  final List<HeroDecisionAudit> heroAudits = [];
  final List<HeroRangeGuessLog> rangeGuesses = [];
  final List<PokerOverrideNote> overrideNotes = [];
  final List<BayesianHandEvaluation> handBayesianEvals = [];
  final List<BayesianHandEvaluation> sessionBayesianHistory = [];

  Timer? _botTimer;
  late math.Random _rng;
  String? _cachedRangeKey;
  OpponentRangeReport? _cachedRange;
  String? _cachedAdviceKey;
  GtoDecisionReport? _cachedAdvice;
  String? _cachedBayesKey;
  BayesianRangeReport? _cachedBayes;

  BayesianCalibrationSummary get sessionBayesianCalibration =>
      BayesianHandAdvisor.summarize(sessionBayesianHistory);

  PokerSeatState get hero => players[0];

  int get toCall =>
      players.isEmpty ? 0 : math.max(0, currentBet - hero.streetBet);

  bool get canHumanCheck => waitingForHuman && !isFinished && toCall == 0;
  bool get canHumanCall =>
      waitingForHuman && !isFinished && toCall > 0 && hero.stack > 0;
  bool get canHumanRaise =>
      waitingForHuman && !isFinished && hero.stack > toCall;

  /// 本手有否進入攤牌（棄牌結束為 false，絕唔計作攤牌驗證）。
  bool endedAtShowdown = false;

  int? get gtoAlignmentPercentOrNull {
    if (heroAudits.isEmpty) return null;
    final ok = heroAudits.where((a) => a.isAligned).length;
    return ((ok / heroAudits.length) * 100).round();
  }

  int get gtoAlignmentPercent => gtoAlignmentPercentOrNull ?? 0;

  void setHeadsUpMode(bool headsUp) {
    if (isHeadsUp == headsUp) return;
    isHeadsUp = headsUp;
    if (headsUp &&
        lockedHeroPosition != null &&
        lockedHeroPosition != PokerPosition.posBtn &&
        lockedHeroPosition != PokerPosition.posBb) {
      lockedHeroPosition = null;
    }
    _dealerIndex = 0;
    startNewHand();
  }

  /// 鎖定我方座位（null = 每手正常輪流換位），方便專練特定位置決策。
  void setLockedHeroPosition(PokerPosition? pos) {
    if (isHeadsUp &&
        pos != null &&
        pos != PokerPosition.posBtn &&
        pos != PokerPosition.posBb) {
      return;
    }
    if (lockedHeroPosition == pos) return;
    lockedHeroPosition = pos;
    startNewHand();
  }

  int _dealerIndexForHeroPosition(int numPlayers, PokerPosition pos) {
    if (numPlayers == 2) {
      return pos == PokerPosition.posBtn ? 0 : 1;
    }
    const order = [
      PokerPosition.posBtn,
      PokerPosition.posSb,
      PokerPosition.posBb,
      PokerPosition.posUtg,
      PokerPosition.posHj,
      PokerPosition.posCo,
    ];
    final offset = order.indexOf(pos);
    if (offset < 0) return 0;
    return (6 - offset) % 6;
  }

  void setFocusedOpponent(int seat) {
    if (seat <= 0 || seat >= players.length) return;
    focusedOpponentSeat = seat;
    _pinnedOpponentSeat = seat;
    notifyListeners();
  }

  void recordHeroRangeGuess(RangeReadGuess guess) {
    if (players.length <= 1 || isFinished) return;
    final target = players[focusedOpponentSeat];
    rangeGuesses.removeWhere(
      (g) => g.street == street && g.targetSeat == target.seat,
    );
    rangeGuesses.add(
      HeroRangeGuessLog(
        street: street,
        targetSeat: target.seat,
        targetName: target.name,
        guess: guess,
      ),
    );
    notifyListeners();
  }

  /// 記錄玩家偏離 GTO 助手建議（或自行註記）嘅思考邏輯，並納入完局復盤與 AI 匯出。
  void recordOverrideNote({
    required PokerStreet street,
    required int pot,
    required int toCall,
    required String targetOpponent,
    required String rangeSummary,
    required String gtoRecommendation,
    required String chosenAction,
    required String userReason,
  }) {
    final trimmed = userReason.trim();
    if (trimmed.isEmpty) return;
    overrideNotes.add(
      PokerOverrideNote(
        street: street,
        pot: pot,
        toCall: toCall,
        targetOpponent: targetOpponent,
        rangeSummary: rangeSummary,
        gtoRecommendation: gtoRecommendation,
        chosenAction: chosenAction,
        userReason: trimmed,
      ),
    );
    notifyListeners();
    if (isFinished) {
      unawaited(_saveCompletedHand());
    }
  }

  RangeReadGuess? currentGuessForFocused() {
    for (final g in rangeGuesses.reversed) {
      if (g.street == street && g.targetSeat == focusedOpponentSeat) {
        return g.guess;
      }
    }
    return null;
  }

  /// 評估對手實際攤牌手牌類別（用於核對玩家嘅範圍猜測是否命中）。
  RangeReadGuess actualHandCategoryOf(int seat) {
    final p = players[seat];
    return BayesianHandAdvisor.classifyCombo(p.holeCards, board);
  }

  OpponentRangeReport focusedOpponentRange() {
    final opp = _resolveFocusedOpponent();
    final key =
        '$sessionId|${street.index}|${actionLog.length}|${opp.seat}|${board.length}';
    if (_cachedRangeKey == key && _cachedRange != null) {
      return _cachedRange!;
    }
    final base = GtoRangeAdvisor.estimateOpponentRange(
      targetSeat: opp.seat,
      targetName: opp.name,
      position: opp.position,
      archetype: opp.archetype,
      actions: actionLog,
      board: board,
      heroHole: hero.holeCards,
      isHeadsUp: isHeadsUp,
    );
    // 統一單一真實來源：以貝氏後驗分佈作為對手範圍矩陣與價值／聽牌／詐糊比例基準，
    // 確保 GTO 勝率建議與貝氏讀牌卡唔再互相矛盾。
    final bayes = focusedBayesianRange();
    final maxClassProb = bayes.classPosteriors.values.isEmpty
        ? 1.0
        : bayes.classPosteriors.values.reduce(math.max);
    final syncedWeights = <String, double>{
      for (final e in base.matrixWeights.entries)
        e.key: maxClassProb <= 1e-12
            ? e.value
            : ((bayes.classPosteriors[e.key] ?? 0.0) / maxClassProb)
                .clamp(0.0, 1.0),
    };
    final valPct = (((bayes.posteriorProbs[RangeReadGuess.value] ?? 0.0) +
                (bayes.posteriorProbs[RangeReadGuess.medium] ?? 0.0) * 0.35) *
            100)
        .round()
        .clamp(0, 100);
    final drwPct =
        ((bayes.posteriorProbs[RangeReadGuess.draw] ?? 0.0) * 100)
            .round()
            .clamp(0, 100 - valPct);
    final blfPct = (100 - valPct - drwPct).clamp(0, 100);
    final computed = OpponentRangeReport(
      targetName: base.targetName,
      position: base.position,
      archetype: base.archetype,
      matrixWeights: syncedWeights,
      rangePercent: base.rangePercent,
      valuePercent: valPct,
      drawPercent: drwPct,
      bluffPercent: blfPct,
      topHoldings: base.topHoldings,
      clues: base.clues,
    );
    _cachedRangeKey = key;
    _cachedRange = computed;
    return computed;
  }

  GtoDecisionReport currentGtoAdvice() {
    final range = focusedOpponentRange();
    final activeCount = players.where((p) => p.inHand).length.clamp(2, 6);
    var streetAggressors = 0;
    var streetCallers = 0;
    var seenBetThisStreet = false;
    for (final a in actionLog) {
      if (a.street != street) continue;
      if (a.type == PokerActionType.actBet ||
          a.type == PokerActionType.actRaise ||
          a.type == PokerActionType.actAllIn) {
        streetAggressors++;
        seenBetThisStreet = true;
      } else if (a.type == PokerActionType.actCall && seenBetThisStreet) {
        streetCallers++;
      }
    }
    final key =
        '$_cachedRangeKey|$pot|$toCall|${hero.stack}|$activeCount|$streetAggressors|$streetCallers';
    if (_cachedAdviceKey == key && _cachedAdvice != null) {
      return _cachedAdvice!;
    }
    final computed = GtoRangeAdvisor.advise(
      heroHole: hero.holeCards,
      board: board,
      street: street,
      heroPosition: hero.position,
      pot: pot,
      toCall: toCall,
      heroStack: hero.stack,
      opponentRange: range,
      activePlayersCount: activeCount,
      streetAggressorsCount: streetAggressors,
      streetCallersCount: streetCallers,
      bigBlind: bigBlind,
    );
    _cachedAdviceKey = key;
    _cachedAdvice = computed;
    return computed;
  }

  BayesianRangeReport focusedBayesianRange() {
    final opp = _resolveFocusedOpponent();
    final key =
        '$sessionId|${street.index}|${actionLog.length}|${opp.seat}|${board.length}';
    if (_cachedBayesKey == key && _cachedBayes != null) {
      return _cachedBayes!;
    }
    final computed = bayesianForSeat(opp.seat);
    _cachedBayesKey = key;
    _cachedBayes = computed;
    return computed;
  }

  BayesianRangeReport bayesianForSeat(int seat) {
    final opp = players[seat];
    return BayesianHandAdvisor.infer(
      targetSeat: opp.seat,
      targetName: opp.name,
      position: opp.position,
      archetype: opp.archetype,
      actions: actionLog,
      board: board,
      heroHole: hero.holeCards,
      isHeadsUp: isHeadsUp,
      bigBlind: bigBlind,
    );
  }

  PokerSeatState _resolveFocusedOpponent() {
    if (_pinnedOpponentSeat != null &&
        _pinnedOpponentSeat! > 0 &&
        _pinnedOpponentSeat! < players.length &&
        players[_pinnedOpponentSeat!].inHand) {
      focusedOpponentSeat = _pinnedOpponentSeat!;
      return players[_pinnedOpponentSeat!];
    }
    _pinnedOpponentSeat = null;
    // 1. 優先鎖定本街最近主動下注／加注／全下且仍在局嘅對手
    for (final a in actionLog.reversed) {
      if (a.seat <= 0 || a.seat >= players.length) continue;
      if (!players[a.seat].inHand) continue;
      if (a.street == street &&
          (a.type == PokerActionType.actBet ||
              a.type == PokerActionType.actRaise ||
              a.type == PokerActionType.actAllIn)) {
        focusedOpponentSeat = a.seat;
        return players[a.seat];
      }
    }
    // 2. 其次鎖定跨街最近主動進攻（翻前開池／3-Bet 或前街領打）且仍在局嘅對手，避免停喺被動平跟位
    for (final a in actionLog.reversed) {
      if (a.seat <= 0 || a.seat >= players.length) continue;
      if (!players[a.seat].inHand) continue;
      if (a.type == PokerActionType.actBet ||
          a.type == PokerActionType.actRaise ||
          a.type == PokerActionType.actAllIn) {
        focusedOpponentSeat = a.seat;
        return players[a.seat];
      }
    }
    // 3a. 翻前無人加注時，優先鎖定主動平跟入池嘅非盲注對手（例如 HJ/CO limp），避免被 SB 補半盲或 BB 過牌蓋過
    for (final a in actionLog.reversed) {
      if (a.seat <= 0 || a.seat >= players.length) continue;
      if (!players[a.seat].inHand) continue;
      if (a.type == PokerActionType.actCall &&
          (a.street != PokerStreet.preflop ||
              (a.position != PokerPosition.posSb &&
                  a.position != PokerPosition.posBb))) {
        focusedOpponentSeat = a.seat;
        return players[a.seat];
      }
    }
    // 3b. 其次取任意仍在局嘅跟注對手
    for (final a in actionLog.reversed) {
      if (a.seat <= 0 || a.seat >= players.length) continue;
      if (players[a.seat].inHand && a.type == PokerActionType.actCall) {
        focusedOpponentSeat = a.seat;
        return players[a.seat];
      }
    }
    // 3c. 最後取最近有非棄牌行動（如過牌）且仍在局嘅對手
    for (final a in actionLog.reversed) {
      if (a.seat <= 0 || a.seat >= players.length) continue;
      if (players[a.seat].inHand && a.type != PokerActionType.actFold) {
        focusedOpponentSeat = a.seat;
        return players[a.seat];
      }
    }
    for (var i = 1; i < players.length; i++) {
      if (players[i].inHand) {
        focusedOpponentSeat = i;
        return players[i];
      }
    }
    return players[1];
  }

  void startNewHand({int? customSeed, String? customSeedLabel}) {
    _botTimer?.cancel();
    _cachedRangeKey = null;
    _cachedRange = null;
    _cachedAdviceKey = null;
    _cachedAdvice = null;
    _cachedBayesKey = null;
    _cachedBayes = null;
    handBayesianEvals.clear();
    handCounter++;

    final now = (clock ?? DateTime.now)();
    String p2(int n) => n.toString().padLeft(2, '0');
    String p3(int n) => n.toString().padLeft(3, '0');
    seedLabel = customSeedLabel ??
        '${now.year}${p2(now.month)}${p2(now.day)}-${p2(now.hour)}${p2(now.minute)}${p2(now.second)}-${p3(now.millisecond)}';
    seedInt = customSeed ??
        (now.microsecondsSinceEpoch ^ (handCounter * 0x9E3779B9)) & 0x7FFFFFFF;
    sessionId = 'pk-$seedLabel-$handCounter';
    _rng = math.Random(seedInt);

    final numPlayers = isHeadsUp ? 2 : 6;
    _dealerIndex = lockedHeroPosition != null
        ? _dealerIndexForHeroPosition(numPlayers, lockedHeroPosition!)
        : (handCounter - 1) % numPlayers;

    final positions = _assignPositions(numPlayers, _dealerIndex);
    final archetypes = isHeadsUp
        ? [PokerArchetype.balanced, PokerArchetype.looseAgg]
        : [
            PokerArchetype.balanced, // Hero
            PokerArchetype.looseAgg, // 鬆兇詐糊
            PokerArchetype.tightAgg, // 緊兇 TAG
            PokerArchetype.balanced, // GTO 平衡
            PokerArchetype.station, // 跟注站
            PokerArchetype.looseAgg, // 鬆兇詐糊
          ];
    final names = isHeadsUp
        ? ['你', '鬆兇 AI']
        : ['你', '阿豪(LAG)', '阿欣(TAG)', '阿哲(GTO)', '阿偉(跟注)', '阿明(LAG)'];

    players = [
      for (var i = 0; i < numPlayers; i++)
        PokerSeatState(
          seat: i,
          name: names[i],
          isHuman: i == 0,
          archetype: archetypes[i],
          position: positions[i],
          stack: startingStack,
        ),
    ];

    // 洗牌與發牌
    deck
      ..clear()
      ..addAll(PokerCard.fullDeck());
    for (var i = deck.length - 1; i > 0; i--) {
      final j = _rng.nextInt(i + 1);
      final tmp = deck[i];
      deck[i] = deck[j];
      deck[j] = tmp;
    }
    deckCursor = 0;
    board.clear();
    actionLog.clear();
    heroAudits.clear();
    rangeGuesses.clear();
    overrideNotes.clear();
    winnerSeats = [];
    resultSummary = '';
    isFinished = false;
    endedAtShowdown = false;
    waitingForHuman = false;
    street = PokerStreet.preflop;
    pot = 0;
    currentBet = bigBlind;
    minRaise = bigBlind;
    focusedOpponentSeat = 1;
    _pinnedOpponentSeat = null;

    for (var round = 0; round < 2; round++) {
      for (final p in players) {
        p.holeCards.add(deck[deckCursor++]);
      }
    }

    // 下大小盲
    final sbSeat = isHeadsUp
        ? _dealerIndex
        : (_dealerIndex + 1) % numPlayers;
    final bbSeat = isHeadsUp
        ? (_dealerIndex + 1) % numPlayers
        : (_dealerIndex + 2) % numPlayers;
    _postBlind(sbSeat, smallBlind, '小盲 $smallBlind');
    _postBlind(bbSeat, bigBlind, '大盲 $bigBlind');

    // 決定翻牌前首位行動者
    currentActorSeat = isHeadsUp ? sbSeat : (bbSeat + 1) % numPlayers;
    statusMessage =
        '第 $handCounter 手 · 你喺 ${hero.position.shortLabel}（${hero.position.zhLabel}）';
    notifyListeners();
    _advanceTurn();
  }

  List<PokerPosition> _assignPositions(int n, int dealer) {
    if (n == 2) {
      final res = List<PokerPosition>.filled(2, PokerPosition.posBb);
      res[dealer] = PokerPosition.posBtn;
      res[(dealer + 1) % 2] = PokerPosition.posBb;
      return res;
    }
    // 6-Max: dealer=BTN, +1=SB, +2=BB, +3=UTG, +4=HJ, +5=CO
    const order = [
      PokerPosition.posBtn,
      PokerPosition.posSb,
      PokerPosition.posBb,
      PokerPosition.posUtg,
      PokerPosition.posHj,
      PokerPosition.posCo,
    ];
    final res = List<PokerPosition>.filled(6, PokerPosition.posUtg);
    for (var offset = 0; offset < 6; offset++) {
      res[(dealer + offset) % 6] = order[offset];
    }
    return res;
  }

  void _postBlind(int seat, int amount, String label) {
    final p = players[seat];
    final actual = math.min(amount, p.stack);
    p.stack -= actual;
    p.streetBet += actual;
    p.totalCommitted += actual;
    pot += actual;
    p.lastActionLabel = label;
    if (p.stack == 0) p.allIn = true;
  }

  // ===== 玩家操作 =====

  void humanFold() {
    if (!waitingForHuman || isFinished) return;
    _auditHeroDecision(PokerActionType.actFold, 0);
    _applyAction(0, PokerActionType.actFold, 0);
  }

  void humanCheckOrCall() {
    if (!waitingForHuman || isFinished) return;
    final callAmt = toCall;
    if (callAmt == 0) {
      _auditHeroDecision(PokerActionType.actCheck, 0);
      _applyAction(0, PokerActionType.actCheck, 0);
    } else {
      _auditHeroDecision(PokerActionType.actCall, callAmt);
      _applyAction(0, PokerActionType.actCall, callAmt);
    }
  }

  /// 主動下注或加注（totalStreetBet = 本街總下注額）。
  void humanBetOrRaise(int targetTotalBet) {
    if (!waitingForHuman || isFinished) return;
    final maxTotal = hero.streetBet + hero.stack;
    final minTotal = math.min(maxTotal, currentBet + minRaise);
    final clamped = targetTotalBet.clamp(minTotal, maxTotal).toInt();
    final added = math.max(0, clamped - hero.streetBet);
    if (added == 0) {
      humanCheckOrCall();
      return;
    }
    final type = added >= hero.stack
        ? PokerActionType.actAllIn
        : (currentBet == 0 ? PokerActionType.actBet : PokerActionType.actRaise);
    _auditHeroDecision(type, added);
    _applyAction(0, type, added);
  }

  /// 按底池百分比快速計算目標總下注額（例如 0.33 / 0.66 / 1.0）。
  /// 若加注後剩餘有效籌碼低於結果底池 25%（SPR < 0.25），自動收口成全下，避免留細碎死籌碼。
  int sizingTargetForPotRatio(double ratio) {
    final basePot = math.max(bigBlind * 2, pot + toCall);
    final raiseDelta = math.max(minRaise, (basePot * ratio).round());
    final target = currentBet + raiseDelta;
    final maxTotal = hero.streetBet + hero.stack;
    final clamped = target
        .clamp(math.min(maxTotal, currentBet + minRaise), maxTotal)
        .toInt();
    final added = math.max(0, clamped - hero.streetBet);
    final remaining = hero.stack - added;
    final resultingPot = pot + added;
    if (remaining > 0 &&
        resultingPot > 0 &&
        remaining <= (resultingPot * 0.25).round()) {
      return maxTotal;
    }
    return clamped;
  }

  /// 統一計算 GTO 建議嘅實際加注／下注目標額（與按鈕金額一致，避免「加5 vs 加7」矛盾）。
  int recommendedBetTarget(GtoDecisionReport gto) {
    final label = gto.recommendedSizingLabel;
    final maxTotal = hero.streetBet + hero.stack;
    final minTotal = math.min(maxTotal, currentBet + minRaise);
    if (gto.recommendedAction == PokerActionType.actAllIn ||
        label.contains('All-in') ||
        label.contains('全下')) {
      return maxTotal;
    }
    final bbMatch = RegExp(r'(\d+(?:\.\d+)?)x\s*BB').firstMatch(label);
    if (bbMatch != null) {
      final mult = double.tryParse(bbMatch.group(1)!) ?? 2.5;
      final target = (bigBlind * mult).round();
      return target.clamp(minTotal, maxTotal).toInt();
    }
    final multMatch = RegExp(r'(\d+(?:\.\d+)?)x').firstMatch(label);
    if (multMatch != null) {
      final mult = double.tryParse(multMatch.group(1)!) ?? 2.5;
      final base = currentBet > 0 ? currentBet : bigBlind;
      final target = (base * mult).round();
      return target.clamp(minTotal, maxTotal).toInt();
    }
    if (label.contains('100%')) return sizingTargetForPotRatio(1.0);
    if (label.contains('33%')) return sizingTargetForPotRatio(0.33);
    return sizingTargetForPotRatio(0.66);
  }

  void _auditHeroDecision(PokerActionType chosen, int addedAmount) {
    final gto = currentGtoAdvice();
    final chosenBucket = _bucketOf(chosen);
    final gtoBucket = _bucketOf(gto.recommendedAction);
    final freqForChosen = gto.actionFrequencies[chosenBucket] ?? 0;
    final bigAggressionVsCheck = gto.recommendedAction == PokerActionType.actCheck &&
        (chosen == PokerActionType.actAllIn ||
            (pot > 0 && addedAmount >= (pot * 0.75).round()));
    // 只有命中 GTO 主建議，或屬於真正接近五五波嘅高頻混合線（≥40%），先標記「吻合」；
    // 唔會再將「建議控池過牌卻滿池領打／全下」或「建議跟注卻棄牌」誤判成吻合。
    final isAligned =
        !bigAggressionVsCheck &&
        (chosenBucket == gtoBucket || freqForChosen >= 40);

    heroAudits.add(
      HeroDecisionAudit(
        street: street,
        pot: pot,
        toCall: toCall,
        heroActionLabel:
            addedAmount > 0 ? '${chosen.label} $addedAmount' : chosen.label,
        gtoActionLabel: gto.recommendedSizingLabel,
        verdict: gto.bluffCatchVerdict,
        isAligned: isAligned,
        potOddsPercent: gto.potOddsPercent,
        mdfPercent: gto.mdfPercent,
        heroEquityPercent: gto.heroEquityPercent,
        explanation: gto.explanation,
      ),
    );
  }

  String _bucketOf(PokerActionType t) => switch (t) {
        PokerActionType.actFold => '棄牌',
        PokerActionType.actCheck => '過牌',
        PokerActionType.actCall => '跟注',
        PokerActionType.actBet => '下注',
        PokerActionType.actRaise => '加注',
        PokerActionType.actAllIn => toCall > 0 ? '加注' : '下注',
      };

  bool _hasVoluntaryAction(int seat) => actionLog.any(
        (a) => a.seat == seat && a.type != PokerActionType.actFold,
      );

  bool _hasAggressiveAction(int seat) => actionLog.any(
        (a) =>
            a.seat == seat &&
            (a.type == PokerActionType.actBet ||
                a.type == PokerActionType.actRaise ||
                a.type == PokerActionType.actAllIn),
      );

  void _applyAction(int seat, PokerActionType type, int addedAmount) {
    final p = players[seat];
    final potBefore = pot;
    final toCallBefore = math.max(0, currentBet - p.streetBet);
    waitingForHuman = false;

    var actualAdded = 0;
    if (type == PokerActionType.actFold) {
      p.folded = true;
      p.lastActionLabel = '棄牌';
    } else if (type == PokerActionType.actCheck) {
      p.lastActionLabel = '過牌';
    } else {
      actualAdded = math.max(0, math.min(addedAmount, p.stack));
      p.stack -= actualAdded;
      p.streetBet += actualAdded;
      p.totalCommitted += actualAdded;
      pot += actualAdded;
      if (p.stack == 0) p.allIn = true;

      if (p.streetBet > currentBet) {
        final raiseBy = p.streetBet - currentBet;
        if (raiseBy > minRaise) minRaise = raiseBy;
        currentBet = p.streetBet;
        // 加注後其他仍在局且未 all-in 嘅玩家需要再行動
        for (final other in players) {
          if (other.seat != seat && other.canAct) {
            other.hasActedThisStreet = false;
          }
        }
      }

      if (p.allIn) {
        p.lastActionLabel = 'All-in ${p.streetBet}';
      } else if (type == PokerActionType.actCall) {
        p.lastActionLabel = '跟注 $actualAdded';
      } else {
        p.lastActionLabel = '${type.label} ${p.streetBet}';
      }
    }
    p.hasActedThisStreet = true;

    // 自動把最近主動施壓或入池跟注的仍在局對手設為讀牌焦點（若玩家手動鎖定嘅對手仍在局則唔覆蓋）
    final hasActivePin = _pinnedOpponentSeat != null &&
        _pinnedOpponentSeat! > 0 &&
        _pinnedOpponentSeat! < players.length &&
        players[_pinnedOpponentSeat!].inHand;
    if (seat != 0 && !hasActivePin) {
      if (type == PokerActionType.actBet ||
          type == PokerActionType.actRaise ||
          type == PokerActionType.actAllIn) {
        focusedOpponentSeat = seat;
      } else if (type == PokerActionType.actCall) {
        final isNonBlindPreflopLimp = street == PokerStreet.preflop &&
            p.position != PokerPosition.posSb &&
            p.position != PokerPosition.posBb;
        if (!players[focusedOpponentSeat].inHand ||
            !_hasVoluntaryAction(focusedOpponentSeat) ||
            (isNonBlindPreflopLimp &&
                !_hasAggressiveAction(focusedOpponentSeat))) {
          focusedOpponentSeat = seat;
        }
      }
    }

    actionLog.add(
      PokerActionRecord(
        street: street,
        seat: seat,
        playerName: p.name,
        position: p.position,
        type: p.allIn && actualAdded > 0 ? PokerActionType.actAllIn : type,
        amount: actualAdded,
        potBefore: potBefore,
        toCallBefore: toCallBefore,
      ),
    );

    statusMessage =
        '${p.name}（${p.position.shortLabel}）${p.lastActionLabel}';

    // 檢查是否只剩 1 人未棄牌
    final alive = players.where((x) => x.inHand).toList();
    if (alive.length == 1) {
      _finishByFold(alive.first.seat);
      return;
    }

    // 檢查本街是否結束
    if (_isStreetComplete()) {
      _advanceStreet();
      return;
    }

    currentActorSeat = _nextActorAfter(seat);
    notifyListeners();
    _advanceTurn();
  }

  bool _isStreetComplete() {
    final active = players.where((p) => p.canAct).toList();
    if (active.isEmpty) return true;
    for (final p in active) {
      if (!p.hasActedThisStreet) return false;
      if (p.streetBet != currentBet) return false;
    }
    return true;
  }

  int _nextActorAfter(int seat) {
    final n = players.length;
    for (var step = 1; step <= n; step++) {
      final idx = (seat + step) % n;
      if (players[idx].canAct) return idx;
    }
    return seat;
  }

  void _advanceStreet() {
    for (final p in players) {
      p.streetBet = 0;
      p.hasActedThisStreet = false;
      if (p.inHand && !p.allIn) {
        p.lastActionLabel = '';
      }
    }
    currentBet = 0;
    minRaise = bigBlind;

    if (street == PokerStreet.preflop) {
      street = PokerStreet.flop;
      board.addAll([deck[deckCursor++], deck[deckCursor++], deck[deckCursor++]]);
    } else if (street == PokerStreet.flop) {
      street = PokerStreet.turn;
      board.add(deck[deckCursor++]);
    } else if (street == PokerStreet.turn) {
      street = PokerStreet.river;
      board.add(deck[deckCursor++]);
    } else {
      _finishShowdown();
      return;
    }

    // 如果可行動玩家 <= 1（例如已經 All-in），直接跑完剩餘公共牌進入攤牌
    final canActCount = players.where((p) => p.canAct).length;
    if (canActCount <= 1) {
      while (board.length < 5) {
        board.add(deck[deckCursor++]);
      }
      _finishShowdown();
      return;
    }

    // 翻牌後由莊家左手邊首位仍在局玩家先行動
    currentActorSeat = _nextActorAfter(_dealerIndex);
    statusMessage =
        '進入${street.label} · ${BoardTexture.analyze(board).summary}';
    notifyListeners();
    _advanceTurn();
  }

  void _advanceTurn() {
    if (isFinished) return;
    final actor = players[currentActorSeat];
    if (!actor.canAct) {
      if (_isStreetComplete()) {
        _advanceStreet();
      } else {
        currentActorSeat = _nextActorAfter(currentActorSeat);
        _advanceTurn();
      }
      return;
    }

    if (actor.isHuman) {
      waitingForHuman = true;
      _resolveFocusedOpponent();
      statusMessage = toCall > 0
          ? '輪到你行動：面對下注 $toCall（底池 $pot），可棄牌／跟注抓詐糊／加注'
          : '輪到你行動：可過牌控池或主動下注';
      notifyListeners();
      return;
    }

    if (botStepDelay == Duration.zero) {
      _runBotTurn(actor.seat);
    } else {
      final expectedSession = sessionId;
      _botTimer?.cancel();
      _botTimer = Timer(botStepDelay, () {
        if (!isFinished && sessionId == expectedSession) {
          _runBotTurn(actor.seat);
        }
      });
    }
  }

  void _runBotTurn(int seat) {
    if (seat < 0 || seat >= players.length) return;
    final p = players[seat];
    if (!p.canAct || isFinished) return;
    final callAmt = math.max(0, currentBet - p.streetBet);

    try {
      if (street == PokerStreet.preflop) {
        _runBotPreflop(p, callAmt);
      } else {
        _runBotPostflop(p, callAmt);
      }
    } catch (_) {
      // 防呆保底：確保任何邊界情況都唔會令機械人回合卡死
      if (callAmt == 0) {
        _applyAction(p.seat, PokerActionType.actCheck, 0);
      } else {
        _applyAction(p.seat, PokerActionType.actCall, callAmt);
      }
    }
  }

  void _runBotPreflop(PokerSeatState p, int callAmt) {
    final cls = PokerCard.handClassOf(p.holeCards[0], p.holeCards[1]);
    final score = PokerRangeModel.preflopScore(cls);
    final openRange = PokerRangeModel.preflopRange(
      position: p.position,
      archetype: p.archetype,
      isHeadsUp: isHeadsUp,
    );
    final inRange = (openRange[cls] ?? 0.0) >= 0.35;
    final roll = _rng.nextDouble();

    if (callAmt == 0) {
      // 大盲免費看牌或加注
      if (score >= 76 || (p.archetype == PokerArchetype.looseAgg && roll < 0.35)) {
        final raiseTo = math.min(p.streetBet + p.stack, bigBlind * 3);
        final added = raiseTo - p.streetBet;
        if (added > 0) {
          _applyAction(p.seat, PokerActionType.actRaise, added);
        } else {
          _applyAction(p.seat, PokerActionType.actCheck, 0);
        }
      } else {
        _applyAction(p.seat, PokerActionType.actCheck, 0);
      }
      return;
    }

    final facedBigRaise = callAmt >= bigBlind * 4;
    if (score >= 84 ||
        (score >= 74 && !facedBigRaise && roll < 0.65) ||
        (p.archetype == PokerArchetype.looseAgg &&
            cls.startsWith('A') &&
            cls.endsWith('s') &&
            !facedBigRaise &&
            roll < 0.38)) {
      // 3-Bet / Open Raise（避免對手大加注或 All-in 時 lowerLimit > upperLimit 導致 clamp 拋錯卡死）
      final maxTotal = p.streetBet + p.stack;
      final minTotal = math.min(maxTotal, currentBet + minRaise);
      final target = currentBet == bigBlind
          ? (bigBlind * 2.5).round()
          : (currentBet * 2.7).round();
      final clamped = target.clamp(minTotal, maxTotal).toInt();
      final added = clamped - p.streetBet;
      if (added > callAmt && p.stack > callAmt) {
        _applyAction(p.seat, PokerActionType.actRaise, added);
        return;
      }
    }

    if (inRange && (!facedBigRaise || score >= 68 || p.archetype == PokerArchetype.station)) {
      _applyAction(p.seat, PokerActionType.actCall, callAmt);
    } else {
      _applyAction(p.seat, PokerActionType.actFold, 0);
    }
  }

  void _runBotPostflop(PokerSeatState p, int callAmt) {
    final eval = PokerHandEvaluator.evaluate([...p.holeCards, ...board]);
    final draw = DrawProfile.analyze(p.holeCards, board);
    final rel = PokerHandEvaluator.relativeStrengthLabel(p.holeCards, board);
    final roll = _rng.nextDouble();

    final isMonster =
        eval.category.rankValue >= HandRankCategory.twoPair.rankValue;
    final isStrongTop = rel.contains('頂對') || rel.contains('超對');
    final isMedium =
        !isMonster && !isStrongTop && eval.category == HandRankCategory.onePair;

    final bluffRate = switch (p.archetype) {
      PokerArchetype.looseAgg => 0.44,
      PokerArchetype.balanced => 0.24,
      PokerArchetype.tightAgg => 0.12,
      PokerArchetype.station => 0.06,
    };

    if (callAmt == 0) {
      // 主動下注：價值牌 / 聽牌半詐糊 / 純詐糊
      if (isMonster || (isStrongTop && roll < 0.78)) {
        final ratio = isMonster ? 0.75 : 0.55;
        final betAmt = math.max(bigBlind, (pot * ratio).round());
        _applyAction(p.seat, PokerActionType.actBet, betAmt);
        return;
      }
      if (draw.hasStrongDraw && street != PokerStreet.river && roll < 0.72) {
        final betAmt = math.max(bigBlind, (pot * 0.65).round());
        _applyAction(p.seat, PokerActionType.actBet, betAmt);
        return;
      }
      if (!isMedium && roll < bluffRate) {
        // 刻意加入真實詐糊線（方便玩家練習抓詐糊！）
        final ratio = p.archetype == PokerArchetype.looseAgg ? 0.78 : 0.60;
        final betAmt = math.max(bigBlind, (pot * ratio).round());
        _applyAction(p.seat, PokerActionType.actBet, betAmt);
        return;
      }
      _applyAction(p.seat, PokerActionType.actCheck, 0);
      return;
    }

    // 面對下注
    final potRatio = pot > 0 ? callAmt / pot : 1.0;
    if (isMonster) {
      if (roll < 0.65 && p.stack > callAmt * 2) {
        final target = currentBet + math.max<int>(minRaise, (pot * 0.75).round());
        final added = math.min(p.stack, math.max(callAmt, target - p.streetBet));
        _applyAction(p.seat, PokerActionType.actRaise, added);
      } else {
        _applyAction(p.seat, PokerActionType.actCall, callAmt);
      }
      return;
    }
    if (isStrongTop) {
      _applyAction(p.seat, PokerActionType.actCall, callAmt);
      return;
    }
    if (draw.hasStrongDraw && street != PokerStreet.river && potRatio <= 1.1) {
      if (p.archetype == PokerArchetype.looseAgg &&
          roll < 0.28 &&
          p.stack > callAmt * 2) {
        final target = currentBet + math.max<int>(minRaise, (pot * 0.7).round());
        final added = math.min(p.stack, math.max(callAmt, target - p.streetBet));
        _applyAction(p.seat, PokerActionType.actRaise, added);
      } else {
        _applyAction(p.seat, PokerActionType.actCall, callAmt);
      }
      return;
    }
    if (isMedium &&
        (potRatio <= 0.65 || p.archetype == PokerArchetype.station)) {
      _applyAction(p.seat, PokerActionType.actCall, callAmt);
      return;
    }
    // 偶爾由 LAG 發動反加注詐糊
    if (p.archetype == PokerArchetype.looseAgg &&
        roll < 0.14 &&
        p.stack > callAmt * 2 &&
        potRatio <= 0.75) {
      final target = currentBet + math.max<int>(minRaise, (pot * 0.75).round());
      final added = math.min(p.stack, math.max(callAmt, target - p.streetBet));
      _applyAction(p.seat, PokerActionType.actRaise, added);
      return;
    }
    _applyAction(p.seat, PokerActionType.actFold, 0);
  }

  void _evaluateBayesianShowdown() {
    handBayesianEvals.clear();
    final evaluatedSeats = <int>{};
    for (final p in players) {
      if (p.isHuman || p.holeCards.length < 2) continue;
      final acted = actionLog.any(
        (a) => a.seat == p.seat && a.type != PokerActionType.actFold,
      );
      if (!p.inHand && !acted) continue;
      if (!evaluatedSeats.add(p.seat)) continue;
      final report = bayesianForSeat(p.seat);
      final eval = BayesianHandAdvisor.evaluateAgainstActual(
        report: report,
        actualHole: p.holeCards,
        board: board,
      );
      handBayesianEvals.add(eval);
      sessionBayesianHistory.add(eval);
    }
  }

  void _finishByFold(int winnerSeat) {
    isFinished = true;
    endedAtShowdown = false;
    waitingForHuman = false;
    winnerSeats = [winnerSeat];
    players[winnerSeat].stack += pot;
    // 棄牌結束唔係攤牌：清空本手攤牌貝氏評估，唔會誤將棄牌計成 100% 攤牌驗證
    handBayesianEvals.clear();
    final winner = players[winnerSeat];
    resultSummary = '${winner.name}（${winner.position.shortLabel}）收下底池 $pot（其餘棄牌）';
    statusMessage = resultSummary;
    notifyListeners();
    unawaited(_saveCompletedHand());
  }

  void _finishShowdown() {
    isFinished = true;
    endedAtShowdown = true;
    waitingForHuman = false;
    street = PokerStreet.showdown;

    final contenders = players.where((p) => p.inHand).toList();
    EvaluatedHand? best;
    final winners = <int>[];
    for (final p in contenders) {
      final ev = PokerHandEvaluator.evaluate([...p.holeCards, ...board]);
      if (best == null || ev.compareTo(best) > 0) {
        best = ev;
        winners
          ..clear()
          ..add(p.seat);
      } else if (ev.compareTo(best) == 0) {
        winners.add(p.seat);
      }
    }
    winnerSeats = winners;
    final share = winners.isEmpty ? 0 : pot ~/ winners.length;
    for (final w in winners) {
      players[w].stack += share;
    }
    _evaluateBayesianShowdown();
    final winNames = winners
        .map((s) => '${players[s].name}(${players[s].position.shortLabel})')
        .join('、');
    resultSummary =
        '$winNames 憑「${best?.detailLabel ?? ''}」贏得底池 $pot';
    statusMessage = resultSummary;
    notifyListeners();
    unawaited(_saveCompletedHand());
  }

  Future<void> _saveCompletedHand() async {
    if (!enablePersistence) return;
    var betsOrRaises = 0;
    var calls = 0;
    var folds = 0;
    var checks = 0;
    for (final a in actionLog) {
      if (a.seat != 0) continue;
      switch (a.type) {
        case PokerActionType.actBet:
        case PokerActionType.actRaise:
        case PokerActionType.actAllIn:
          betsOrRaises++;
        case PokerActionType.actCall:
          calls++;
        case PokerActionType.actFold:
          folds++;
        case PokerActionType.actCheck:
          checks++;
      }
    }
    var guessHits = 0;
    for (final g in rangeGuesses) {
      if (g.guess == actualHandCategoryOf(g.targetSeat)) {
        guessHits++;
      }
    }
    final rec = PokerSavedRecord(
      sessionId: sessionId,
      seedLabel: seedLabel,
      isHeadsUp: isHeadsUp,
      heroPosition: hero.position.shortLabel,
      heroCardsLabel: hero.holeCards.map(PokerCard.label).join(' '),
      boardLabel: board.isEmpty
          ? '翻牌前結束'
          : board.map(PokerCard.label).join(' '),
      summary: resultSummary,
      gtoScorePercent: gtoAlignmentPercent,
      savedAt: (clock ?? DateTime.now)(),
      promptText: buildAiAnalysisPrompt(),
      heroWon: winnerSeats.contains(0),
      heroBetsOrRaises: betsOrRaises,
      heroCalls: calls,
      heroFolds: folds,
      heroChecks: checks,
      rangeGuessTotal: rangeGuesses.length,
      rangeGuessHits: guessHits,
      overrideCount: overrideNotes.length,
    );
    final prefs = await SharedPreferences.getInstance();
    final existing = await loadSavedRecords();
    existing.removeWhere((r) => r.sessionId == rec.sessionId);
    existing.insert(0, rec);
    if (existing.length > _maxRecords) {
      existing.removeRange(_maxRecords, existing.length);
    }
    await prefs.setString(
      _storageKey,
      jsonEncode([for (final r in existing) r.toJson()]),
    );
  }

  static Future<List<PokerSavedRecord>> loadSavedRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return [
        for (final item in list)
          if (item is Map<String, dynamic>) PokerSavedRecord.fromJson(item),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> deleteSavedRecord(String sessionId) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await loadSavedRecords();
    list.removeWhere((r) => r.sessionId == sessionId);
    await prefs.setString(
      _storageKey,
      jsonEncode([for (final r in list) r.toJson()]),
    );
  }

  /// 一鍵匯出單手德州撲克完整牌局＋GTO 對照，畀外部 AI 做教練級復盤。
  String buildAiAnalysisPrompt() {
    final buf = StringBuffer();
    buf.writeln('請你以無限注德州撲克（NLHE 100BB）GTO 與實戰剝削教練身份，深入復盤以下一手牌：');
    buf.writeln('請重點分析：');
    buf.writeln('1. 我喺每個街道對對手範圍（Value / Draw / Bluff）嘅推斷同抓詐糊決定係咪正確；');
    buf.writeln('2. 底池賠率、MDF 防禦底線同阻擋牌（Blockers）如何影響最優決定；');
    buf.writeln('3. 指出最關鍵 1–2 個決定點（GTO vs 針對該對手風格嘅剝削調整）。');
    if (overrideNotes.isNotEmpty) {
      buf.writeln(
        '4. 逐項點評我喺「玩家自訂判斷 vs GTO 助手建議」入面寫低嘅思考邏輯，話我知我當時偏離 GTO 嘅剝削判斷對唔對、有無計漏範圍或賠率。',
      );
    }
    buf.writeln();

    buf.writeln('## 牌局摘要');
    buf.writeln('- 模式：${isHeadsUp ? '單挑 Heads-Up' : '6-Max 六人桌'}（盲注 $smallBlind/$bigBlind，起始 $startingStack）');
    buf.writeln('- 種子碼：$seedLabel');
    buf.writeln('- 我方位置：${hero.position.shortLabel}（${hero.position.zhLabel}）');
    buf.writeln('- 我方起手牌：${hero.holeCards.map(PokerCard.label).join(' ')}');
    buf.writeln('- 公共牌：${board.isEmpty ? '（未到翻牌）' : board.map(PokerCard.label).join(' ')}');
    buf.writeln('- 最終底池：$pot ｜ 結果：$resultSummary');
    buf.writeln('- GTO 吻合度：$gtoAlignmentPercent%\n');

    buf.writeln('## 各家底牌與風格（完局開牌）');
    for (final p in players) {
      final cards = p.holeCards.map(PokerCard.label).join(' ');
      final handDesc = board.length >= 3
          ? PokerHandEvaluator.evaluate([...p.holeCards, ...board]).detailLabel
          : PokerCard.handClassOf(p.holeCards[0], p.holeCards[1]);
      buf.writeln(
        '- ${p.name}（${p.position.shortLabel}｜${p.archetype.label}）：$cards（$handDesc）${p.folded ? ' [已棄牌]' : ''}',
      );
    }

    buf.writeln('\n## 逐街行動紀錄');
    for (final a in actionLog) {
      buf.writeln(
        '- [${a.street.label}] ${a.playerName}（${a.position.shortLabel}）：${a.summary}',
      );
    }

    if (heroAudits.isNotEmpty) {
      buf.writeln('\n## 我方決策 GTO 基準對照');
      for (final d in heroAudits) {
        buf.writeln(
          '- [${d.street.label}] 我方選擇：${d.heroActionLabel} ｜ GTO 建議：${d.gtoActionLabel}（${d.isAligned ? '吻合' : '偏離'}）｜ 勝率 ${d.heroEquityPercent}% / 賠率 ${d.potOddsPercent}% / MDF ${d.mdfPercent}% ｜ ${d.verdict}',
        );
      }
    }

    if (rangeGuesses.isNotEmpty) {
      buf.writeln('\n## 我方實戰讀範圍猜測核對');
      for (final g in rangeGuesses) {
        final actual = actualHandCategoryOf(g.targetSeat);
        buf.writeln(
          '- [${g.street.label}] 猜測 ${g.targetName}：${g.guess.label} → 實際：${actual.label}（${g.guess == actual ? '命中' : '未命中'}）',
        );
      }
    }

    if (handBayesianEvals.isNotEmpty) {
      buf.writeln('\n## 貝氏統計手牌推斷核對（先驗→似然→後驗）');
      for (final b in handBayesianEvals) {
        buf.writeln(
          '- ${b.targetName}：貝氏預測「${b.predictedCategory.label}」vs 實際 ${b.actualCardsLabel}（${b.actualCategory.label}）｜P(實際牌類)=${(b.actualCategoryPosterior * 100).round()}% ｜ Brier=${b.brierScore.toStringAsFixed(2)} ｜ 手牌類排名 #${b.actualClassRank}/${b.totalActiveClasses}（${b.verdictLabel}）',
        );
      }
    }

    if (overrideNotes.isNotEmpty) {
      buf.writeln('\n## 玩家自訂判斷 vs GTO 助手建議（請逐項點評玩家邏輯對唔對）');
      for (final n in overrideNotes) {
        buf.writeln(
          '- [${n.street.label}] 面對 ${n.targetOpponent}（底池 ${n.pot} / 需跟 ${n.toCall}｜推算：${n.rangeSummary}）｜GTO 助手：${n.gtoRecommendation} ｜ 我方選擇：${n.chosenAction} ｜ 我方理由：${n.userReason}',
        );
      }
    }

    return buf.toString();
  }

  /// 一次過匯出所有已儲存嘅德州撲克 AI 訓練紀錄做跨局體檢。
  static String buildAllRecordsAiPrompt(List<PokerSavedRecord> records) {
    final buf = StringBuffer();
    buf.writeln('以下係我最近 ${records.length} 手德州撲克 GTO 訓練紀錄，請幫我做跨局體檢（範圍閱讀盲點、抓詐糊傾向、翻前／翻後最大漏水位）：\n');
    for (var i = 0; i < records.length; i++) {
      final r = records[i];
      buf.writeln('=== 第 ${i + 1} 手（${r.seedLabel}｜${r.heroPosition}｜${r.heroCardsLabel}｜GTO ${r.gtoScorePercent}%）===');
      buf.writeln(r.promptText);
      buf.writeln();
    }
    return buf.toString();
  }

  @override
  void dispose() {
    _botTimer?.cancel();
    super.dispose();
  }
}
