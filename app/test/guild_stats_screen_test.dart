import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/models.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/guild_stats_screen.dart';

class _FakeStatsApi extends ApiClient {
  _FakeStatsApi(this.payload);
  final Map<String, dynamic> payload;

  @override
  Future<Map<String, dynamic>> groupStats(String groupId) async => payload;
}

void main() {
  testWidgets('圈子戰績支援全部／每年／每年每月切換篩選', (tester) async {
    final api = _FakeStatsApi({
      'groupId': 'g1',
      'games': 4,
      'members': [
        {'id': 'u1', 'username': 'alice', 'displayName': '阿明', 'net': 100, 'games': 4},
        {'id': 'u2', 'username': 'bob', 'displayName': '阿強', 'net': 10, 'games': 4},
      ],
      'byYear': [
        {
          'year': 2026,
          'games': 3,
          'members': [
            {'id': 'u2', 'username': 'bob', 'displayName': '阿強', 'net': 50, 'games': 3},
            {'id': 'u1', 'username': 'alice', 'displayName': '阿明', 'net': 0, 'games': 3},
          ],
        },
        {
          'year': 2025,
          'games': 1,
          'members': [
            {'id': 'u1', 'username': 'alice', 'displayName': '阿明', 'net': 100, 'games': 1},
            {'id': 'u2', 'username': 'bob', 'displayName': '阿強', 'net': -40, 'games': 1},
          ],
        },
      ],
      'byMonth': [
        {
          'key': '2026-03',
          'year': 2026,
          'month': 3,
          'games': 1,
          'members': [
            {'id': 'u1', 'username': 'alice', 'displayName': '阿明', 'net': 20, 'games': 1},
            {'id': 'u2', 'username': 'bob', 'displayName': '阿強', 'net': -20, 'games': 1},
          ],
        },
        {
          'key': '2026-01',
          'year': 2026,
          'month': 1,
          'games': 2,
          'members': [
            {'id': 'u2', 'username': 'bob', 'displayName': '阿強', 'net': 70, 'games': 2},
            {'id': 'u1', 'username': 'alice', 'displayName': '阿明', 'net': -20, 'games': 2},
          ],
        },
        {
          'key': '2025-11',
          'year': 2025,
          'month': 11,
          'games': 1,
          'members': [
            {'id': 'u1', 'username': 'alice', 'displayName': '阿明', 'net': 100, 'games': 1},
            {'id': 'u2', 'username': 'bob', 'displayName': '阿強', 'net': -40, 'games': 1},
          ],
        },
      ],
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuildStatsScreen(
          api: api,
          group: const SavedGroup(id: 'g1', name: '牌友公會'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 預設：全部
    expect(find.text('累計戰績'), findsOneWidget);
    expect(find.text('共 4 場'), findsOneWidget);
    expect(find.text('阿明'), findsOneWidget);

    // 切換到「每年」：預設顯示最新年份 2026年
    await tester.tap(find.text('每年'));
    await tester.pumpAndSettle();
    expect(find.text('共 3 場'), findsOneWidget);

    // 點選 2025年
    await tester.tap(find.text('2025年'));
    await tester.pumpAndSettle();
    expect(find.text('共 1 場'), findsOneWidget);

    // 切換到「每年每月」：承接已選 2025年，顯示 2025年11月
    await tester.tap(find.text('每年每月'));
    await tester.pumpAndSettle();
    expect(find.text('2025年11月'), findsOneWidget);

    // 改選 2026年，顯示 2026年3月 同 2026年1月
    await tester.tap(find.text('2026年'));
    await tester.pumpAndSettle();
    expect(find.text('2026年3月'), findsOneWidget);
    expect(find.text('2026年1月'), findsOneWidget);

    // 再揀「1月」，只留 2026年1月
    await tester.tap(find.text('1月'));
    await tester.pumpAndSettle();
    expect(find.text('2026年1月'), findsOneWidget);
    expect(find.text('2026年3月'), findsNothing);
    expect(find.text('共 2 場'), findsOneWidget);
  });
}
