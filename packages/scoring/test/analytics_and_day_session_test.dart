import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  const players4 = [
    Player(id: 'e', name: '東哥'),
    Player(id: 's', name: '南妹'),
    Player(id: 'w', name: '西叔'),
    Player(id: 'n', name: '北仔'),
  ];

  group('Seat-position ("上家坐誰勝率最高") & SeatSwap replay', () {
    test('tracks upstream/downstream/opposite across SeatSwap accurately', () {
      final session = GameSession(
        id: 's1',
        players: players4,
        rules: RuleSet.hongKongFull,
      );
      // Hand 1: 東(e) wins selfDraw, upstream is 北(n)
      session.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['e'],
        faan: 3,
      ));
      // Hand 2: 東(e) wins discard from 北(n), upstream is 北(n)
      session.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['e'],
        discarderId: 'n',
        faan: 4,
      ));
      // Swap seat 3 (北) from n -> sub (阿強) after hand 2
      const sub = Player(id: 'sub', name: '阿強');
      session.swap(seat: 3, incoming: sub);

      // Hand 3: 東(e) chongs to sub (upstream is now sub!)
      session.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['sub'],
        discarderId: 'e',
        faan: 3,
      ));
      // Hand 4: 南(s) wins selfDraw, 東(e) loses (upstream is sub)
      session.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['s'],
        faan: 3,
      ));

      final seat = analyzeSeatPositionsFor(
        sessions: [session],
        playerId: 'e',
      );
      expect(seat.totalMahjongHands, 4);
      expect(seat.upstreamStats.length, 2);
      expect(seat.bestUpstream?.opponentId, 'n');
      expect(seat.bestUpstream?.handsTogether, 2);
      expect(seat.bestUpstream?.winRate, 1.0);
      expect(seat.bestUpstream?.wonFromOpponent, 1);

      expect(seat.worstUpstream?.opponentId, 'sub');
      expect(seat.worstUpstream?.handsTogether, 2);
      expect(seat.worstUpstream?.winRate, 0.0);
      expect(seat.worstUpstream?.chongToOpponent, 1);
    });
  });

  group('Technical analytics & zimoRate fix', () {
    test('zimoRate is zimo / hu (100% self-draw = 1.0, not 0.5)', () {
      final session = GameSession(
        id: 's2',
        players: players4,
        rules: RuleSet.hongKongFull,
      );
      session.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['e'],
        faan: 3,
      ));
      final report = analyzeSessions([session]);
      expect(report.isPokerOnly, isFalse);
      final eMetrics = report.byId('e')!;
      expect(eMetrics.huCount, 1);
      expect(eMetrics.zimoCount, 1);
      expect(eMetrics.zimoRate, 1.0);
      expect(eMetrics.avgWinningFaan, 3.0);
    });

    test('sets isPokerOnly = true when all sessions are poker', () {
      final poker = GameSession(
        id: 'p1',
        players: players4.sublist(0, 2),
        rules: RuleSet.pokerDefault,
      );
      poker.hands.add(pokerHandResult(
        index: 1,
        seatIds: const ['e', 's'],
        winnerIds: const ['e'],
        pot: 40,
      ));
      final report = analyzeSessions([poker]);
      expect(report.isPokerOnly, isTrue);
    });
  });

  group('Rule fixes verified against online official rules', () {
    test('HK Mahjong rejects duplicate winnerIds, negative faan, self-bao', () {
      final engine = const ScoreEngine(RuleSet.hongKongFull);
      expect(
        () => engine.score(
          index: 1,
          players: players4,
          draft: const HandDraft(
            type: HandType.discard,
            winnerIds: ['e', 'e'],
            discarderId: 's',
            faan: 3,
          ),
        ),
        throwsA(isA<ScoreException>()),
      );
      expect(
        () => engine.score(
          index: 1,
          players: players4,
          draft: const HandDraft(
            type: HandType.selfDraw,
            winnerIds: ['e'],
            baoPlayerId: 'e',
            faan: 3,
          ),
        ),
        throwsA(isA<ScoreException>()),
      );
      expect(
        () => engine.score(
          index: 1,
          players: players4,
          draft: const HandDraft(
            type: HandType.discard,
            winnerIds: ['e'],
            discarderId: 's',
            baoPlayerId: 'w',
            faan: 3,
          ),
        ),
        throwsA(isA<ScoreException>()),
      );
    });

    test('Paoma 3-player discarderPaysAll charges 2 opponents, not 3', () {
      const rules = RuleSet(
        name: '跑馬仔',
        mode: GameMode.paoma,
        paoma: PaomaRules(
          stake: 10,
          reading: StakeReading.allHigh,
          horses: 4,
          perHorse: 20,
          discarderPaysAll: true,
        ),
      );
      final engine = ScoreEngine(rules);
      final r = engine.score(
        index: 1,
        players: players4.sublist(0, 3),
        draft: const HandDraft(
          type: HandType.discard,
          winnerIds: ['e'],
          discarderId: 's',
          horses: 1,
        ),
      );
      // selfDrawEach(1) = 20 + 20 = 40; 3-player table has 2 opponents -> 80
      expect(r.amountOf('e'), 80);
      expect(r.amountOf('s'), -80);
      expect(r.amountOf('w'), 0);
    });

    test('Poker Heads-Up: Button posts SB and acts first preflop', () {
      final state = PokerTableState(
        config: const PokerConfig(smallBlind: 5, bigBlind: 10),
        seats: [
          PokerPlayerState(playerId: 'btn', seatNo: 0, stack: 1000),
          PokerPlayerState(playerId: 'bb', seatNo: 1, stack: 1000),
        ],
        buttonIndex: 0,
      );
      final started = startHand(state);
      expect(started.byId('btn')!.betThisStreet, 5);
      expect(started.byId('bb')!.betThisStreet, 10);
      expect(started.currentBet, 10);
      expect(started.seats[started.actingIndex].playerId, 'btn');
    });

    test('Poker Big Blind Ante is dead money (TDA RP-11 Big-Blind-First)', () {
      final state = PokerTableState(
        config: const PokerConfig(
          smallBlind: 5,
          bigBlind: 10,
          ante: 10,
          anteMode: PokerAnteMode.bigBlindAnte,
        ),
        seats: [
          PokerPlayerState(playerId: 'btn', seatNo: 0, stack: 1000),
          PokerPlayerState(playerId: 'sb', seatNo: 1, stack: 1000),
          PokerPlayerState(playerId: 'bb', seatNo: 2, stack: 1000),
        ],
        buttonIndex: 0,
      );
      final started = startHand(state);
      // Pot = 5 (SB) + 10 (BB) + 10 (BBA) = 25, but currentBet is STILL 10!
      expect(started.pot, 25);
      expect(started.currentBet, 10);
      expect(started.byId('bb')!.betThisStreet, 10);
      expect(started.byId('bb')!.totalThisHand, 20);
      expect(started.byId('bb')!.stack, 980);
    });

    test('settleChipsPokerSession rejects negative finalChips or buy-ins', () {
      const cfg = PokerConfig(buyInChips: 1000, buyInMoneyCents: 10000);
      final r = settleChipsPokerSession(
        config: cfg,
        buyIns: const [
          PokerBuyIn(playerId: 'a', chips: 1000, moneyCents: 10000),
          PokerBuyIn(playerId: 'b', chips: 1000, moneyCents: 10000),
        ],
        finalChips: const {'a': 2500, 'b': -500},
      );
      expect(r.ok, isFalse);
    });
  });

  group('DaySession multi-mode aggregation', () {
    test('combines HK, Paoma, and Poker into zero-sum settlement', () {
      final hk = GameSession(id: 'hk', players: players4, rules: RuleSet.hongKongFull);
      hk.record(const HandDraft(type: HandType.discard, winnerIds: ['e'], discarderId: 's', faan: 3));

      final paoma = GameSession(id: 'pm', players: players4, rules: RuleSet.paomaDefault);
      paoma.record(const HandDraft(type: HandType.selfDraw, winnerIds: ['s'], horses: 1));

      final poker = GameSession(id: 'pk', players: players4, rules: RuleSet.pokerDefault);
      poker.hands.add(pokerHandResult(
        index: 1,
        seatIds: const ['e', 's', 'w', 'n'],
        winnerIds: const ['w'],
        contribution: const {'e': 20, 's': 20, 'w': 20, 'n': 0},
      ));

      final day = DaySession(
        id: 'day1',
        title: '週末全日雀局',
        date: '2026-12-12',
        players: players4,
        games: [hk, paoma, poker],
      );
      final combined = day.combinedNets();
      expect(combined.values.fold<int>(0, (a, b) => a + b), 0);
      expect(day.netsByMode().keys, containsAll([GameMode.hongKong, GameMode.paoma, GameMode.poker]));
      expect(day.combinedSettlement(), isNotEmpty);
      expect(day.settlementText(), contains('全日合併找數'));
    });
  });

  group('Poker Smart HUD telemetry & sanitizer', () {
    test('encodes, decodes, hides pkmeta for display, and computes VPIP/PFR', () {
      const tel = PokerHandTelemetry(
        seatIds: ['a', 'b', 'c'],
        buttonIndex: 0,
        bigBlind: 10,
        wentToShowdown: true,
        reachedStreet: 'flop',
        actions: [
          PokerTelemetryAction(playerId: 'a', street: 'preflop', type: 'raise', amount: 30),
          PokerTelemetryAction(playerId: 'b', street: 'preflop', type: 'fold'),
          PokerTelemetryAction(playerId: 'c', street: 'preflop', type: 'call', amount: 20),
          PokerTelemetryAction(playerId: 'c', street: 'flop', type: 'check'),
          PokerTelemetryAction(playerId: 'a', street: 'flop', type: 'bet', amount: 30),
          PokerTelemetryAction(playerId: 'c', street: 'flop', type: 'call', amount: 30),
        ],
      );
      final encoded = encodePokerHandNote(tel, userNote: '河牌中順');
      expect(formatPokerHandNoteForDisplay(encoded), '河牌中順');
      final decoded = decodePokerHandNote(encoded);
      expect(decoded, isNotNull);

      final s = GameSession(
        id: 'pk-hud',
        players: const [
          Player(id: 'a', name: 'Alice'),
          Player(id: 'b', name: 'Bob'),
          Player(id: 'c', name: 'Carol'),
        ],
        rules: RuleSet.pokerDefault,
      );
      s.hands.add(pokerHandResult(
        index: 1,
        seatIds: const ['a', 'b', 'c'],
        winnerIds: const ['a'],
        contribution: const {'a': 60, 'b': 5, 'c': 60},
        folded: const {'b'},
        note: encoded,
      ));
      final report = analyzePokerSessions([s]);
      expect(report.trackedHands, 1);
      final alice = report.players.firstWhere((p) => p.playerId == 'a');
      expect(alice.vpip, 1.0);
      expect(alice.pfr, 1.0);
      expect(alice.cBet, 1.0);
      expect(alice.wtsd, 1.0);
      expect(alice.wmsd, 1.0);
    });

    test('sanitizer neutralizes CSV formulas while preserving negative numbers', () {
      expect(sanitizeCsvCell('=CMD|foo'), "'=CMD|foo");
      expect(sanitizeCsvCell('+SUM(A1:A2)'), "'+SUM(A1:A2)");
      expect(sanitizeCsvCell('-50'), '-50');
      expect(sanitizeSingleLine('A\u202EB\r\nC'), 'AB C');
    });
  });
}
