import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

void main() {
  const pE = Player(id: 'e', name: '東');
  const pS = Player(id: 's', name: '南');
  const pW = Player(id: 'w', name: '西');
  const pN = Player(id: 'n', name: '北');
  const p5 = Player(id: 'b1', name: '候補一');
  const p6 = Player(id: 'b2', name: '候補二');

  group('GameSession.updateHand (in-place edit of prior hands)', () {
    test('edits an earlier hand without undoing later hands and recomputes standings', () {
      final session = GameSession(
        id: 's-edit',
        title: '改舊鋪測試',
        players: const [pE, pS, pW, pN],
        rules: RuleSet.hongKongFull,
      );

      // 第 1 鋪：原本誤入「南出銃比東 3番」
      session.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['e'],
        discarderId: 's',
        faan: 3,
      ));
      // 第 2 鋪：西自摸 4番
      session.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['w'],
        faan: 4,
      ));
      // 第 3 鋪：流局
      session.record(const HandDraft(
        type: HandType.draw,
        winnerIds: [],
      ));

      final h2Before = session.hands[1];

      // 原地更正第 1 鋪：實際係「北出銃比東 5番」
      final changed = session.updateHand(
        1,
        const HandDraft(
          type: HandType.discard,
          winnerIds: ['e'],
          discarderId: 'n',
          faan: 5,
        ),
      );

      expect(changed, hasLength(1));
      expect(changed.first.index, 1);
      expect(changed.first.discarderId, 'n');
      expect(changed.first.faan, 5);
      // 第 2、3 鋪完整保留
      expect(session.hands, hasLength(3));
      expect(session.hands[1].deltas.map((d) => d.amount).toList(),
          h2Before.deltas.map((d) => d.amount).toList());
      expect(session.hands[2].type, HandType.draw);

      // 驗證全場零和，且「南」第 1 鋪不再被扣出銃分
      final nets = session.nets();
      expect(nets.values.fold<int>(0, (a, b) => a + b), 0);
      expect(session.standings()['s']!.chong, 0);
      expect(session.standings()['n']!.chong, 1);
    });

    test('cascades Jackpot pool recalculation to subsequent hands', () {
      const rules = RuleSet(
        jackpotEnabled: true,
        baseUnit: 1,
      );
      final session = GameSession(
        id: 's-jp',
        title: '獎池連鎖測試',
        players: const [pE, pS, pW, pN],
        rules: rules,
      );

      // 第 1 鋪：流局（注池 4，未派）
      session.record(const HandDraft(
        type: HandType.draw,
        winnerIds: [],
      ));
      // 第 2 鋪：自摸（注池 4 → 總 8，全取 8 → 池歸 0）
      session.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['w'],
        faan: 3,
      ));
      expect(session.hands[1].jackpotAward, 8);
      expect(session.jackpotPool, 0);

      // 原地把第 1 鋪改做自摸：第 1 鋪即刻領走 4，第 2 鋪應該只領到 4！
      final changed = session.updateHand(
        1,
        const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['e'],
          faan: 3,
        ),
      );
      expect(changed, hasLength(2));
      expect(session.hands[0].jackpotAward, 4);
      expect(session.hands[0].jackpotPoolAfter, 0);
      expect(session.hands[1].jackpotAward, 4);
      expect(session.hands[1].jackpotPoolAfter, 0);
    });
  });

  group('Paoma multi-player automatic rotation (>4 players)', () {
    test('single win rotates winner to back of queue and brings longest-waiting player in', () {
      final state = const PaomaRotationState(
        enabled: true,
        dealerSeat: 0,
        waitingQueue: [p5, p6],
      );
      final session = GameSession(
        id: 'pm-1',
        title: '跑馬仔六人輪換',
        players: const [pE, pS, pW, pN],
        rules: RuleSet.paomaDefault,
      );
      final hand = session.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['w'],
        discarderId: 's',
        horses: 2,
      ));

      final step = planPaomaRotation(
        state: state,
        seats: session.players,
        hand: hand,
      );

      expect(step.swaps, hasLength(1));
      expect(step.swaps.first.seat, 2); // 西位
      expect(step.swaps.first.outgoing.id, 'w');
      expect(step.swaps.first.incoming.id, 'b1'); // 最久未玩
      expect(step.nextState.waitingQueue.map((p) => p.id).toList(), ['b2', 'w']);
      // 莊家（東）冇食糊 → 下鋪過莊到南位 (1)
      expect(step.nextState.dealerSeat, 1);
    });

    test('double win assigns longest-waiting player to seat closest to dealer', () {
      // 莊家在座位 1（南）：距離排序 1(南)=0, 2(西)=1, 3(北)=2, 0(東)=3
      final state = const PaomaRotationState(
        enabled: true,
        dealerSeat: 1,
        waitingQueue: [p5, p6],
      );
      final session = GameSession(
        id: 'pm-2',
        title: '跑馬仔雙響輪換',
        players: const [pE, pS, pW, pN],
        rules: RuleSet.paomaDefault,
      );
      // 東（距離 3）與西（距離 1）雙響食北
      final hand = session.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['e', 'w'],
        discarderId: 'n',
        horses: 0,
      ));

      final step = planPaomaRotation(
        state: state,
        seats: session.players,
        hand: hand,
      );

      expect(step.swaps, hasLength(2));
      // 西（seat 2，距莊 1）較近莊家 → 優先換入最久未玩的 p5 (b1)
      expect(step.swaps[0].seat, 2);
      expect(step.swaps[0].outgoing.id, 'w');
      expect(step.swaps[0].incoming.id, 'b1');
      // 東（seat 0，距莊 3）較遠 → 換入第二久的 p6 (b2)
      expect(step.swaps[1].seat, 0);
      expect(step.swaps[1].outgoing.id, 'e');
      expect(step.swaps[1].incoming.id, 'b2');
      // 隊尾依序加入被換落來的西、東
      expect(step.nextState.waitingQueue.map((p) => p.id).toList(), ['w', 'e']);
    });

    test('5-player double win only swaps the seat closest to dealer when bench has 1 player', () {
      final state = const PaomaRotationState(
        enabled: true,
        dealerSeat: 0,
        waitingQueue: [p5],
      );
      final session = GameSession(
        id: 'pm-3',
        title: '五人跑馬仔雙響',
        players: const [pE, pS, pW, pN],
        rules: RuleSet.paomaDefault,
      );
      // 東（距莊 0）與西（距莊 2）雙響
      final hand = session.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['e', 'w'],
        discarderId: 'n',
      ));

      final step = planPaomaRotation(
        state: state,
        seats: session.players,
        hand: hand,
      );

      expect(step.swaps, hasLength(1));
      expect(step.swaps.first.seat, 0); // 東最接近莊家（本身係莊）
      expect(step.swaps.first.incoming.id, 'b1');
      expect(step.nextState.waitingQueue.map((p) => p.id).toList(), ['e']);
      // 莊家有份食糊 → 連莊保持 0
      expect(step.nextState.dealerSeat, 0);
    });
  });

  group('GameSession.addPokerPlayer & ScoreEngine integrity audit', () {
    test('addPokerPlayer appends new player and rejects duplicates', () {
      final session = GameSession(
        id: 'pk-add',
        title: '德州實時加人',
        players: const [pE, pS],
        rules: RuleSet.pokerDefault,
      );
      final added = session.addPokerPlayer(pW);
      expect(added.id, 'w');
      expect(session.players.map((p) => p.id).toList(), ['e', 's', 'w']);
      expect(() => session.addPokerPlayer(pW), throwsA(isA<ScoreException>()));
    });

    test('ScoreEngine rejects duplicate player IDs on table so payouts can never miscredit', () {
      final engine = ScoreEngine(RuleSet.hongKongFull);
      expect(
        () => engine.score(
          players: const [pE, pE, pW, pN],
          draft: const HandDraft(
            type: HandType.selfDraw,
            winnerIds: ['e'],
            faan: 3,
          ),
          index: 1,
        ),
        throwsA(isA<ScoreException>()),
      );
    });
  });
}
