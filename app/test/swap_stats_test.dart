import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:mahjong_counter/sync/sync_service.dart';
import 'package:mahjong_counter/widgets/ledger_format.dart';
import 'package:scoring/scoring.dart';

const me = Player(id: 'me', name: '你');
const ming = Player(id: 'ming', name: '阿明');
const keung = Player(id: 'keung', name: '阿強');
const mei = Player(id: 'mei', name: '阿美');
const tony = Player(id: 'tony', name: 'Tony');

/// 同 GameRepository.settledRecords 一樣：淨額 + 場淨額比例兩兩流向。
SessionRecord toRecord(GameSession s) => SessionRecord(
      id: s.id,
      title: s.title,
      startedAt: DateTime(2026, 10, 20, 21),
      nets: s.nets(),
      names: {for (final p in s.participants) p.id: p.name},
      transfers: pairFlows([
        for (final h in s.hands)
          {for (final d in h.deltas) d.playerId: d.amount},
        for (final e in s.extras)
          {for (final d in e.deltas) d.playerId: d.amount},
      ]),
      swaps: [
        for (final w in s.swaps)
          SwapRecord(
            afterHand: w.afterHand,
            seat: w.seat,
            outId: w.outgoing.id,
            inId: w.incoming.id,
          ),
      ],
    );

GameSession swappedSession() {
  final s = GameSession(id: 's1', players: const [me, ming, keung, mei]);
  // 阿明 食 你 3番（$8）；阿明 再食 阿強 4番（$16）
  s.record(
    const HandDraft(
      type: HandType.discard,
      winnerIds: ['ming'],
      discarderId: 'me',
      faan: 3,
    ),
  );
  s.record(
    const HandDraft(
      type: HandType.discard,
      winnerIds: ['ming'],
      discarderId: 'keung',
      faan: 4,
    ),
  );
  s.swap(seat: 1, incoming: tony);
  // 你 食 Tony 5番（$24）
  s.record(
    const HandDraft(
      type: HandType.discard,
      winnerIds: ['me'],
      discarderId: 'tony',
      faan: 5,
    ),
  );
  return s;
}

