import 'package:scoring/scoring.dart';
import 'package:test/test.dart';

const you = Player(id: 'you', name: '你');
const ming = Player(id: 'ming', name: '阿明');
const keung = Player(id: 'keung', name: '阿強');
const mei = Player(id: 'mei', name: '阿美');
const tony = Player(id: 'tony', name: 'Tony');

GameSession newSession() =>
    GameSession(id: 's', players: const [you, ming, keung, mei]);

HandDraft discard(String w, String d, int faan) => HandDraft(
      type: HandType.discard,
      winnerIds: [w],
      discarderId: d,
      faan: faan,
    );

int sum(Iterable<int> xs) => xs.fold(0, (a, b) => a + b);

void main() {
  group('中途換人', () {
    test('換人前後嘅鋪分別計返原本同新嘅人', () {
      final s = newSession();
      s.record(discard('ming', 'you', 3)); // 阿明 +8
      s.record(discard('you', 'ming', 4)); // 阿明 -16
      s.swap(seat: 1, incoming: tony); // 阿明走，Tony 入
      s.record(discard('tony', 'keung', 5)); // Tony +24
      s.record(discard('mei', 'tony', 3)); // Tony -8

      final st = s.standings();
      expect(st['ming']!.net, 8 - 16);
      expect(st['tony']!.net, 24 - 8);
      expect(st['ming']!.hu, 1);
      expect(st['tony']!.hu, 1);
      expect(st['tony']!.chong, 1);
      expect(s.players.map((p) => p.id), ['you', 'tony', 'keung', 'mei']);
      expect(s.participants.length, 5);
      expect(s.departed.single.id, 'ming');
    });

    test('離咗場嘅人唔可以再食糊／出銃', () {
      final s = newSession()..swap(seat: 1, incoming: tony);
      expect(() => s.record(discard('ming', 'you', 3)),
          throwsA(isA<ScoreException>()));
    });

    test('五個人找數：淨額歸零，離場者都有份', () {
      final s = newSession();
      s.record(discard('ming', 'you', 6)); // 阿明 +32
      s.swap(seat: 1, incoming: tony);
      s.record(discard('tony', 'keung', 3)); // Tony +8
      s.record(const HandDraft(
        type: HandType.selfDraw,
        winnerIds: ['mei'],
        faan: 4,
      )); // 阿美 +48，其他三家各 -16

      final nets = s.nets();
      expect(nets.length, 5);
      expect(sum(nets.values), 0);
      expect(nets['ming'], 32);
      final t = s.settlement();
      expect(sum(t.map((e) => e.amount)), sum(nets.values.where((v) => v > 0)));
      // 每人收付加埋等於淨額
      for (final id in nets.keys) {
        final got = sum(t.where((e) => e.toId == id).map((e) => e.amount)) -
            sum(t.where((e) => e.fromId == id).map((e) => e.amount));
        expect(got, nets[id], reason: id);
      }
      expect(s.settlementText(), contains('阿明'));
    });

    test('同一個人唔可以坐兩個位', () {
      final s = newSession();
      expect(() => s.swap(seat: 0, incoming: keung),
          throwsA(isA<ScoreException>()));
    });

    test('Undo：先還原換人，再還原之前嗰鋪', () {
      final s = newSession();
      s.record(discard('ming', 'you', 3));
      s.swap(seat: 1, incoming: tony);
      expect(s.lastEventIsSwap, isTrue);

      expect(s.undo(), isNull);
      expect(s.swaps, isEmpty);
      expect(s.players[1].id, 'ming');
      expect(s.hands.length, 1);

      expect(s.undo()!.index, 1);
      expect(s.hands, isEmpty);
    });

    test('換人之後有新鋪：Undo 先還原新鋪', () {
      final s = newSession();
      s.swap(seat: 1, incoming: tony);
      s.record(discard('tony', 'you', 3));
      expect(s.lastEventIsSwap, isFalse);
      s.undo();
      expect(s.hands, isEmpty);
      expect(s.players[1].id, 'tony');
      expect(s.lastEventIsSwap, isTrue);
    });

    test('離場嘅人可以返嚟，唔會重複計參與者', () {
      final s = newSession();
      s.swap(seat: 1, incoming: tony);
      s.record(discard('tony', 'you', 3));
      s.swap(seat: 1, incoming: ming);
      expect(s.participants.length, 5);
      expect(s.players[1].id, 'ming');
    });

    test('由資料庫重建：座位按換人次序還原', () {
      final a = newSession();
      a.record(discard('ming', 'you', 3));
      a.swap(seat: 1, incoming: tony);
      a.record(discard('tony', 'keung', 3));

      final b = newSession()..restore(hands: a.hands, swaps: a.swaps.reversed);
      expect(b.players[1].id, 'tony');
      expect(b.nets(), a.nets());
    });
  });

  group('流水', () {
    test('每鋪累計同換人按次序出現', () {
      final s = newSession();
      s.record(discard('ming', 'you', 3));
      s.swap(seat: 1, incoming: tony);
      s.record(discard('tony', 'keung', 3));

      final events = s.timeline();
      expect(events.length, 3);
      expect(events[0], isA<HandEvent>());
      expect(events[1], isA<SwapEvent>());
      final last = events[2] as HandEvent;
      expect(last.runningTotals['ming'], 8);
      expect(last.runningTotals['tony'], 8);
      expect(last.runningTotals['you'], -8);
      expect(sum(last.runningTotals.values), 0);
    });

    test('開局前換人排喺最頭', () {
      final s = newSession()..swap(seat: 0, incoming: tony);
      s.record(discard('tony', 'ming', 3));
      expect(s.timeline().first, isA<SwapEvent>());
    });
  });
}
