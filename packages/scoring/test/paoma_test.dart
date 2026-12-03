import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

const a = Player(id: 'a', name: '你');
const b = Player(id: 'b', name: '阿明');
const c = Player(id: 'c', name: '阿強');
const d = Player(id: 'd', name: '阿美');
const e = Player(id: 'e', name: 'Tony');
const four = [a, b, c, d];

int sum(Iterable<int> xs) => xs.fold(0, (x, y) => x + y);

GameSession paoma([PaomaRules r = PaomaRules.defaults]) => GameSession(
      id: 'p',
      players: four,
      rules: RuleSet(name: '跑馬仔', mode: GameMode.paoma, paoma: r),
    );

void expectZero(Iterable<PlayerDelta> ds) =>
    expect(sum(ds.map((x) => x.amount)), 0);

void main() {
  group('跑馬仔食糊', () {
    test('出銃：出銃者一家俾大數 + 每馬 × 中馬', () {
      final s = paoma();
      final h = s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['a'],
        discarderId: 'b',
        horses: 2,
      ));
      expectZero(h.deltas);
      expect(h.amountOf('a'), 60); // 大數 20 + 20×2
      expect(h.amountOf('b'), -60);
      expect(h.amountOf('c'), 0);
      expect(h.horses, 2);
    });

    test('自摸：三家各俾一份', () {
      final s = paoma();
      final h = s.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['c'],
        horses: 1,
      ));
      expectZero(h.deltas);
      expect(h.amountOf('c'), 120); // 每家 大 20 + 20
      for (final id in ['a', 'b', 'd']) {
        expect(h.amountOf(id), -40);
      }
      expect(s.standings()['c']!.zimo, 1);
    });

    test('預設：出銃／自摸都俾大；0 馬只收大數', () {
      final s = paoma();
      final z = s.record(const HandDraft(
          type: HandType.selfDraw, winnerIds: ['a'], horses: 0));
      expect(z.amountOf('a'), 60);
      expect(z.amountOf('b'), -20);
      final d = s.record(const HandDraft(
          type: HandType.discard, winnerIds: ['c'], discarderId: 'd'));
      expect(d.amountOf('c'), 20);
      expect(d.amountOf('d'), -20);
    });

    test('馬倍數模式：每中一隻馬多一份', () {
      const r = PaomaRules(horseMode: HorseMode.multiply, stake: 10);
      expect(r.selfDrawEach(0), 20);
      expect(r.selfDrawEach(3), 80);
      expect(r.selfDrawEach(99), 100); // 唔會多過翻馬數（4）
      expect(r.discardPayout(1), 40); // 大數 20 × 2
      final s = paoma(r);
      final h = s.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['b'],
        horses: 3,
      ));
      expect(h.amountOf('b'), 240);
      expectZero(h.deltas);
    });

    test('出銃包三家', () {
      final s = paoma(const PaomaRules(discarderPaysAll: true));
      final h = s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['a'],
        discarderId: 'd',
        horses: 1,
      ));
      expect(h.amountOf('d'), -120); // 自摸每家 40 × 3
      expect(h.amountOf('a'), 120);
      expectZero(h.deltas);
    });

    test('中馬數超過翻馬數就拒絕；0 馬只收底', () {
      final s = paoma(const PaomaRules(horses: 2));
      expect(
        () => s.record(const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['a'],
          horses: 3,
        )),
        throwsA(isA<ScoreException>()),
      );
      final h = s.record(const HandDraft(
          type: HandType.discard, winnerIds: ['a'], discarderId: 'b'));
      expect(h.amountOf('a'), 20);
    });

    test('跑馬仔唔理番數下限', () {
      final s = GameSession(
        id: 'x',
        players: four,
        rules: const RuleSet(mode: GameMode.paoma, minFaan: 3),
      );
      expect(
          s
              .record(const HandDraft(
                  type: HandType.discard, winnerIds: ['a'], discarderId: 'b'))
              .amountOf('a'),
          20);
    });
  });

  group('槓同追豬', () {
    test('放槓：出牌者一家俾', () {
      final s = paoma();
      final k =
          s.recordExtra(kind: ExtraKind.kongDiscard, actorId: 'a', fromId: 'c');
      expectZero(k.deltas);
      expect(k.amountOf('a'), 30);
      expect(k.amountOf('c'), -30);
      expect(k.amountOf('b'), 0);
    });

    test('明槓／暗槓：三家各俾', () {
      final s = paoma();
      final m = s.recordExtra(kind: ExtraKind.kongExposed, actorId: 'b');
      final x = s.recordExtra(kind: ExtraKind.kongConcealed, actorId: 'b');
      expectZero(m.deltas);
      expectZero(x.deltas);
      expect(m.amountOf('b'), 30);
      expect(x.amountOf('b'), 60);
      expect(x.amountOf('d'), -20);
      expect(s.nets()['b'], 90);
      // 槓唔算一鋪、唔算食糊
      expect(s.hands, isEmpty);
      expect(s.standings()['b']!.hu, 0);
    });

    test('追豬：被追嗰個俾三家', () {
      final s = paoma(const PaomaRules(pigEach: 15));
      final p = s.recordExtra(kind: ExtraKind.chasePig, actorId: 'd');
      expectZero(p.deltas);
      expect(p.amountOf('d'), -45);
      expect(p.amountOf('a'), 15);
    });

    test('放槓唔可以自己俾自己／要揀放槓者', () {
      final s = paoma();
      expect(() => s.recordExtra(kind: ExtraKind.kongDiscard, actorId: 'a'),
          throwsA(isA<ScoreException>()));
      expect(
          () => s.recordExtra(
              kind: ExtraKind.kongDiscard, actorId: 'a', fromId: 'a'),
          throwsA(isA<ScoreException>()));
    });

    test('流水：槓獨立一行、累計正確；Undo 先還原槓', () {
      final s = paoma();
      s.record(const HandDraft(
          type: HandType.discard, winnerIds: ['a'], discarderId: 'b'));
      s.recordExtra(kind: ExtraKind.kongConcealed, actorId: 'c');
      final t = s.timeline();
      expect(t.length, 2);
      final k = t[1] as ExtraEvent;
      expect(k.runningTotals['c'], 60);
      expect(k.runningTotals['a'], 0); // +20 食糊，-20 俾暗槓
      expect(sum(k.runningTotals.values), 0);

      expect(s.lastEventIsExtra, isTrue);
      expect(s.undo(), isNull);
      expect(s.extras, isEmpty);
      expect(s.hands.length, 1);
      expect(s.undo()!.index, 1);
    });

    test('換人同槓混埋：按發生次序 Undo', () {
      final s = paoma();
      s.recordExtra(kind: ExtraKind.kongExposed, actorId: 'b');
      s.swap(seat: 1, incoming: e);
      s.recordExtra(kind: ExtraKind.kongExposed, actorId: 'e');
      final t = s.timeline();
      expect(t.map((x) => x.runtimeType), [ExtraEvent, SwapEvent, ExtraEvent]);
      s.undo();
      expect(s.lastEventIsSwap, isTrue);
      s.undo();
      expect(s.players[1].id, 'b');
      expect(s.lastEventIsExtra, isTrue);
    });

    test('跑馬仔五人找數歸零', () {
      final s = paoma();
      s.record(const HandDraft(
          type: HandType.selfDraw, winnerIds: ['b'], horses: 4));
      s.recordExtra(kind: ExtraKind.chasePig, actorId: 'a');
      s.swap(seat: 1, incoming: e);
      s.recordExtra(kind: ExtraKind.kongDiscard, actorId: 'e', fromId: 'a');
      s.record(const HandDraft(
          type: HandType.discard, winnerIds: ['e'], discarderId: 'c'));
      final nets = s.nets();
      expect(nets.length, 5);
      expect(sum(nets.values), 0);
      for (final id in nets.keys) {
        final t = s.settlement();
        final got = sum(t.where((x) => x.toId == id).map((x) => x.amount)) -
            sum(t.where((x) => x.fromId == id).map((x) => x.amount));
        expect(got, nets[id]);
      }
    });

    test('重建：extras 由資料庫還原', () {
      final s = paoma();
      s.recordExtra(kind: ExtraKind.kongExposed, actorId: 'b');
      final json = s.extras.map((x) => x.toJson()).toList();
      final r = paoma()
        ..restore(hands: const [], extras: json.map(ExtraPayment.fromJson));
      expect(r.nets(), s.nets());
    });
  });

  group('注碼 1:2', () {
    test('大數永遠係 2 × 底', () {
      for (final b in PaomaRules.stakePresets) {
        final r = PaomaRules.forStake(b);
        expect(r.stakeHigh, b * 2);
        expect(PaomaRules.checkStakePair(b, b * 2), isNull);
      }
      expect(PaomaRules.stakePresets, [5, 10, 20, 50]);
      expect(const PaomaRules(stake: 50).stakeLabel, '\$50/\$100');
    });

    test('唔係 1:2 就拒絕', () {
      expect(PaomaRules.checkStakePair(10, 30), contains('1:2'));
      expect(PaomaRules.checkStakePair(20, 20), isNotNull);
      expect(PaomaRules.checkStakePair(0, 0), isNotNull);
    });

    test('JSON 帶住唔夾嘅大數都會跟返 2 × 底', () {
      final r = PaomaRules.fromJson({'stake': 20, 'stakeHigh': 50});
      expect(r.stakeHigh, 40);
      expect(r.toJson()['stakeHigh'], 40);
    });

    test('改注碼：槓／追豬／每馬按比例重設，其他保留', () {
      const r = PaomaRules(horses: 6, reading: StakeReading.allHigh);
      final n = r.withStake(50);
      expect(n.stake, 50);
      expect(n.stakeHigh, 100);
      expect(n.horses, 6);
      expect(n.reading, StakeReading.allHigh);
      expect(n.perHorse, 100); // 一個大
      expect(n.kongDiscard, 150);
      expect(n.kongExposedEach, 50);
      expect(n.kongConcealedEach, 100);
      expect(n.pigEach, 50);
    });

    test('三種讀法（引擎仍支援；開枱固定都俾大）', () {
      const b = 10;
      expect(const PaomaRules(stake: b).discardShare, 20);
      expect(const PaomaRules(stake: b).selfDrawShare, 20);
      const disc = PaomaRules(stake: b, reading: StakeReading.discardHigh);
      expect([disc.discardShare, disc.selfDrawShare], [20, 10]);
      const inv = PaomaRules(stake: b, reading: StakeReading.selfDrawHigh);
      expect([inv.discardShare, inv.selfDrawShare], [10, 20]);
    });

    test('麻雀數簿 5/10 算例：埋單 阿強 +10、阿芬 −10', () {
      // 出銃者付 10；自摸三家各付 5；每中一馬每個付錢嘅人多付 5；
      // 暗槓三家各付 5；大明槓（放槓）由打出嘅人付 10。
      // 數簿例用舊讀法（出銃大／自摸細、每馬＝底）；新開枱預設唔係呢套。
      final r = PaomaRules.forStake(5).copyWith(
        reading: StakeReading.discardHigh,
        perHorse: 5,
        kongConcealedEach: 5,
        kongDiscard: 10,
      );
      const ming = Player(id: 'ming', name: '阿明');
      const fan = Player(id: 'fan', name: '阿芬');
      const keung = Player(id: 'keung', name: '阿強');
      const ling = Player(id: 'ling', name: '阿玲');
      final s = GameSession(
        id: 'book',
        players: const [ming, fan, keung, ling],
        rules: RuleSet(mode: GameMode.paoma, paoma: r),
      );
      final h1 = s.record(const HandDraft(
          type: HandType.discard, winnerIds: ['ming'], discarderId: 'fan'));
      expect([h1.amountOf('ming'), h1.amountOf('fan')], [10, -10]);
      final h2 = s.record(const HandDraft(
          type: HandType.selfDraw, winnerIds: ['keung'], horses: 1));
      expect(h2.amountOf('keung'), 30);
      s.recordExtra(kind: ExtraKind.kongConcealed, actorId: 'ling');
      final h3 = s.record(const HandDraft(
          type: HandType.discard,
          winnerIds: ['fan'],
          discarderId: 'ming',
          horses: 2));
      expect(h3.amountOf('ming'), -20);
      s.record(const HandDraft(type: HandType.draw, winnerIds: []));
      s.recordExtra(
          kind: ExtraKind.kongDiscard, actorId: 'ming', fromId: 'keung');
      s.record(const HandDraft(
          type: HandType.selfDraw, winnerIds: ['ming'], horses: 0));
      expect(s.nets(), {'ming': 0, 'fan': -10, 'keung': 10, 'ling': 0});
    });
  });

  group('港式番數：封頂番 + 封頂錢推出成張表', () {
    test('10番 = \$256', () {
      const r = RuleSet(capFaan: 10, capMoney: 256);
      expect(r.previewTable(maxFaan: 10),
          [2, 4, 8, 16, 32, 48, 64, 96, 128, 192, 256]);
    });

    test('8番 = \$512：8番收 512，3番 64', () {
      const r = RuleSet(capFaan: 8, capMoney: 512);
      expect(r.payoutForFaan(8), 512);
      expect(r.payoutForFaan(3), 64);
      expect(r.payoutForFaan(0), 8);
    });

    test('13番 = \$512；封頂後高番唔再加', () {
      const open = RuleSet(capFaan: 13, capMoney: 512);
      expect(open.payoutForFaan(13), 512);
      expect(open.payoutForFaan(10), 171); // 128/384 × 512 四捨五入
      const capped = RuleSet(capFaan: 8, capMoney: 256, capEnabled: true);
      expect(capped.payoutForFaan(13), 256);
      const uncapped = RuleSet(capFaan: 8, capMoney: 256);
      expect(uncapped.payoutForFaan(13), 1536); // 384/64 × 256
    });
  });

  group('番數表只去到封頂番', () {
    test('封頂 10番：表同選項都冇 11–13番', () {
      const r = RuleSet(capFaan: 10, capMoney: 256);
      final t = r.payoutTable();
      expect(t.length, 11);
      expect(t.last.faan, 10);
      expect(t.last.discard, 256);
      expect(t.map((x) => x.faan), isNot(contains(11)));
      expect(r.faanOptions(), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    });

    test('三番起糊：選項由 3番開始', () {
      const r = RuleSet(capFaan: 8, capMoney: 128, minFaan: 3);
      expect(r.faanOptions(), [3, 4, 5, 6, 7, 8]);
      expect(r.payoutTable().first.faan, 0); // 表仍然由雞糊開始顯示
    });

    test('自訂封頂 6番 / 15番 / 20番', () {
      const six = RuleSet(capFaan: 6, capMoney: 64);
      expect(
          six.payoutTable().map((x) => x.discard), [2, 4, 8, 16, 32, 48, 64]);
      expect(six.validateHongKong(), isNull);
      const fifteen = RuleSet(capFaan: 15, capMoney: 1536);
      expect(fifteen.payoutForFaan(15), 1536);
      expect(fifteen.payoutForFaan(10), 256); // 128/768 × 1536
      expect(fifteen.faanOptions().last, 15);
      const twenty = RuleSet(capFaan: 20, capMoney: 4096);
      expect(twenty.payoutForFaan(20), 4096);
      expect(twenty.payoutForFaan(19), 3072);
    });

    test('封頂番數範圍同起糊檢查', () {
      expect(const RuleSet(capFaan: 2).validateHongKong(), contains('3–20'));
      expect(const RuleSet(capFaan: 21).validateHongKong(), contains('3–20'));
      expect(const RuleSet(capFaan: 3, minFaan: 3).validateHongKong(), isNull);
      expect(const RuleSet(capFaan: 4, minFaan: 5).validateHongKong(),
          contains('起糊'));
      expect(const RuleSet(capMoney: 0).validateHongKong(), isNotNull);
    });

    test('舊牌局 JSON（14 個倍數）照計', () {
      final old = RuleSet.fromJson({
        'capFaan': 10,
        'capMoney': 128,
        'faanMultipliers': [
          1,
          2,
          4,
          8,
          16,
          24,
          32,
          48,
          64,
          96,
          128,
          192,
          256,
          384
        ],
      });
      expect(old.payoutForFaan(3), 8);
      expect(old.payoutTable().length, 11);
    });
  });

  group('規則', () {
    test('JSON 來回唔失真', () {
      const r = RuleSet(
        name: '跑馬仔',
        mode: GameMode.paoma,
        paoma: PaomaRules(
          stake: 5,
          reading: StakeReading.selfDrawHigh,
          horses: 6,
          perHorse: 3,
          horseMode: HorseMode.multiply,
          kongDiscard: 7,
          pigEach: 9,
        ),
      );
      final back = RuleSet.fromJson(r.toJson());
      expect(back.isPaoma, isTrue);
      expect(back.paoma.toJson(), r.paoma.toJson());
      // 舊牌局冇 mode → 港式
      expect(RuleSet.fromJson(const {}).isPaoma, isFalse);
    });

    test('驗證', () {
      expect(PaomaRules.defaults.validate(), isNull);
      expect(const PaomaRules(horses: 9).validate(), isNotNull);
      expect(const PaomaRules(stake: 0).validate(), isNotNull);
      expect(const PaomaRules(pigEach: -1).validate(), isNotNull);
    });
  });
}
