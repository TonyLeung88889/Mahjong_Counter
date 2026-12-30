import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/screens/trainer_screen.dart';
import 'package:mahjong_counter/stats/play_style.dart';
import 'package:mahjong_counter/stats/trainer_play_style.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/trainer/bot_ai.dart';
import 'package:mahjong_counter/trainer/discard_reader.dart';
import 'package:mahjong_counter/trainer/hand_evaluator.dart';
import 'package:mahjong_counter/trainer/mahjong_tile.dart';
import 'package:mahjong_counter/trainer/trainer_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('HandEvaluator 港麻胡牌、聽牌形與番數', () {
    test('清一色兩面聽：萬子 123 456 789 22 56 聽四萬／七萬（兩面 7+ 番）', () {
      // 0=1m .. 8=9m
      final closed = [0, 1, 2, 3, 4, 5, 6, 7, 8, 1, 1, 4, 5];
      final waits = HandEvaluator.findWaits(
        closedTiles: closed,
        melds: const [],
        seatWind: 0,
        minFaan: 3,
      );
      final tiles = waits.map((w) => w.tile).toSet();
      expect(tiles, containsAll([3, 6])); // 4m, 7m
      final w4 = waits.firstWhere((w) => w.tile == 3);
      expect(w4.shape, WaitShape.ryanmen);
      expect(w4.faan, greaterThanOrEqualTo(7));
      expect(w4.yakuNames, contains('清一色'));
    });

    test('混一色單釣番子：副露碰中 + 萬子順子刻子，單釣白板（3+ 番）', () {
      // 副露：碰中 (31)
      final melds = const [
        Meld(type: MeldType.pong, tiles: [31, 31, 31]),
      ];
      // 暗牌：123m, 456m, 777m, 單釣白 (33)
      final closed = [0, 1, 2, 3, 4, 5, 6, 6, 6, 33];
      final waits = HandEvaluator.findWaits(
        closedTiles: closed,
        melds: melds,
        seatWind: 0,
        minFaan: 3,
      );
      expect(waits.length, 1);
      expect(waits.first.tile, 33);
      expect(waits.first.shape, WaitShape.tanki);
      expect(waits.first.yakuNames, contains('混一色'));
      expect(waits.first.faan, greaterThanOrEqualTo(4)); // 混一色3 + 中刻1
    });
  });

  group('BotAi 多一飛優先與轉張原則', () {
    test('叫糊時選擇剩餘飛數較多嘅兩面聽而非少飛單釣', () {
      // 14 張萬子手牌：123m 456m 777m 22m 56m + 9m
      // 打 9m → 聽 4m/7m（兩面，最多 5 飛）
      final closed = [0, 1, 2, 3, 4, 5, 6, 6, 6, 1, 1, 4, 5, 8];
      final visible = MahjongTile.toCounts(closed);
      final decision = BotAi.chooseDiscard(
        closedTiles: closed,
        melds: const [],
        visibleCounts: visible,
        seatWind: 1,
        minFaan: 3,
      );
      expect(decision.discardTile, 8); // 打 9m
      expect(decision.waitsAfter.map((w) => w.tile), containsAll([3, 6]));
      expect(decision.liveOutsAfter, greaterThan(0));
      expect(decision.reason, contains('叫糊'));
    });
  });

  group('DiscardReader 公開牌河讀牌與機率推算', () {
    test('連切萬子與筒子、零切索子且副露全為索子 → 偵測索子染手並輸出總和 100% 機率', () {
      final discards = [0, 2, 5, 9, 12, 16]; // 萬與筒
      final melds = const [
        Meld(type: MeldType.pong, tiles: [18, 18, 18]), // 碰一索
      ];
      final visible = MahjongTile.toCounts([...discards, 18, 18, 18]);
      final analysis = DiscardReader.analyzeOpponent(
        seat: 1,
        playerName: '下家 AI',
        discards: discards,
        melds: melds,
        visibleCounts: visible,
      );
      expect(analysis.targetSuit, TileSuit.suo);
      expect(analysis.suspectedStyle, contains('索子'));
      expect(analysis.waitEstimates, isNotEmpty);
      final sumPct =
          analysis.waitEstimates.fold<int>(0, (s, b) => s + b.percent);
      expect(sumPct, 100);
    });
  });

  group('TrainerController 日期時間秒數種子碼、三家 AI 輪流打牌與存檔續玩', () {
    test('不同秒數產生唔同種子碼與唔同派牌順序，同種子則可精準重現', () {
      var now = DateTime(2026, 12, 28, 15, 20, 1, 123);
      final c1 = TrainerController(
        botStepDelay: Duration.zero,
        clock: () => now,
      );
      expect(c1.seedLabel, '20261228-152001-123');
      final wall1 = List<int>.from(c1.wall);

      now = DateTime(2026, 12, 28, 15, 20, 2, 123);
      final c2 = TrainerController(
        botStepDelay: Duration.zero,
        clock: () => now,
      );
      expect(c2.seedLabel, '20261228-152002-123');
      expect(c2.wall, isNot(equals(wall1)));

      // 同一個 seedInt 可完全重現同一副牌牆
      c2.startNewHand(customSeed: c1.seedInt, customSeedLabel: c1.seedLabel);
      expect(c2.wall, equals(wall1));

      c1.dispose();
      c2.dispose();
    });

    test('玩家打牌後，下家、對家、上家 AI 會順序打牌並回到玩家第 2 巡', () async {
      final ctrl = TrainerController(
        botStepDelay: Duration.zero,
        clock: () => DateTime(2026, 12, 28, 16, 0, 1, 100),
      );
      expect(ctrl.waitingForHumanDiscard, isTrue);
      ctrl.discardHumanTile(ctrl.human.closedTiles.first);

      // 如中途有搶牌提示就按過，直至輪返自己第 2 巡
      for (var guard = 0; guard < 10 && ctrl.turnNumber < 2 && !ctrl.isFinished; guard++) {
        await Future<void>.delayed(Duration.zero);
        if (ctrl.pendingClaim != null) {
          ctrl.passHumanClaim();
        }
      }

      expect(ctrl.turnNumber, greaterThanOrEqualTo(2));
      expect(ctrl.players[1].discards, isNotEmpty);
      expect(ctrl.players[2].discards, isNotEmpty);
      expect(ctrl.players[3].discards, isNotEmpty);
      expect(ctrl.waitingForHumanDiscard, isTrue);
      ctrl.dispose();
    });

    test('saveNow / loadSavedRecords / resumeSavedRecord 可完整還原場次狀態', () async {
      final ctrl = TrainerController(
        botStepDelay: Duration.zero,
        clock: () => DateTime(2026, 12, 28, 16, 5, 10, 200),
      );
      ctrl.discardHumanTile(ctrl.human.closedTiles.first);
      for (var guard = 0; guard < 10 && ctrl.turnNumber < 2 && !ctrl.isFinished; guard++) {
        await Future<void>.delayed(Duration.zero);
        if (ctrl.pendingClaim != null) {
          ctrl.passHumanClaim();
        }
      }
      await ctrl.saveNow();

      final saved = await TrainerController.loadSavedRecords();
      expect(saved.length, 1);
      final rec = saved.first;
      expect(rec.sessionId, ctrl.sessionId);
      expect(rec.seedLabel, '20261228-160510-200');
      expect(rec.turnNumber, ctrl.turnNumber);

      final restored = TrainerController(
        botStepDelay: Duration.zero,
        autoStart: false,
      );
      restored.resumeSavedRecord(rec);
      expect(restored.sessionId, ctrl.sessionId);
      expect(restored.turnNumber, ctrl.turnNumber);
      expect(restored.players[0].discards, equals(ctrl.players[0].discards));
      expect(restored.players[2].discards, equals(ctrl.players[2].discards));

      ctrl.dispose();
      restored.dispose();
    });
  });

  group('TrainerPlayStyle 個人出牌風格分析與併入戰績', () {
    test('analyzeTrainerRecords 計算勝率、染手傾向與稱號，mergeTrainerIntoPlayStyle 唔影響真實 net', () {
      final finishedRecord = TrainerSavedRecord(
        sessionId: 'tr-test-1',
        seedLabel: '20261228-161000-000',
        seedInt: 42,
        minFaan: 3,
        turnNumber: 8,
        isFinished: true,
        summary: '你自摸 五萬（7 番）',
        savedAt: DateTime(2026, 12, 28, 16, 10),
        rawJson: {
          'sessionId': 'tr-test-1',
          'outcome': {
            'isDraw': false,
            'winnerSeat': 0,
            'loserSeat': null,
            'winTile': 4,
            'selfDraw': true,
            'score': {
              'faan': 7,
              'yakuNames': ['清一色'],
            },
          },
          'players': [
            {
              'seat': 0,
              'closedTiles': [0, 1, 2, 3, 4, 5, 6, 7, 8, 1, 1, 4, 5, 4],
              'melds': [],
              'discards': [9, 10, 18, 27, 31],
            },
          ],
          'milestones': [
            {'seat': 0, 'isFirstTenpai': true, 'turnNumber': 6},
          ],
        },
      );

      final report = analyzeTrainerRecords([finishedRecord]);
      expect(report.finishedHands, 1);
      expect(report.wins, 1);
      expect(report.zimoWins, 1);
      expect(report.avgWinFaan, 7.0);
      expect(report.tenpaiHands, 1);
      expect(report.avgTenpaiTurn, 6.0);
      expect(report.flushAttemptRate, 1.0);
      expect(report.styleLabel, '大牌染手型');

      final base = PlayStyleStats(
        games: 2,
        firsts: 1,
        seconds: 0,
        wins: 1,
        losses: 1,
        evens: 0,
        net: 250,
        winSum: 400,
        lossSum: 150,
        hu: 3,
        zimo: 1,
        chong: 2,
        handCount: 16,
        dealerHands: 4,
        dealerWins: 1,
        recentPlacements: const [1, 3],
      );
      final merged = mergeTrainerIntoPlayStyle(base, [finishedRecord]);
      // 嚴格與日常局分開：一位率、二位率、勝率、場數、最近走势、真實 net、自摸/出銃全數保持日常局原值
      expect(merged.games, base.games);
      expect(merged.firsts, base.firsts);
      expect(merged.seconds, base.seconds);
      expect(merged.wins, base.wins);
      expect(merged.firstRate, base.firstRate);
      expect(merged.winRate, base.winRate);
      expect(merged.recentPlacements, equals(base.recentPlacements));
      expect(merged.hu, base.hu);
      expect(merged.zimo, base.zimo);
      expect(merged.net, 250);
      // 只有攻防打法風格會反映 AI 訓練
      expect(merged.styleAttackOverride, isNotNull);
      expect(merged.styleDefenseOverride, isNotNull);
      expect(merged.styleSourceNote, contains('僅計日常局'));
    });
  });

  group('暗槓、加槓、明槓與讀場避撞上家 AI', () {
    test('暗槓保留門前清且計入刻子，槓上開花額外 +1 番', () {
      // 暗槓紅中(31) + 暗牌 123m 456m 777m 22m
      final melds = const [
        Meld(type: MeldType.concealedKong, tiles: [31, 31, 31, 31]),
      ];
      final closed = [0, 1, 2, 3, 4, 5, 6, 6, 6, 1, 1];
      final score = HandEvaluator.evaluateHkFaan(
        closedCounts: MahjongTile.toCounts(closed),
        melds: melds,
        winTile: 1,
        selfDraw: true,
        seatWind: 0,
        kongDraw: true,
      );
      expect(score.yakuNames, contains('門前清'));
      expect(score.yakuNames, contains('混一色'));
      expect(score.yakuNames, contains('中刻'));
      expect(score.yakuNames, contains('槓上開花'));
      expect(score.faan, greaterThanOrEqualTo(7));
    });

    test('上家疑似做索子時：普通手牌主動避撞改做筒子；多索子則硬撞；多對子則靠碰照做', () {
      // 上家（seat 0）打咗好多萬同筒，零切索 -> 推斷上家做索子
      final ctxForSeat1 = BotTableContext(
        mySeat: 1,
        allDiscards: const [
          [0, 2, 5, 9, 12], // 上家（seat 0）：打萬同筒，疑似做索子
          [],
          [],
          [],
        ],
        allMelds: const [[], [], [], []],
      );

      // 情況 A：5 張索子 + 4 張筒子 + 3 張番子 + 2 張萬子（對子唔多）-> 應避撞上家改做筒子
      final handPivot = [18, 19, 20, 22, 23, 9, 10, 11, 13, 27, 31, 32, 0, 1];
      final planPivot = BotAi.decidePlan(
        closedTiles: handPivot,
        melds: const [],
        seatWind: 1,
        tableContext: ctxForSeat1,
      );
      expect(planPivot.targetSuit, TileSuit.tong);
      expect(planPivot.tableNote, contains('避撞'));

      // 情況 B：手頭上有 8 張索子 -> 硬撞索子
      final handClash = [18, 19, 20, 21, 22, 23, 24, 25, 9, 10, 27, 31, 0, 1];
      final planClash = BotAi.decidePlan(
        closedTiles: handClash,
        melds: const [],
        seatWind: 1,
        tableContext: ctxForSeat1,
      );
      expect(planClash.targetSuit, TileSuit.suo);
      expect(planClash.tableNote, contains('硬撞'));

      // 情況 C：手頭上有 5 張索子但多對子（2 對索子 + 2 對番子 = 4 組對子）-> 靠碰唔靠上，照做不避
      final handPairs = [18, 18, 22, 22, 24, 31, 31, 32, 32, 9, 10, 11, 0, 1];
      final planPairs = BotAi.decidePlan(
        closedTiles: handPairs,
        melds: const [],
        seatWind: 1,
        tableContext: ctxForSeat1,
      );
      expect(planPairs.tableNote, contains('靠碰'));
    });

    test('玩家宣告暗槓會扣 4 張、新增暗槓副露、從牌牆補牌，並可匯出 AI 分析文字', () {
      final ctrl = TrainerController(
        botStepDelay: Duration.zero,
        enablePersistence: false,
        clock: () => DateTime(2026, 12, 28, 16, 20, 5, 100),
      );
      // 強制塞入 4 張紅中(31) 模擬可暗槓起手
      ctrl.human.closedTiles
        ..clear()
        ..addAll([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 31, 31, 31, 31]);
      ctrl.waitingForHumanDiscard = true;

      expect(ctrl.humanConcealedKongTiles, contains(31));
      final wallBefore = ctrl.wallRemaining;
      ctrl.declareHumanConcealedKong(31);

      expect(ctrl.human.melds.length, 1);
      expect(ctrl.human.melds.first.type, MeldType.concealedKong);
      expect(ctrl.wallRemaining, wallBefore - 1);
      expect(ctrl.waitingForHumanDiscard, isTrue);

      final prompt = ctrl.buildAiAnalysisPrompt();
      expect(prompt, contains('香港麻雀'));
      expect(prompt, contains(ctrl.seedLabel));
      expect(prompt, contains('暗槓'));
      ctrl.dispose();
    });

    test('做混一色時會果斷拆走雜色順子，唔會為留雜色順子而切走目標花色', () {
      // 還原下家 AI 場景：碰咗一萬，手上有萬子＋番子＋二三四筒（雜色順子）
      final melds = const [
        Meld(type: MeldType.pong, tiles: [0, 0, 0]),
      ];
      final closed = [1, 5, 6, 6, 10, 11, 12, 31, 31, 33, 33]; // 二萬六萬七萬七萬 + 二三四筒 + 中中白白
      final decision = BotAi.chooseDiscard(
        closedTiles: closed,
        melds: melds,
        visibleCounts: MahjongTile.toCounts(closed),
        seatWind: 1,
        minFaan: 3,
      );
      expect(decision.plan.strategy, BotStrategy.halfFlush);
      expect(decision.plan.targetSuit, TileSuit.wan);
      expect(MahjongTile.suitOf(decision.discardTile), TileSuit.tong);
    });

    test('七八八九萬聽八萬正確判為單釣而非嵌張', () {
      // [上:345m] + 123m + 7889m + 中中中 -> 聽八萬（單釣）
      final melds = const [
        Meld(type: MeldType.chow, tiles: [2, 3, 4]),
      ];
      final closed = [0, 1, 2, 6, 7, 7, 8, 31, 31, 31];
      final waits = HandEvaluator.findWaits(
        closedTiles: closed,
        melds: melds,
        seatWind: 0,
        minFaan: 3,
      );
      expect(waits.length, 1);
      expect(waits.first.tile, 7); // 八萬
      expect(waits.first.shape, WaitShape.tanki);
    });
  });

  group('門清開關、花牌計番與花糊（八仙過海／七搶一）', () {
    test('關閉門清時唔計門前清 +1 番，開啟時計 +1 番', () {
      final closed = [0, 1, 2, 3, 4, 5, 6, 6, 6, 31, 31, 31, 1, 1];
      final counts = MahjongTile.toCounts(closed);

      final withMenQing = HandEvaluator.evaluateHkFaan(
        closedCounts: counts,
        melds: const [],
        winTile: 1,
        selfDraw: false,
        seatWind: 0,
        countMenQing: true,
      );
      final withoutMenQing = HandEvaluator.evaluateHkFaan(
        closedCounts: counts,
        melds: const [],
        winTile: 1,
        selfDraw: false,
        seatWind: 0,
        countMenQing: false,
      );

      expect(withMenQing.yakuNames, contains('門前清'));
      expect(withoutMenQing.yakuNames, isNot(contains('門前清')));
      expect(withMenQing.faan - withoutMenQing.faan, 1);
    });

    test('花牌計番：無花 +1、正花 +1（按座次）、一台花（四季／四君子）+2', () {
      final closed = [0, 1, 2, 3, 4, 5, 6, 6, 6, 31, 31, 31, 1, 1];
      final counts = MahjongTile.toCounts(closed);

      final noFlower = HandEvaluator.evaluateHkFaan(
        closedCounts: counts,
        melds: const [],
        winTile: 1,
        selfDraw: false,
        seatWind: 0, // 東位正花 = 春(34)、梅(38)
        useFlowers: true,
        flowers: const [],
      );
      expect(noFlower.yakuNames, contains('無花'));

      final seatFlowers = HandEvaluator.evaluateHkFaan(
        closedCounts: counts,
        melds: const [],
        winTile: 1,
        selfDraw: false,
        seatWind: 0,
        useFlowers: true,
        flowers: const [34, 38], // 春、梅（雙正花）
      );
      expect(seatFlowers.yakuNames, containsAll(['正花（春）', '正花（梅）']));
      expect(seatFlowers.faan, noFlower.faan + 1); // +2 正花 vs +1 無花

      final fullSeasons = HandEvaluator.evaluateHkFaan(
        closedCounts: counts,
        melds: const [],
        winTile: 1,
        selfDraw: false,
        seatWind: 0,
        useFlowers: true,
        flowers: const [34, 35, 36, 37], // 春夏秋冬 = 一台花 +2（不重複加正花春）
      );
      expect(fullSeasons.yakuNames, contains('一台花（四季）'));
      expect(fullSeasons.faan, noFlower.faan + 1);
    });

    test('開啟花牌時牌牆為 144 張，開局與摸牌自動補花，手牌唔會留有花牌', () {
      final ctrl = TrainerController(
        botStepDelay: Duration.zero,
        enablePersistence: false,
        useFlowers: true,
        clock: () => DateTime(2026, 12, 28, 16, 40, 1, 100),
      );
      expect(ctrl.wall.length, 144);
      for (final p in ctrl.players) {
        expect(p.closedTiles.any(MahjongTile.isFlower), isFalse);
      }
      ctrl.dispose();
    });

    test('花糊：摸齊八隻花觸發八仙過海（8 番自摸）；集齊七隻花遇他家拎第八隻花觸發七搶一（8 番）', () {
      // 測試八仙過海
      final c1 = TrainerController(
        botStepDelay: Duration.zero,
        enablePersistence: false,
        useFlowers: true,
        clock: () => DateTime(2026, 12, 28, 16, 45, 1, 100),
      );
      c1.players[0].flowers
        ..clear()
        ..addAll([34, 35, 36, 37, 38, 39, 40]); // 已有 7 隻花
      c1.players[1].flowers.clear();
      c1.players[2].flowers.clear();
      c1.players[3].flowers.clear();
      c1.wall[c1.wallCursor] = 41; // 第 8 隻花（竹）
      c1.human.closedTiles
        ..clear()
        ..addAll([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 31, 31, 31, 31]);
      c1.waitingForHumanDiscard = true;
      c1.declareHumanConcealedKong(31);

      expect(c1.isFinished, isTrue);
      expect(c1.outcome!.winnerSeat, 0);
      expect(c1.outcome!.selfDraw, isTrue);
      expect(c1.outcome!.score!.faan, 8);
      expect(c1.outcome!.score!.yakuNames, contains('花糊（八仙過海）'));
      c1.dispose();

      // 測試七搶一：自家有 7 隻花，下家 AI 摸到第 8 隻花 -> 自家七搶一食糊 8 番
      final c2 = TrainerController(
        botStepDelay: Duration.zero,
        enablePersistence: false,
        useFlowers: true,
        clock: () => DateTime(2026, 12, 28, 16, 45, 2, 100),
      );
      c2.players[0].flowers
        ..clear()
        ..addAll([34, 35, 36, 37, 38, 39, 40]);
      c2.players[1].flowers.clear();
      c2.players[2].flowers.clear();
      c2.players[3].flowers.clear();
      c2.wall[c2.wallCursor] = 41; // 第 8 隻花（竹）
      c2.human.closedTiles
        ..clear()
        ..addAll([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 27, 30]);
      c2.players[1].closedTiles
        ..clear()
        ..addAll([1, 2, 4, 5, 7, 8, 12, 13, 15, 16, 19, 20, 22]);
      c2.players[2].closedTiles
        ..clear()
        ..addAll([1, 2, 4, 5, 7, 8, 12, 13, 15, 16, 19, 20, 22]);
      c2.players[3].closedTiles
        ..clear()
        ..addAll([1, 2, 4, 5, 7, 8, 12, 13, 15, 16, 19, 20, 22]);
      c2.waitingForHumanDiscard = true;
      c2.discardHumanTile(30); // 打北風，下家 AI 直接摸到竹(41)

      expect(c2.isFinished, isTrue);
      expect(c2.outcome!.winnerSeat, 0);
      expect(c2.outcome!.loserSeat, 1);
      expect(c2.outcome!.selfDraw, isFalse);
      expect(c2.outcome!.score!.faan, 8);
      expect(c2.outcome!.score!.yakuNames, contains('花糊（七搶一）'));

      final batchPrompt = TrainerController.buildAllRecordsAiPrompt([
        TrainerSavedRecord.fromStateJson(c1.toStateJson()),
        TrainerSavedRecord.fromStateJson(c2.toStateJson()),
      ]);
      expect(batchPrompt, contains('所有 2 場'));
      expect(batchPrompt, contains('八仙過海'));
      expect(batchPrompt, contains('七搶一'));
      c2.dispose();
    });
  });

  test('助手模式建議與玩家自訂判斷筆記可寫入存檔、還原並匯出至單場及批次 AI 提示', () async {
    final ctrl = TrainerController(
      botStepDelay: Duration.zero,
      clock: () => DateTime(2026, 12, 28, 17, 30, 1, 100),
    );
    final hint = ctrl.getHumanAssistantHint();
    expect(hint, isNotNull);
    expect(hint!.recommendedTile, isNotNull);
    expect(hint.rangeGuidance, isNotEmpty);

    ctrl.recordHumanOverrideNote(
      recommendedTile: hint.recommendedTile,
      recommendedAction: hint.recommendedLabel,
      recommendedReason: hint.bestMoveReason,
      chosenAction: '打出 ${MahjongTile.nameOf(ctrl.human.closedTiles.first)}',
      userReason: '想保留門清同防下家筒子混一色',
    );
    await ctrl.saveNow();

    final prompt = ctrl.buildAiAnalysisPrompt();
    expect(prompt, contains('玩家自訂判斷 vs 助手建議'));
    expect(prompt, contains('想保留門清同防下家筒子混一色'));

    final saved = await TrainerController.loadSavedRecords();
    final batch = TrainerController.buildAllRecordsAiPrompt(saved);
    expect(batch, contains('想保留門清同防下家筒子混一色'));
    ctrl.dispose();
  });

  testWidgets('TrainerScreen 喺窄屏 360x640 零溢出，並支援助手模式開關與公開讀牌提示', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: buildTheme(), home: const TrainerScreen()),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('港麻讀牌訓練'), findsOneWidget);
    expect(find.byKey(const Key('trainer-seed-chip')), findsOneWidget);
    expect(find.byKey(const Key('trainer-history')), findsOneWidget);
    expect(find.byKey(const Key('trainer-assistant-toggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('human-tile-0')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 開啟助手模式，驗證零溢出並顯示引導條
    await tester.tap(find.byKey(const Key('trainer-assistant-toggle')));
    await tester.pump();
    expect(find.byKey(const Key('trainer-assistant-strip')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('trainer-live-reading')));
    await tester.pumpAndSettle();
    expect(find.text('即時公開資訊讀牌提示'), findsOneWidget);
  });

  group('十番一百籌碼帳本、數牌器（絕張/已斷）與 AI 速度控制', () {
    test('十番一百結算金額：10番食糊 +100、自摸 +150、對家自摸 -50、出銃 -100、流局 0', () {
      const s10 = HkHandScore(faan: 10, yakuNames: ['清一色']);
      expect(
        TrainerController.humanDeltaForOutcome(
          const HandOutcome(
            isDraw: false,
            winnerSeat: 0,
            loserSeat: 1,
            winTile: 0,
            selfDraw: false,
            score: s10,
          ),
        ),
        100,
      );
      expect(
        TrainerController.humanDeltaForOutcome(
          const HandOutcome(
            isDraw: false,
            winnerSeat: 0,
            winTile: 0,
            selfDraw: true,
            score: s10,
          ),
        ),
        150,
      );
      expect(
        TrainerController.humanDeltaForOutcome(
          const HandOutcome(
            isDraw: false,
            winnerSeat: 2,
            winTile: 0,
            selfDraw: true,
            score: s10,
          ),
        ),
        -50,
      );
      expect(
        TrainerController.humanDeltaForOutcome(
          const HandOutcome(
            isDraw: false,
            winnerSeat: 1,
            loserSeat: 0,
            winTile: 0,
            selfDraw: false,
            score: s10,
          ),
        ),
        -100,
      );
      expect(
        TrainerController.humanDeltaForOutcome(
          const HandOutcome(isDraw: true),
        ),
        0,
      );
    });

    test('tileCounterSnapshot 只計公開牌河＋明副露＋自家手牌，絕無偷睇對手暗牌，並準確標記絕張與已斷', () {
      final ctrl = TrainerController(
        botStepDelay: Duration.zero,
        enablePersistence: false,
        clock: () => DateTime(2026, 12, 29, 10, 0, 0, 100),
      );
      for (final p in ctrl.players) {
        p.closedTiles.clear();
        p.discards.clear();
        p.melds.clear();
      }
      // 自家手持 1 張一萬(0)，牌河再見 2 張一萬(0) -> 已現 3 張，剩 1 張（絕張）
      // 明副露碰二萬(1) + 牌河 1 張二萬(1) -> 已現 4 張，剩 0 張（已斷）
      // 對手暗牌放 4 張三萬(2) -> 唔可以計入 seenCounts，剩餘必須仲係 4 張
      ctrl.players[0].closedTiles.add(0);
      ctrl.players[1].discards.addAll([0, 0, 1]);
      ctrl.players[2].melds.add(const Meld(type: MeldType.pong, tiles: [1, 1, 1]));
      ctrl.players[3].closedTiles.addAll([2, 2, 2, 2]);

      final snap = ctrl.tileCounterSnapshot();
      expect(snap.seenCounts[0], 3);
      expect(snap.remainingCounts[0], 1);
      expect(snap.lastTiles, contains(0));

      expect(snap.seenCounts[1], 4);
      expect(snap.remainingCounts[1], 0);
      expect(snap.exhaustedTiles, contains(1));

      expect(snap.seenCounts[2], 0);
      expect(snap.remainingCounts[2], 4);
      ctrl.dispose();
    });

    test('預設 AI 速度為 1100ms（中），cycleBotSpeed 可循環切換中／慢／快', () {
      final ctrl = TrainerController(
        enablePersistence: false,
        autoStart: false,
      );
      expect(ctrl.botStepDelay, const Duration(milliseconds: 1100));
      expect(ctrl.speedShortLabel, '中');

      ctrl.cycleBotSpeed();
      expect(ctrl.speedShortLabel, '慢');
      expect(ctrl.botStepDelay, const Duration(milliseconds: 1800));

      ctrl.cycleBotSpeed();
      expect(ctrl.speedShortLabel, '快');
      expect(ctrl.botStepDelay, const Duration(milliseconds: 450));

      ctrl.cycleBotSpeed();
      expect(ctrl.speedShortLabel, '中');
      expect(ctrl.botStepDelay, const Duration(milliseconds: 1100));
      ctrl.dispose();
    });
  });
}
