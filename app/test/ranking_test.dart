import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:mahjong_counter/roster/ranking.dart';

Candidate local(String id, String name) => Candidate(playerId: id, name: name);
Candidate friend(String id, String name, {String? pid}) =>
    Candidate(playerId: pid, name: name, accountId: 'acc-$id', friend: true);

void main() {
  // 大學 = uni；公司 = work
  final you = local('me', '你');
  final ming = friend('ming', '阿明', pid: 'ming');
  final keung = local('keung', '阿強');
  final mei = local('mei', '阿美');
  final tony = friend('tony', 'Tony', pid: 'tony');
  final kayan = friend('kayan', '嘉欣'); // 未打過，冇本機紀錄
  final boss = local('boss', '老闆');
  final guest = local('guest', '臨時客');
  final all = [ming, tony, kayan, you, keung, mei, boss, guest];
  final membership = {
    'me': {'uni', 'work'},
    'ming': {'uni'},
    'keung': {'uni'},
    'mei': {'uni'},
    'tony': {'work'},
    'boss': {'work'},
  };
  const names = {'uni': '大學同學', 'work': '公司局'};

  group('過半數分類', () {
    test('四個坐咗三個大學 → 大學', () {
      expect(
        majorityGroups(
          seated: [you, ming, keung, guest],
          membership: membership,
        ),
        ['uni'],
      );
    });

    test('啱啱一半唔算過半', () {
      expect(
        majorityGroups(seated: [ming, tony], membership: membership),
        isEmpty,
      );
    });

    test('同票：全部回傳，跟分類次序', () {
      // 你（大學+公司）一個人坐：兩個都 1/1
      expect(
        majorityGroups(
          seated: [you],
          membership: membership,
          groupOrder: ['work', 'uni'],
        ),
        ['work', 'uni'],
      );
      expect(
        majorityGroups(seated: [you], membership: membership),
        ['uni', 'work'], // 冇次序就按 id
      );
    });

    test('有指定圈子就用圈子', () {
      expect(
        majorityGroups(
          seated: [ming, keung, mei],
          membership: membership,
          sessionGroupId: 'work',
        ),
        ['work'],
      );
    });

    test('冇人坐／冇分類就冇建議', () {
      expect(majorityGroups(seated: [], membership: membership), isEmpty);
      expect(
        majorityGroups(seated: [guest, kayan], membership: membership),
        isEmpty,
      );
    });
  });

  group('排序', () {
    test('同圈未落場行先，跟住好友，再本機；已坐嘅剔走', () {
      final s = rankCandidates(
        candidates: all,
        seated: [you, ming, keung],
        membership: membership,
        groupNames: names,
      );
      expect(s.map((x) => x.kind), [
        SectionKind.sameGroup,
        SectionKind.friends,
        SectionKind.local,
      ]);
      expect(s[0].title, '可能同圈：大學同學');
      expect(s[0].items.map((c) => c.name), ['阿美']);
      expect(s[1].items.map((c) => c.name), ['Tony', '嘉欣']);
      expect(s[2].items.map((c) => c.name), ['老闆', '臨時客']);
      final shown = s.expand((x) => x.items).toList();
      for (final c in [you, ming, keung]) {
        expect(shown.any((x) => x.sameAs(c)), isFalse);
      }
    });

    test('換人：用餘下三個人計（阿明走咗）→ 公司局', () {
      final s = rankCandidates(
        candidates: all,
        seated: [you, tony, guest],
        membership: membership,
        groupNames: names,
      );
      expect(s.first.title, '可能同圈：公司局');
      expect(s.first.items.map((c) => c.name), ['老闆']);
      // 阿明係好友但唔同圈 → 好友段
      expect(s[1].items.map((c) => c.name), ['阿明', '嘉欣']);
    });

    test('同圈全部已坐就唔出同圈段', () {
      final s = rankCandidates(
        candidates: all,
        seated: [you, ming, keung, mei],
        membership: membership,
        groupNames: names,
      );
      expect(s.first.kind, SectionKind.friends);
    });

    test('搜尋：唔理大細楷、前後空格', () {
      final s = rankCandidates(
        candidates: all,
        seated: const [],
        membership: membership,
        groupNames: names,
        query: '  tO ',
      );
      expect(s.expand((x) => x.items).map((c) => c.name), ['Tony']);
      expect(matchesQuery(mei, '阿'), isTrue);
      expect(matchesQuery(mei, '強'), isFalse);
    });

    test('分類篩選：只顯示成員；未有本機紀錄嘅好友唔喺任何分類', () {
      final s = rankCandidates(
        candidates: all,
        seated: const [],
        membership: membership,
        groupNames: names,
        filterGroupId: 'work',
      );
      expect(
        s.expand((x) => x.items).map((c) => c.name),
        unorderedEquals(['Tony', '你', '老闆']),
      );
    });

    test('搜尋冇結果就冇段', () {
      expect(
        rankCandidates(
          candidates: all,
          seated: const [],
          membership: membership,
          groupNames: names,
          query: 'zzz',
        ),
        isEmpty,
      );
    });
  });
}