void main() {
  group('換人之後嘅戰績', () {
    test('離場同入替都計一場；淨額只計自己打過嘅鋪', () {
      final r = toRecord(swappedSession());
      expect(r.nets.length, 5);
      expect(r.nets.values.fold(0, (a, b) => a + b), 0);

      final mingSum = summarize('ming', [r]);
      expect(mingSum.tally.games, 1);
      expect(mingSum.tally.wins, 1);
      expect(mingSum.tally.net, 24);

      final tonySum = summarize('tony', [r]);
      expect(tonySum.tally.games, 1);
      expect(tonySum.tally.losses, 1);
      expect(tonySum.tally.net, -24);

      final mine = summarize('me', [r]);
      expect(mine.tally.net, 16); // -8 + 24
    });

    test('對每個朋友嘅數：阿明同 Tony 分開計（場淨額比例）', () {
      final r = toRecord(swappedSession());
      // nets: me+16 ming+24 keung-16 tony-24 → 總贏 40
      // tony→me 9.6、keung→me 6.4；me 同 ming 都係贏家唔互轉
      final by = {
        for (final b in friendBalances('me', [r])) b.otherId: b,
      };
      expect(by['ming']!.net, 0);
      expect(by['tony']!.net, 9.6);
      expect(by['keung']!.net, 6.4);
      expect(by['tony']!.games, 1);
    });

    test('上傳格式帶埋五個參與者同換人紀錄', () {
      final r = toRecord(swappedSession());
      final p = uploadPayload(r, const {'me': 'u-me', 'tony': 'u-tony'});
      expect((p['players'] as List).length, 5);
      final swaps = p['swaps'] as List;
      expect(swaps.single, {
        'afterHand': 2,
        'seat': 1,
        'out': 'ming',
        'in': 'tony',
      });
      // 由伺服器拉返嚟：換人紀錄仍然喺度
      final back = recordFromServer({'id': 'srv1', ...p}, const {'u-me': 'me'});
      expect(back.swaps.single.afterHand, 2);
      expect(back.nets.length, 5);
    });

    test('冇換人就唔送 swaps', () {
      final s = GameSession(id: 's2', players: const [me, ming, keung, mei]);
      expect(
        uploadPayload(toRecord(s), const {}).containsKey('swaps'),
        isFalse,
      );
    });
  });

  group('快速加入', () {
    final cands = buildCandidates(
      localPlayers: const [
        (id: 'p1', name: '你'),
        (id: 'p2', name: '阿明'),
        (id: 'p3', name: '臨時客'),
      ],
      accountLinks: const {'p2': 'acc-ming'},
      friends: const [
        (id: 'acc-ming', name: 'Ming Chan'),
        (id: 'acc-may', name: '阿美'),
      ],
    );

    test('好友排先、已連結嘅唔會出兩次、用返本機名', () {
      expect(cands.map((c) => c.name), ['阿明', '阿美', '你', '臨時客']);
      expect(cands[0].playerId, 'p2');
      expect(cands[0].accountId, 'acc-ming');
      expect(cands[1].playerId, isNull); // 未打過嘅好友
      expect(cands[1].friend, isTrue);
      expect(cands[3].accountId, isNull);
    });

    test('同一個人唔可以坐兩個位', () {
      final seats = <Candidate?>[cands[2], cands[0], null, null];
      expect(seatedElsewhere(cands[0], seats, 2), isTrue);
      expect(seatedElsewhere(cands[0], seats, 1), isFalse);
      expect(
        duplicateSeatError(
          [cands[0], cands[0], null, null],
          ['阿明', '阿明', 'x', 'y'],
        ),
        contains('阿明'),
      );
      expect(
        duplicateSeatError([null, null, null, null], ['a', 'b', 'a', 'c']),
        isNotNull,
      );
      expect(
        duplicateSeatError(
          [cands[0], cands[1], null, null],
          ['阿明', '阿美', '你', '臨時客'],
        ),
        isNull,
      );
    });
  });

  group('流水文字', () {
    String name(String id) =>
        {'me': '你', 'ming': '阿明', 'tony': 'Tony'}[id] ?? id;

    test('出銃／自摸／流局', () {
      final s = swappedSession();
      expect(handHeadline(s.hands[0], name), '阿明 食糊 · 你 出銃');
      expect(handScoreLabel(s.hands[0], s.rules), '3番');
      expect(swapLine(s.swaps.single), '第2鋪後：阿明 → Tony 換人');
      expect(
        handHeadline(
          const HandResult(index: 9, type: HandType.draw, deltas: []),
          name,
        ),
        '流局',
      );
    });

    test('跑馬仔：中馬同槓', () {
      final s = GameSession(
        id: 'p',
        players: const [me, ming, keung, mei],
        rules: RuleSet.paomaDefault,
      );
      final h = s.record(
        const HandDraft(type: HandType.selfDraw, winnerIds: ['me'], horses: 2),
      );
      expect(handHeadline(h, name), '你 自摸');
      expect(handScoreLabel(h, s.rules), '中 2 馬');
      final k = s.recordExtra(kind: ExtraKind.kongConcealed, actorId: 'ming');
      expect(extraLine(k, name), '阿明 暗槓 · 3家各 \$20');
      final f = s.recordExtra(
        kind: ExtraKind.kongDiscard,
        actorId: 'ming',
        fromId: 'me',
      );
      expect(extraLine(f, name), '你 放槓俾 阿明 · \$30');
      final p = s.recordExtra(kind: ExtraKind.chasePig, actorId: 'me');
      expect(extraLine(p, name), '你 被追豬 · 俾3家各 \$10');
      expect(deltaText(-20), '−\$20');
    });
  });
}
