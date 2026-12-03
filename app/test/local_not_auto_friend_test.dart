import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:mahjong_counter/roster/ranking.dart';

void main() {
  group('本機唔好扮新好友', () {
    test('name-only 本機永遠 friend=false', () {
      final list = buildCandidates(
        localPlayers: const [(id: 'p1', name: '阿明'), (id: 'p2', name: '客人')],
        accountLinks: const {},
        friends: const [],
      );
      expect(list.every((c) => !c.friend), isTrue);
      expect(list.map((c) => c.name), ['阿明', '客人']);
    });

    test('恰好一個同名未連結本機 → 併入好友，唔另開本機列', () {
      final list = buildCandidates(
        localPlayers: const [
          (id: 'p-old', name: '阿明'),
          (id: 'p-guest', name: '臨時客'),
        ],
        accountLinks: const {},
        friends: const [(id: 'acc-ming', name: '阿明')],
      );
      expect(list, hasLength(2));
      final ming = list.singleWhere((c) => c.accountId == 'acc-ming');
      expect(ming.friend, isTrue);
      expect(ming.playerId, 'p-old');
      expect(list.where((c) => c.name == '阿明'), hasLength(1));
      expect(list.singleWhere((c) => c.name == '臨時客').friend, isFalse);
    });

    test('兩個同名未連結 → 唔自動併（避免誤連）', () {
      final list = buildCandidates(
        localPlayers: const [
          (id: 'p1', name: '阿明'),
          (id: 'p2', name: '阿明'),
        ],
        accountLinks: const {},
        friends: const [(id: 'acc-ming', name: '阿明')],
      );
      // 好友一條（未連）+ 兩個本機
      expect(list.where((c) => c.friend), hasLength(1));
      expect(list.where((c) => !c.friend && c.name == '阿明'), hasLength(2));
      expect(list.singleWhere((c) => c.friend).playerId, isNull);
    });

    test('uniqueUnlinkedLocalId 唯一先回', () {
      expect(
        uniqueUnlinkedLocalId(
          name: '阿明',
          localPlayers: const [(id: 'a', name: '阿明'), (id: 'b', name: '客')],
          accountLinks: const {},
        ),
        'a',
      );
      expect(
        uniqueUnlinkedLocalId(
          name: '阿明',
          localPlayers: const [(id: 'a', name: '阿明'), (id: 'b', name: '阿明')],
          accountLinks: const {},
        ),
        isNull,
      );
      expect(
        uniqueUnlinkedLocalId(
          name: '阿明',
          localPlayers: const [(id: 'a', name: '阿明')],
          accountLinks: const {'a': 'acc'},
        ),
        isNull,
      );
    });

    test('開枱分段：有帳號非好友 → 其他帳號；本機淨 name-only', () {
      final friend = Candidate(
        name: '好友甲',
        accountId: 'f1',
        friend: true,
        playerId: 'pf',
      );
      final guildOnly = Candidate(
        name: '圈子乙',
        accountId: 'g1',
        playerId: 'pg',
      );
      final localOnly = Candidate(name: '臨時客', playerId: 'pl');
      final s = rankCandidates(
        candidates: [friend, guildOnly, localOnly],
        seated: const [],
        membership: const {},
        groupNames: const {},
      );
      expect(s.map((x) => x.kind).toList(), [
        SectionKind.friends,
        SectionKind.otherAccount,
        SectionKind.local,
      ]);
      expect(s[0].items.single.name, '好友甲');
      expect(s[1].title, '其他帳號');
      expect(s[1].items.single.name, '圈子乙');
      expect(s[2].title, '本機玩家');
      expect(s[2].items.single.name, '臨時客');
    });
  });
}
