// 1.0.6：炸糊選項。跑馬仔：計唔計全中馬 × 包唔包自摸；港麻（清章）：包唔包自摸。
import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

const e = Player(id: 'e', name: '東');
const s = Player(id: 's', name: '南');
const w = Player(id: 'w', name: '西');
const n = Player(id: 'n', name: '北');
const four = [e, s, w, n];
const three = [e, s, w];

HandResult falseHu(RuleSet rules, {List<Player> players = four}) =>
    ScoreEngine(rules).score(
      index: 1,
      players: players,
      draft: const HandDraft(
        type: HandType.falseHu,
        winnerIds: [],
        discarderId: 'e',
      ),
    );

void expectPaid(HandResult r, int each, {List<Player> players = four}) {
  expect(r.deltas.fold<int>(0, (a, d) => a + d.amount), 0, reason: '零和');
  for (final p in players) {
    expect(r.amountOf(p.id), p.id == 'e' ? -each * (players.length - 1) : each,
        reason: p.name);
  }
}

RuleSet paoma(PaomaRules p) => RuleSet(mode: GameMode.paoma, paoma: p);

void main() {
  group('跑馬仔炸糊（\$10/\$20、4 隻馬、每馬 \$10）', () {
    // (全中馬, 包自摸, 每位對手收)
    const cases = [
      (true, false, 50), // 預設：10 + 4×10
      (true, true, 150), // 50 × 3
      (false, false, 10),
      (false, true, 30),
    ];
    for (final (all, bao, each) in cases) {
      test('全中馬=$all 包自摸=$bao → 每家 \$$each', () {
        final rules = paoma(PaomaRules.defaults
            .copyWith(falseHuAllHorses: all, falseHuBao: bao));
        final r = falseHu(rules);
        expectPaid(r, each);
        expect(rules.falseHuEach, each);
        expect(rules.falseHuTotal, each * 3);
        // 冇人食糊／自摸統計
        expect(r.deltas.every((d) => d.hu == 0 && d.zimo == 0 && d.chong == 0),
            isTrue);
      });
    }

    test('預設同 1.0.5 一樣（全中馬、唔包）', () {
      const d = PaomaRules.defaults;
      expect(d.falseHuAllHorses, isTrue);
      expect(d.falseHuBao, isFalse);
      expect(RuleSet.paomaDefault.falseHuEach, d.selfDrawEach(d.horses));
    });

    for (final mode in HorseMode.values) {
      for (final reading in StakeReading.values) {
        for (final all in [true, false]) {
          for (final bao in [true, false]) {
            test('${mode.name}／${reading.name}：全中馬=$all 包=$bao', () {
              final p = PaomaRules.forStake(20,
                  reading: reading,
                  horses: 3,
                  horseMode: mode,
                  falseHuAllHorses: all,
                  falseHuBao: bao);
              final unit = p.selfDrawEach(all ? 3 : 0);
              final each = bao ? unit * 3 : unit;
              expectPaid(falseHu(paoma(p)), each);
            });
          }
        }
      }
    }

    test('0 隻馬：全中馬開唔開都一樣', () {
      final a = paoma(const PaomaRules(horses: 0, falseHuAllHorses: true));
      final b = paoma(const PaomaRules(horses: 0, falseHuAllHorses: false));
      expect(a.falseHuEach, b.falseHuEach);
    });

    test('三人枱包自摸：每家收兩家份', () {
      final rules =
          paoma(PaomaRules.defaults.copyWith(falseHuBao: true)); // 一份 50
      expectPaid(falseHu(rules, players: three), 100, players: three);
    });

    test('跑馬仔唔用自摸倍數', () {
      final rules = RuleSet(
          mode: GameMode.paoma,
          selfDrawMultiplier: 2,
          paoma: PaomaRules.defaults.copyWith(falseHuBao: true));
      expectPaid(falseHu(rules), 150);
    });

    test('改注碼保留炸糊選項', () {
      final p = PaomaRules.defaults
          .copyWith(falseHuAllHorses: false, falseHuBao: true)
          .withStake(50);
      expect(p.falseHuAllHorses, isFalse);
      expect(p.falseHuBao, isTrue);
    });

    test('JSON 來回；舊 JSON 冇欄 = 預設', () {
      final p = PaomaRules.defaults
          .copyWith(falseHuAllHorses: false, falseHuBao: true);
      final back = RuleSet.fromJson(paoma(p).toJson());
      expect(back.paoma.falseHuAllHorses, isFalse);
      expect(back.paoma.falseHuBao, isTrue);
      final legacy = RuleSet.fromJson({
        'mode': 'paoma',
        'paoma': {'stake': 10, 'horses': 4},
      });
      expect(legacy.paoma.falseHuAllHorses, isTrue);
      expect(legacy.paoma.falseHuBao, isFalse);
      expect(legacy.falseHuEach, 50);
    });
  });

  group('港麻（清章）炸糊（10番 \$128）', () {
    // (自摸倍數, 包自摸, 每位對手收)
    const cases = [
      (1.5, false, 192), // 預設：128 × 1.5
      (1.5, true, 576),
      (1.0, false, 128),
      (1.0, true, 384),
      (2.0, false, 256),
      (2.0, true, 768),
    ];
    for (final (m, bao, each) in cases) {
      test('自摸 $m 倍、包自摸=$bao → 每家 \$$each', () {
        final rules = RuleSet(selfDrawMultiplier: m, falseHuBao: bao);
        expectPaid(falseHu(rules), each);
        expect(rules.falseHuTotal, each * 3);
      });
    }

    test('預設唔包；跑馬仔選項唔影響港麻', () {
      const r =
          RuleSet(paoma: PaomaRules(falseHuBao: true, falseHuAllHorses: false));
      expect(r.falseHuBao, isFalse);
      expect(r.falseHuEach, 192);
    });

    test('JSON 來回；舊 JSON 冇欄 = 唔包', () {
      const r = RuleSet(falseHuBao: true);
      expect(RuleSet.fromJson(r.toJson()).falseHuBao, isTrue);
      expect(RuleSet.fromJson({'capMoney': 128}).falseHuBao, isFalse);
    });

    test('三人枱包自摸：每家收兩家份', () {
      const rules = RuleSet(falseHuBao: true);
      expectPaid(falseHu(rules, players: three), 192 * 2, players: three);
    });
  });

  group('Undo／重讀', () {
    test('牌局 encode → decode 之後炸糊照原本選項計', () {
      final session = GameSession(
        id: 'g',
        title: 't',
        players: four,
        rules: paoma(PaomaRules.defaults
            .copyWith(falseHuAllHorses: false, falseHuBao: true)),
      );
      session.record(const HandDraft(
          type: HandType.falseHu, winnerIds: [], discarderId: 'e'));
      expect(session.hands.single.amountOf('s'), 30);
      final back = decodeSession(encodeSession(session));
      expect(back.rules.paoma.falseHuBao, isTrue);
      expect(back.hands.single.amountOf('s'), 30);
      session.undo();
      expect(session.hands, isEmpty);
      session.record(const HandDraft(
          type: HandType.falseHu, winnerIds: [], discarderId: 's'));
      expect(session.hands.single.amountOf('e'), 30);
    });
  });
}
