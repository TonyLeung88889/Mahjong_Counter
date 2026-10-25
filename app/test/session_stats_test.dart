import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:mahjong_counter/sync/sync_service.dart';

SessionRecord rec(
  String id,
  DateTime at,
  Map<String, int> nets, {
  List<TransferRecord> transfers = const [],
  String? group,
  bool remote = false,
}) =>
    SessionRecord(
      id: id,
      title: '局$id',
      groupName: group,
      startedAt: at,
      nets: nets,
      names: {for (final k in nets.keys) k: k.toUpperCase()},
      transfers: transfers,
      remote: remote,
    );

TransferRecord t(String from, String to, int amount) =>
    TransferRecord(fromId: from, toId: to, amount: amount);

void main() {
  // 我 = me；朋友 a、b、c、d。
  final records = [
    // 2025-12：贏 60（a 俾 40、b 俾 20）
    rec(
      '1',
      DateTime(2025, 12, 30, 21),
      {'me': 60, 'a': -40, 'b': -20, 'c': 0},
      transfers: [t('a', 'me', 40), t('b', 'me', 20)],
    ),
    // 2026-01：輸 100（俾 a）
    rec(
      '2',
      DateTime(2026, 1, 5, 20),
      {'me': -100, 'a': 100, 'b': 0, 'c': 0},
      transfers: [t('me', 'a', 100)],
      group: '公司局',
    ),
    // 2026-01：和
    rec(
      '3',
      DateTime(2026, 1, 20, 20),
      {'me': 0, 'a': 8, 'b': -8, 'd': 0},
      transfers: [t('b', 'a', 8)],
    ),
    // 2026-10：贏 300（c 俾 200、d 俾 100）
    rec(
      '4',
      DateTime(2026, 10, 2, 20),
      {'me': 300, 'b': 0, 'c': -200, 'd': -100},
      transfers: [t('c', 'me', 200), t('d', 'me', 100)],
    ),
    // 冇我份嘅牌局，唔應該計
    rec(
      'x',
      DateTime(2026, 10, 3),
      {'a': 10, 'b': -10},
      transfers: [t('b', 'a', 10)],
    ),
  ];

  group('以場計戰績', () {
    test('場數、贏輸和、勝率、總淨額', () {
      final s = summarize('me', records);
      expect(s.games, 4);
      expect(s.wins, 2);
      expect(s.losses, 1);
      expect(s.evens, 1);
      expect(s.winRate, 0.5);
      expect(s.net, 260);
    });

    test('一場入面贏好多鋪都只係算一場', () {
      final s = summarize('me', [
        rec('only', DateTime(2026, 1, 1), {'me': 5, 'a': -5}),
      ]);
      expect(s.games, 1);
      expect(s.wins, 1);
    });

    test('最大贏／最大輸嗰場', () {
      final s = summarize('me', records);
      expect(s.biggestWin!.session.id, '4');
      expect(s.biggestWin!.net, 300);
      expect(s.biggestLoss!.session.id, '2');
      expect(s.biggestLoss!.net, -100);
    });

    test('每場列表新到舊', () {
      final ids = summarize('me', records).sessions.map((e) => e.session.id);
      expect(ids, ['4', '3', '2', '1']);
    });

    test('冇牌局：全部 0，冇最大贏輸', () {
      final s = summarize('me', const []);
      expect(s.games, 0);
      expect(s.winRate, 0);
      expect(s.biggestWin, isNull);
      expect(s.biggestLoss, isNull);
    });
  });

  group('每月／每年', () {
    test('每月分開計，新到舊', () {
      final m = monthlyStats('me', records);
      expect(m.map((p) => p.label), ['2026年10月', '2026年1月', '2025年12月']);
      final jan = m[1];
      expect(jan.games, 2);
      expect(jan.wins, 0);
      expect(jan.losses, 1);
      expect(jan.evens, 1);
      expect(jan.net, -100);
      expect(m[0].net, 300);
    });

    test('每年淨額', () {
      final y = yearlyStats('me', records);
      expect(y.map((p) => p.label), ['2026年', '2025年']);
      expect(y[0].games, 3);
      expect(y[0].net, 200);
      expect(y[0].wins, 1);
      expect(y[1].net, 60);
      expect(y[1].winRate, 1);
    });
  });

  group('同每個朋友嘅輸贏', () {
    test('按找數轉帳計，正數 = 佢輸俾我', () {
      final list = friendBalances('me', records);
      final by = {for (final b in list) b.otherId: b};
      expect(by['a']!.net, 40 - 100); // 第 1 場收 40，第 2 場俾 100
      expect(by['a']!.games, 3);
      expect(by['b']!.net, 20);
      expect(by['b']!.games, 4);
      expect(by['c']!.net, 200);
      expect(by['c']!.games, 3);
      expect(by['d']!.net, 100);
      expect(by['d']!.games, 2);
    });

    test('金額大嘅排先', () {
      final list = friendBalances('me', records);
      expect(list.first.otherId, 'c');
      expect(list[1].otherId, anyOf('d', 'a'));
    });

    test('各朋友淨額加埋等於我收到嘅轉帳總和', () {
      final total =
          friendBalances('me', records).fold<num>(0, (s, b) => s + b.net);
      expect(total, 40 + 20 - 100 + 200 + 100);
    });

    test('對戰：只計一齊打嗰幾場', () {
      final h = headToHead('me', 'a', records);
      expect(h.games, 3);
      expect(h.net, -60);
      expect(h.myNet, -40);
      expect(h.theirNet, 68);
      expect(h.myBetter, 1);
      expect(h.theirBetter, 2);
      expect(h.sessions.first.session.id, '3');
    });
  });

  group('合併伺服器牌局', () {
    test('同 id 以本機為準', () {
      final remoteCopy = rec(
          '1',
          DateTime(2025, 12, 30),
          {
            'me': 999,
            'a': -999,
          },
          remote: true);
      final extra = rec(
          '9',
          DateTime(2026, 2, 1),
          {
            'me': 10,
            'a': -10,
          },
          remote: true);
      final merged = mergeRecords(records, [remoteCopy, extra]);
      expect(merged.length, records.length + 1);
      expect(merged.firstWhere((r) => r.id == '1').remote, isFalse);
      expect(summarize('me', merged).games, 5);
    });

    test('上傳格式再讀返，帳號對應返本機玩家', () {
      final r = records.first;
      final payload = uploadPayload(r, {'me': 'acct-me', 'a': 'acct-a'});
      final back = recordFromServer(
        {'id': r.id, ...payload},
        {'acct-me': 'me', 'acct-a': 'a'},
      );
      expect(back.remote, isTrue);
      expect(back.nets['me'], 60);
      expect(back.nets['a'], -40);
      // 冇帳號嘅 b、c 變成牌局內臨時玩家，唔會撞名
      expect(back.nets.keys.where((k) => k.startsWith('g:1:')).length, 2);
      expect(back.netBetween('me', 'a'), 40);
    });

    test('未連結嘅帳號用 u: 前綴', () {
      final back = recordFromServer(
        {
          'id': 's',
          'title': 'T',
          'startedAt': 0,
          'players': [
            {'key': 'k1', 'name': '我', 'userId': 'acct-me', 'net': 5},
            {'key': 'k2', 'name': '阿明', 'userId': 'acct-ming', 'net': -5},
          ],
          'transfers': [
            {'from': 'k2', 'to': 'k1', 'amount': 5},
          ],
        },
        {'acct-me': 'me'},
      );
      expect(back.nets.keys, containsAll(['me', 'u:acct-ming']));
      expect(friendBalances('me', [back]).single.net, 5);
    });
  });

  group('頭像縮寫', () {
    test('中文取第一個字', () => expect(initialsFor('阿明'), '阿'));
    test('英文取頭兩個字首', () => expect(initialsFor('tony leung'), 'TL'));
    test('單個英文字', () => expect(initialsFor('kc'), 'K'));
    test('空白', () => expect(initialsFor('  '), '?'));
    test('emoji 唔會切爛', () => expect(initialsFor('🀄 王'), '🀄'));
  });

  group('場淨額比例分拆（輸俾邊個）', () {
    num between(List<TransferRecord> f, String a, String b) =>
        rec('t', DateTime(2026), {a: 0, b: 0}, transfers: f).netBetween(a, b);

    test('出銃：出銃者俾食糊者', () {
      final f = pairFlows([
        {'me': 8, 'a': -8, 'b': 0, 'c': 0},
      ]);
      expect(between(f, 'me', 'a'), 8);
      expect(between(f, 'me', 'b'), 0);
    });

    test('自摸：三家各自俾贏家', () {
      final f = pairFlows([
        {'me': -16, 'a': 48, 'b': -16, 'c': -16},
      ]);
      expect(between(f, 'me', 'a'), -16);
      expect(between(f, 'b', 'a'), -16);
    });

    test('一炮多響：出銃者分別俾兩個贏家', () {
      final f = pairFlows([
        {'me': -24, 'a': 8, 'b': 16, 'c': 0},
      ]);
      expect(between(f, 'a', 'me'), 8);
      expect(between(f, 'b', 'me'), 16);
    });

    test('半銃一炮多響：按比例分，尾數唔會唔見', () {
      final hand = {'w1': 5, 'w2': 5, 'd': -6, 'x': -4};
      final f = pairFlows([hand]);
      final total = f.fold<num>(0, (s, t) => s + t.amount);
      expect(total, 10);
      expect(between(f, 'w1', 'd') + between(f, 'w2', 'd'), 6);
      expect(between(f, 'w1', 'x') + between(f, 'w2', 'x'), 4);
    });

    test('幾鋪對沖之後只剩淨額，同每人淨輸贏一致', () {
      final hands = [
        {'me': 8, 'a': -8, 'b': 0, 'c': 0},
        {'me': -32, 'a': 32, 'b': 0, 'c': 0},
        {'me': 16, 'a': 0, 'b': -16, 'c': 0},
      ];
      final f = pairFlows(hands);
      expect(between(f, 'me', 'a'), -8);
      expect(between(f, 'me', 'b'), 0); // 場淨額：兩個輸家唔互轉
      final r = rec(
          's',
          DateTime(2026),
          {
            'me': -8,
            'a': 24,
            'b': -16,
            'c': 0,
          },
          transfers: f);
      final sumWithFriends = friendBalances('me', [
        r,
      ]).fold<num>(0, (s, b) => s + b.net);
      expect(sumWithFriends, r.nets['me']);
    });

    test('自己表現較好就唔會顯示輸俾佢（唔受找數路線影響）', () {
      // 我贏 64、阿強輸 16，但係找數可能叫阿強俾第三者。
      final hands = [
        {'me': 64, 'k': -16, 'x': -48, 'y': 0},
      ];
      final f = pairFlows(hands);
      expect(between(f, 'me', 'k'), 16);
    });
  });
}
