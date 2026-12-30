import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/stats/csv_export.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:scoring/scoring.dart';

void main() {
  group('CSV 匯出公式防注入與穩定次序', () {
    test('sessionsToCsv 會為公式前綴加單引號並按 RFC 4180 包裹逗號引號', () {
      final rec = SessionRecord(
        id: 'sess-uuid-001',
        title: '=HYPERLINK("http://evil.example","點擊"),局',
        startedAt: DateTime(2026, 2, 18, 20, 0),
        settledAt: DateTime(2026, 2, 18, 23, 0),
        mode: GameMode.hongKong,
        groupName: '+CMD|test',
        nets: const {'e': 120, 's': -40, 'w': -30, 'n': -50},
        names: const {
          'e': '@東家',
          's': '-南家',
          'w': '西家',
          'n': '北家',
        },
      );

      final csv = sessionsToCsv('e', [rec]);
      final lines = csv.trim().split('\n');
      expect(lines.length, 2);
      expect(lines[0], startsWith('場次UUID,日期,牌局名稱,玩法,圈子,玩家1,淨額1'));

      final row = lines[1];
      expect(row, contains('sess-uuid-001'));
      // 公式字元必須加上前置單引號，同時含逗號與雙引號會按 RFC 4180 包裹
      expect(row, contains('"\'=HYPERLINK(""http://evil.example"",""點擊""),局"'));
      expect(row, contains("'+CMD|test"));
      expect(row, contains("'@東家"));
      expect(row, contains("'-南家"));
      // 保留原始東／南／西／北座位順序（西家喺北家之前）
      expect(row.indexOf('西家'), lessThan(row.indexOf('北家')));
    });

    test('sessionHandsToCsv 會保護含公式前綴的玩家名', () {
      final session = GameSession(
        id: 'sess-hands-1',
        players: const [
          Player(id: 'a', name: '=SUM(1,2)'),
          Player(id: 'b', name: '南'),
          Player(id: 'c', name: '西'),
          Player(id: 'd', name: '北'),
        ],
        rules: const RuleSet(),
      );
      session.record(
        const HandDraft(
          type: HandType.discard,
          winnerIds: ['a'],
          discarderId: 'b',
          faan: 3,
        ),
      );
      final csv = sessionHandsToCsv(session);
      expect(csv, contains('"\'=SUM(1,2)"'));
      expect(csv, contains('sess-hands-1'));
    });
  });
}
