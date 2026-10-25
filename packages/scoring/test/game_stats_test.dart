import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

const you = Player(id: 'you', name: '你');
const ming = Player(id: 'ming', name: '阿明');
const keung = Player(id: 'keung', name: '阿強');
const mei = Player(id: 'mei', name: '阿美');
const tony = Player(id: 'tony', name: 'Tony');

PlayerGameStats of(GameStats g, String id) =>
    g.players.firstWhere((p) => p.player.id == id);

void main() {
  test('食糊、自摸、出銃、被自摸、淨額（港麻）', () {
    final s = GameSession(id: 's', players: const [you, ming, keung, mei]);
    s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['ming'],
        discarderId: 'you',
        faan: 3));
    s.record(
        const HandDraft(type: HandType.selfDraw, winnerIds: ['ming'], faan: 4));
    s.record(const HandDraft(type: HandType.draw, winnerIds: []));
    s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['you'],
        discarderId: 'mei',
        faan: 5));
    final g = computeGameStats(s);
    expect(g.hands, 4);
    expect(g.draws, 1);
    final m = of(g, 'ming');
    expect([m.hu, m.zimo, m.chong, m.beZimo], [2, 1, 0, 0]);
    final y = of(g, 'you');
    expect([y.hu, y.zimo, y.chong, y.beZimo], [1, 0, 1, 1]);
    expect(of(g, 'mei').chong, 1);
    expect(of(g, 'keung').beZimo, 1);
    // 淨額同找數一致、加埋係零
    for (final p in g.players) {
      expect(p.net, s.standings()[p.player.id]!.net);
    }
    expect(g.players.fold(0, (a, p) => a + p.net), 0);
  });

  test('一砲多響：每個贏家各一次食糊，出銃者只計一次', () {
    final s = GameSession(id: 's', players: const [you, ming, keung, mei]);
    s.record(const HandDraft(
      type: HandType.discard,
      winnerIds: ['ming', 'keung'],
      discarderId: 'you',
      faan: 3,
    ));
    final g = computeGameStats(s);
    expect(of(g, 'ming').hu, 1);
    expect(of(g, 'keung').hu, 1);
    expect(of(g, 'you').chong, 1);
    expect(of(g, 'mei').chong, 0);
  });

  test('半銃都係出銃者計一次出銃', () {
    final s = GameSession(
        id: 's',
        players: const [you, ming, keung, mei],
        rules: RuleSet.hongKongHalf);
    s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['mei'],
        discarderId: 'keung',
        faan: 4));
    final g = computeGameStats(s);
    expect(of(g, 'keung').chong, 1);
    expect(of(g, 'you').chong, 0);
    expect(of(g, 'mei').hu, 1);
  });

  test('換人：前後各自計返坐嗰啲鋪，標記換入／換出', () {
    final s = GameSession(id: 's', players: const [you, ming, keung, mei]);
    s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['ming'],
        discarderId: 'you',
        faan: 3));
    s.swap(seat: 1, incoming: tony);
    s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['tony'],
        discarderId: 'keung',
        faan: 3));
    s.record(
        const HandDraft(type: HandType.selfDraw, winnerIds: ['tony'], faan: 3));
    final g = computeGameStats(s);
    expect(g.players.length, 5);
    final m = of(g, 'ming'), t = of(g, 'tony');
    expect(
        [m.hu, m.handsPlayed, m.swappedOut, m.swappedIn], [1, 1, true, false]);
    expect([t.hu, t.zimo, t.handsPlayed, t.swappedIn, t.swappedOut],
        [2, 1, 2, true, false]);
    expect(of(g, 'ming').beZimo, 0, reason: '自摸嗰鋪已經離場');
    expect(of(g, 'you').handsPlayed, 3);
  });

  test('跑馬仔：槓計入開槓者、追豬唔計槓；淨額包括槓錢', () {
    final s = GameSession(
      id: 's',
      players: const [you, ming, keung, mei],
      rules: RuleSet(
          name: '跑馬仔',
          mode: GameMode.paoma,
          paoma: PaomaRules.forStake(50, horses: 8)),
    );
    s.record(const HandDraft(
        type: HandType.selfDraw, winnerIds: ['mei'], horses: 2));
    s.recordExtra(kind: ExtraKind.kongConcealed, actorId: 'ming');
    s.recordExtra(kind: ExtraKind.chasePig, actorId: 'you');
    final g = computeGameStats(s);
    expect(of(g, 'mei').zimo, 1);
    expect(of(g, 'ming').kongs, 1);
    expect(of(g, 'you').kongs, 0);
    for (final p in g.players) {
      expect(p.net, s.standings()[p.player.id]!.net);
    }
  });
}
