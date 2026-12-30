import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/poker_trainer/poker_card.dart';
import 'package:mahjong_counter/poker_trainer/poker_range_gto.dart';
import 'package:mahjong_counter/poker_trainer/poker_trainer_controller.dart';
import 'package:mahjong_counter/screens/poker_trainer_screen.dart';
import 'package:mahjong_counter/stats/play_style.dart';
import 'package:mahjong_counter/stats/trainer_play_style.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PokerCard & PokerHandEvaluator 牌力評估與聽牌偵測', () {
    test('同花順 > 四條 > 葫蘆 > 同花 > 順子（含 A2345 輪子）> 三條 > 兩對 > 一對', () {
      // A♠ K♠ Q♠ J♠ T♠ (ranks: 12, 11, 10, 9, 8; suit 0 = ♠)
      final rf = PokerHandEvaluator.evaluate([
        PokerCard.make(12, 0),
        PokerCard.make(11, 0),
        PokerCard.make(10, 0),
        PokerCard.make(9, 0),
        PokerCard.make(8, 0),
        PokerCard.make(0, 1),
        PokerCard.make(1, 2),
      ]);
      expect(rf.category, HandRankCategory.straightFlush);

      // A2345 雜色順子
      final wheel = PokerHandEvaluator.evaluate([
        PokerCard.make(12, 0), // A♠
        PokerCard.make(0, 1), // 2♥
        PokerCard.make(1, 2), // 3♦
        PokerCard.make(2, 3), // 4♣
        PokerCard.make(3, 0), // 5♠
      ]);
      expect(wheel.category, HandRankCategory.straight);
      expect(rf.compareTo(wheel), greaterThan(0));
    });

    test('DrawProfile 正確偵測同花聽牌與兩頭順聽牌', () {
      // K♠ Q♠ + J♠ T♥ 4♠：4 張黑桃同花聽牌 + K-Q-J-T 兩頭順（聽 A 或 9）
      final hole = [PokerCard.make(11, 0), PokerCard.make(10, 0)]; // K♠ Q♠
      final board = [
        PokerCard.make(9, 0), // J♠
        PokerCard.make(8, 1), // T♥
        PokerCard.make(2, 0), // 4♠
      ];
      final draw = DrawProfile.analyze(hole, board);
      expect(draw.hasFlushDraw, isTrue);
      expect(draw.hasOesd, isTrue);
      expect(draw.hasStrongDraw, isTrue);
    });
  });

  group('GtoRangeAdvisor 範圍推算、詐糊辨認與 GTO 數學', () {
    test('鬆兇 LAG 大注施壓時，推算範圍含明顯詐糊比例並輸出 13×13 矩陣與 GTO 指標', () {
      final heroHole = [PokerCard.make(12, 0), PokerCard.make(11, 1)]; // A♠ K♥
      final board = [
        PokerCard.make(12, 2), // A♦
        PokerCard.make(6, 0), // 8♠
        PokerCard.make(1, 3), // 3♣
      ];
      final actions = [
        const PokerActionRecord(
          street: PokerStreet.flop,
          seat: 1,
          playerName: '鬆兇 AI',
          position: PokerPosition.posBtn,
          type: PokerActionType.actBet,
          amount: 16,
          potBefore: 20,
          toCallBefore: 0,
        ),
      ];
      final range = GtoRangeAdvisor.estimateOpponentRange(
        targetSeat: 1,
        targetName: '鬆兇 AI',
        position: PokerPosition.posBtn,
        archetype: PokerArchetype.looseAgg,
        actions: actions,
        board: board,
        heroHole: heroHole,
        isHeadsUp: true,
      );
      expect(range.valuePercent + range.drawPercent + range.bluffPercent, 100);
      expect(range.bluffPercent, greaterThan(0));
      expect(range.matrixWeights.length, 169);

      final advice = GtoRangeAdvisor.advise(
        heroHole: heroHole,
        board: board,
        street: PokerStreet.flop,
        heroPosition: PokerPosition.posBb,
        pot: 36,
        toCall: 16,
        heroStack: 180,
        opponentRange: range,
      );
      expect(advice.potOddsPercent, greaterThan(0));
      expect(advice.mdfPercent, greaterThan(0));
      expect(advice.heroEquityPercent, greaterThan(50));
      expect(advice.recommendedAction, isNot(PokerActionType.actFold));
    });
  });

  group('PokerTrainerController 完整流程、自訂判斷筆記與 AI 匯出', () {
    test('單挑完整開局、記錄範圍猜測與偏離 GTO 判斷筆記並匯出 AI Prompt', () {
      final ctrl = PokerTrainerController(
        isHeadsUp: true,
        botStepDelay: Duration.zero,
        enablePersistence: false,
        clock: () => DateTime(2026, 12, 28, 18, 0, 1, 100),
      );
      expect(ctrl.players.length, 2);
      expect(ctrl.hero.holeCards.length, 2);

      ctrl.recordHeroRangeGuess(RangeReadGuess.bluff);
      expect(ctrl.currentGuessForFocused(), RangeReadGuess.bluff);

      ctrl.recordOverrideNote(
        street: ctrl.street,
        pot: ctrl.pot,
        toCall: ctrl.toCall,
        targetOpponent: '鬆兇 AI(BTN)',
        rangeSummary: '價值35% / 聽牌25% / 詐糊40%',
        gtoRecommendation: '跟注（偏抓詐糊）',
        chosenAction: '加注 20',
        userReason: '對手鬆兇開池率高，我手上有阻擋牌想反加施壓',
      );

      if (ctrl.waitingForHuman) {
        ctrl.humanCheckOrCall();
      }
      final prompt = ctrl.buildAiAnalysisPrompt();
      expect(prompt, contains('德州撲克'));
      expect(prompt, contains('玩家自訂判斷 vs GTO 助手建議'));
      expect(prompt, contains('阻擋牌想反加施壓'));

      ctrl.dispose();
    });
  });

  testWidgets('PokerTrainerScreen 喺窄屏 360x640 零溢出，並支援助手模式開關與範圍矩陣', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const PokerTrainerScreen(initialHeadsUp: false),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('德州 GTO 訓練'), findsOneWidget);
    expect(find.byKey(const Key('poker-assistant-toggle')), findsOneWidget);
    expect(find.byKey(const Key('poker-trainer-open-matrix')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 開啟助手模式
    await tester.tap(find.byKey(const Key('poker-assistant-toggle')));
    await tester.pump();
    expect(find.byKey(const Key('poker-assistant-note-btn')), findsOneWidget);
    expect(find.byKey(const Key('poker-coach-banner')), findsOneWidget);
    expect(find.textContaining('Top '), findsOneWidget);
    expect(find.textContaining('GTO 建議：'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 切換並鎖定座位（例如鎖定 UTG）
    await tester.tap(find.byKey(const Key('poker-position-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('poker-pos-UTG')));
    await tester.pumpAndSettle();
    expect(find.textContaining('UTG 換位'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 開啟 13×13 範圍矩陣
    await tester.tap(find.byKey(const Key('poker-trainer-open-matrix')));
    await tester.pumpAndSettle();
    expect(find.textContaining('13×13 對手範圍矩陣'), findsOneWidget);
  });

  test('PokerTrainerController 鎖定座位後每一手都保持喺同一個位置，解除後回復輪流換位', () {
    final ctrl = PokerTrainerController(
      isHeadsUp: false,
      botStepDelay: Duration.zero,
      enablePersistence: false,
      clock: () => DateTime(2026, 12, 29, 2, 45, 1, 100),
    );
    ctrl.setLockedHeroPosition(PokerPosition.posCo);
    expect(ctrl.hero.position, PokerPosition.posCo);
    ctrl.startNewHand();
    expect(ctrl.hero.position, PokerPosition.posCo);

    ctrl.setLockedHeroPosition(PokerPosition.posUtg);
    expect(ctrl.hero.position, PokerPosition.posUtg);
    ctrl.startNewHand();
    expect(ctrl.hero.position, PokerPosition.posUtg);

    ctrl.setLockedHeroPosition(null);
    final pos1 = ctrl.hero.position;
    ctrl.startNewHand();
    final pos2 = ctrl.hero.position;
    expect(pos2, isNot(equals(pos1)));
    ctrl.dispose();
  });

  test('PokerTrainerController 翻前大加注／All-in 及連續 30 手 6-Max/單挑唔會卡死', () {
    for (final headsUp in [false, true]) {
      final ctrl = PokerTrainerController(
        isHeadsUp: headsUp,
        botStepDelay: Duration.zero,
        enablePersistence: false,
        clock: () => DateTime(2026, 12, 29, 3, 0, 0, 100),
      );
      for (var i = 0; i < 15; i++) {
        ctrl.startNewHand(customSeed: 2026000 + i + (headsUp ? 100 : 0));
        var steps = 0;
        while (!ctrl.isFinished && steps < 40) {
          expect(ctrl.waitingForHuman, isTrue);
          if (i % 3 == 0 && ctrl.canHumanRaise) {
            // 故意翻前／翻後直接 All-in，覆蓋對手強牌 3-Bet clamp 邊界
            ctrl.humanBetOrRaise(ctrl.hero.streetBet + ctrl.hero.stack);
          } else if (i % 3 == 1 && ctrl.canHumanRaise) {
            ctrl.humanBetOrRaise(ctrl.sizingTargetForPotRatio(1.0));
          } else {
            ctrl.humanCheckOrCall();
          }
          steps++;
        }
        expect(ctrl.isFinished, isTrue);
        final totalChips =
            ctrl.players.fold<int>(0, (sum, p) => sum + p.stack);
        expect(totalChips, ctrl.players.length * ctrl.startingStack);
      }
      ctrl.dispose();
    }
  });

  test('BayesianHandAdvisor 後驗分佈歸一化為 1，且 40 手實測 Brier Score 顯著準過隨機基準 0.75', () {
    final ctrl = PokerTrainerController(
      isHeadsUp: false,
      botStepDelay: Duration.zero,
      enablePersistence: false,
      clock: () => DateTime(2026, 12, 29, 4, 0, 0, 100),
    );
    for (var i = 0; i < 40; i++) {
      ctrl.startNewHand(customSeed: 9000 + i);
      var steps = 0;
      while (!ctrl.isFinished && steps < 40) {
        ctrl.humanCheckOrCall();
        steps++;
      }
      final bayes = ctrl.focusedBayesianRange();
      final sumPost = bayes.posteriorProbs.values.fold<double>(0, (a, b) => a + b);
      expect(sumPost, closeTo(1.0, 0.001));
    }
    final cal = ctrl.sessionBayesianCalibration;
    expect(cal.totalEvaluations, greaterThan(20));
    expect(cal.avgBrierScore, lessThan(0.70));
    expect(cal.brierSkillScore, greaterThan(0.05));
    expect(cal.top2Rate, greaterThan(0.55));
    ctrl.dispose();
  });

  group('PokerTrainerStyle 獨立分析與併入打法風格（唔影響日常局一位率／勝率）', () {
    test('analyzePokerTrainerRecords 獨立計 GTO 與進攻傾向，mergePokerTrainerIntoPlayStyle 唔改動日常局名次與勝率', () {
      final records = [
        PokerSavedRecord(
          sessionId: 'pk-1',
          seedLabel: '20261228-180001-001',
          isHeadsUp: false,
          heroPosition: 'BTN',
          heroCardsLabel: 'A♠ K♠',
          boardLabel: 'A♦ 8♠ 3♣ 2♠ 9♥',
          summary: '你贏得底池 80',
          gtoScorePercent: 90,
          savedAt: DateTime(2026, 12, 28, 18, 0),
          promptText: 'prompt1',
          heroWon: true,
          heroBetsOrRaises: 3,
          heroCalls: 1,
          heroFolds: 0,
          heroChecks: 0,
          rangeGuessTotal: 2,
          rangeGuessHits: 2,
          overrideCount: 1,
        ),
        PokerSavedRecord(
          sessionId: 'pk-2',
          seedLabel: '20261228-180501-002',
          isHeadsUp: true,
          heroPosition: 'BB',
          heroCardsLabel: 'Q♥ J♥',
          boardLabel: 'K♦ 7♠ 2♣',
          summary: '對手贏得底池 20',
          gtoScorePercent: 80,
          savedAt: DateTime(2026, 12, 28, 18, 5),
          promptText: 'prompt2',
          heroWon: false,
          heroBetsOrRaises: 1,
          heroCalls: 1,
          heroFolds: 1,
          heroChecks: 1,
          rangeGuessTotal: 1,
          rangeGuessHits: 0,
          overrideCount: 0,
        ),
      ];

      final report = analyzePokerTrainerRecords(records);
      expect(report.totalHands, 2);
      expect(report.wins, 1);
      expect(report.avgGtoScore, 85.0);
      expect(report.aggressionRate, closeTo(4 / 6, 0.001));
      expect(report.rangeGuessAccuracy, closeTo(2 / 3, 0.001));
      expect(report.totalOverrides, 1);

      final base = PlayStyleStats(
        games: 3,
        firsts: 1,
        seconds: 1,
        wins: 2,
        losses: 1,
        evens: 0,
        net: 500,
        winSum: 700,
        lossSum: -200,
        hu: 0,
        zimo: 0,
        chong: 0,
        handCount: 30,
        dealerHands: 0,
        dealerWins: 0,
        recentPlacements: const [1, 2, 4],
      );

      final merged = mergePokerTrainerIntoPlayStyle(base, records);
      // 日常局一位率、二位率、勝率、場數、最近走势、賺蝕 100% 維持不變
      expect(merged.games, 3);
      expect(merged.firsts, 1);
      expect(merged.seconds, 1);
      expect(merged.wins, 2);
      expect(merged.firstRate, base.firstRate);
      expect(merged.secondRate, base.secondRate);
      expect(merged.winRate, base.winRate);
      expect(merged.net, 500);
      expect(merged.recentPlacements, equals(const [1, 2, 4]));
      // 打法風格攻防數值已反映撲克訓練
      expect(merged.styleAttackOverride, isNotNull);
      expect(merged.styleDefenseOverride, isNotNull);
      expect(merged.styleSourceNote, contains('德州 GTO 訓練'));
    });
  });

  test('PokerTrainerController 預設速度為 1100ms（中），cycleBotSpeed 可循環切換速度', () {
    final ctrl = PokerTrainerController(
      isHeadsUp: true,
      enablePersistence: false,
      autoStart: false,
    );
    expect(ctrl.botStepDelay, const Duration(milliseconds: 1100));
    expect(ctrl.speedShortLabel, '中');

    ctrl.cycleBotSpeed();
    expect(ctrl.speedShortLabel, '快');
    expect(ctrl.botStepDelay, const Duration(milliseconds: 450));

    ctrl.cycleBotSpeed();
    expect(ctrl.speedShortLabel, '慢');
    expect(ctrl.botStepDelay, const Duration(milliseconds: 1800));

    ctrl.cycleBotSpeed();
    expect(ctrl.speedShortLabel, '中');
    expect(ctrl.botStepDelay, const Duration(milliseconds: 1100));
    ctrl.dispose();
  });

  group('GTO 基準與評分邏輯修復回歸測試', () {
    test('翻前 BTN 9♦2♥ 面對兩家平跟、SB J♣2♣ 面對開池／4-Bet 一律建議棄牌', () {
      final dummyRange = GtoRangeAdvisor.estimateOpponentRange(
        targetSeat: 1,
        targetName: '阿偉(跟注)',
        position: PokerPosition.posCo,
        archetype: PokerArchetype.station,
        actions: const [],
        board: const [],
        heroHole: [PokerCard.make(7, 2), PokerCard.make(0, 1)], // 9♦ 2♥
      );

      // 第 3 手回歸：BTN 9♦ 2♥ 面對平跟（即使賠率只係 22%），EQR 極低必須建議棄牌
      final hand3 = GtoRangeAdvisor.advise(
        heroHole: [PokerCard.make(7, 2), PokerCard.make(0, 1)],
        board: const [],
        street: PokerStreet.preflop,
        heroPosition: PokerPosition.posBtn,
        pot: 7,
        toCall: 2,
        heroStack: 200,
        opponentRange: dummyRange,
        activePlayersCount: 4,
        streetAggressorsCount: 0,
        streetCallersCount: 2,
      );
      expect(hand3.recommendedAction, PokerActionType.actFold);

      // 第 4 手回歸：SB J♣ 2♣ 面對 CO 開池（1 家加注）同 4-Bet 都應該建議棄牌
      final hand4Open = GtoRangeAdvisor.advise(
        heroHole: [PokerCard.make(9, 3), PokerCard.make(0, 3)], // J♣ 2♣
        board: const [],
        street: PokerStreet.preflop,
        heroPosition: PokerPosition.posSb,
        pot: 8,
        toCall: 4,
        heroStack: 199,
        opponentRange: dummyRange,
        activePlayersCount: 3,
        streetAggressorsCount: 1,
      );
      expect(hand4Open.recommendedAction, PokerActionType.actFold);

      final hand4FourBet = GtoRangeAdvisor.advise(
        heroHole: [PokerCard.make(9, 3), PokerCard.make(0, 3)],
        board: const [],
        street: PokerStreet.preflop,
        heroPosition: PokerPosition.posSb,
        pot: 34,
        toCall: 16,
        heroStack: 192,
        opponentRange: dummyRange,
        activePlayersCount: 2,
        streetAggressorsCount: 2,
      );
      expect(hand4FourBet.recommendedAction, PokerActionType.actFold);
    });

    test('4 人多人底池轉牌面對下注＋平跟、河牌面對下注＋加注，純 A-high 必棄且多人 MDF 低於單挑', () {
      final heroHole = [PokerCard.make(12, 3), PokerCard.make(10, 3)]; // A♣ Q♣
      final turnBoard = [
        PokerCard.make(5, 0), // 7♠
        PokerCard.make(1, 1), // 3♥
        PokerCard.make(6, 1), // 8♥
        PokerCard.make(0, 0), // 2♠
      ];
      final riverBoard = [...turnBoard, PokerCard.make(3, 2)]; // 5♦
      final range = GtoRangeAdvisor.estimateOpponentRange(
        targetSeat: 1,
        targetName: '阿欣(TAG)',
        position: PokerPosition.posSb,
        archetype: PokerArchetype.tightAgg,
        actions: const [],
        board: turnBoard,
        heroHole: heroHole,
      );

      final huTurn = GtoRangeAdvisor.advise(
        heroHole: heroHole,
        board: turnBoard,
        street: PokerStreet.turn,
        heroPosition: PokerPosition.posCo,
        pot: 33,
        toCall: 13,
        heroStack: 180,
        opponentRange: range,
        activePlayersCount: 2,
        streetAggressorsCount: 1,
        streetCallersCount: 0,
      );
      final multiTurn = GtoRangeAdvisor.advise(
        heroHole: heroHole,
        board: turnBoard,
        street: PokerStreet.turn,
        heroPosition: PokerPosition.posCo,
        pot: 46,
        toCall: 13,
        heroStack: 180,
        opponentRange: range,
        activePlayersCount: 4,
        streetAggressorsCount: 1,
        streetCallersCount: 1,
      );
      expect(multiTurn.recommendedAction, PokerActionType.actFold);
      expect(multiTurn.mdfPercent, lessThan(huTurn.mdfPercent));

      final multiRiver = GtoRangeAdvisor.advise(
        heroHole: heroHole,
        board: riverBoard,
        street: PokerStreet.river,
        heroPosition: PokerPosition.posCo,
        pot: 210,
        toCall: 129,
        heroStack: 160,
        opponentRange: range,
        activePlayersCount: 4,
        streetAggressorsCount: 2,
        streetCallersCount: 0,
      );
      expect(multiRiver.recommendedAction, PokerActionType.actFold);
    });

    test('SPR < 0.25 時 sizingTargetForPotRatio 自動收口為全下，避免留細碎死籌碼', () {
      final ctrl = PokerTrainerController(
        isHeadsUp: true,
        botStepDelay: Duration.zero,
        enablePersistence: false,
        clock: () => DateTime(2026, 12, 29, 19, 20, 0, 100),
      );
      ctrl.pot = 87;
      ctrl.currentBet = 65;
      ctrl.minRaise = 65;
      ctrl.hero.streetBet = 0;
      ctrl.hero.stack = 167;
      // 原本會加注到 137 僅留 30（< 25% 結果底池），修復後應直接全下 167
      expect(ctrl.sizingTargetForPotRatio(0.66), 167);
      ctrl.dispose();
    });
  });
}
