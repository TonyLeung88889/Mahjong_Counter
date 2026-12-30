import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/friend_balances_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('對每個牌友累計淨輸時顯示 淨贏緊人（0人）與說明對話框', (tester) async {
    late GameRepository repo;
    final api = ApiClient();
    await tester.runAsync(() async {
      final db = await AppDatabase.openAt(inMemoryDatabasePath);
      repo = GameRepository(db);
      await repo.wipeAll();
      const wm = Player(id: 'wm', name: 'wm');
      const a = Player(id: 'a', name: 'A');
      const b = Player(id: 'b', name: 'B');
      for (final p in [wm, a, b]) {
        await repo.upsertPlayer(p);
      }
      await repo.setMePlayerId(wm.id);
      // 第 1 場：wm 單場贏 +100（A -60、B -40）
      await repo.createDirectSettledSession(
        title: '第 1 場',
        players: const [wm, a, b],
        nets: const {'wm': 100, 'a': -60, 'b': -40},
        mode: GameMode.hongKong,
        date: DateTime(2026, 12, 1),
      );
      // 第 2 場：wm 輸 -300（A +180、B +120）→ 累計對 A -120、對 B -80
      await repo.createDirectSettledSession(
        title: '第 2 場',
        players: const [wm, a, b],
        nets: const {'wm': -300, 'a': 180, 'b': 120},
        mode: GameMode.hongKong,
        date: DateTime(2026, 12, 2),
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: FriendBalancesScreen(repo: repo, api: api),
      ),
    );
    await _settle(tester);

    expect(find.text('按牌友累計淨額統計'), findsOneWidget);
    expect(find.text('淨輸俾人（2人）'), findsOneWidget);
    expect(find.text('淨贏緊人（0人）'), findsOneWidget);
    expect(find.text('總淨額'), findsOneWidget);

    await tester.tap(find.byKey(const Key('friend-balances-help')));
    await _settle(tester);
    expect(find.text('頂部總數點樣計？'), findsOneWidget);
    expect(find.textContaining('按「人頭累計淨額」分開加總'), findsOneWidget);
  });

  testWidgets('有淨贏亦有人淨輸時分別顯示對應人數', (tester) async {
    late GameRepository repo;
    final api = ApiClient();
    await tester.runAsync(() async {
      final db = await AppDatabase.openAt(inMemoryDatabasePath);
      repo = GameRepository(db);
      await repo.wipeAll();
      const wm = Player(id: 'wm', name: 'wm');
      const a = Player(id: 'a', name: 'A');
      const b = Player(id: 'b', name: 'B');
      for (final p in [wm, a, b]) {
        await repo.upsertPlayer(p);
      }
      await repo.setMePlayerId(wm.id);
      // 第 1 場：wm 贏 A +100
      await repo.createDirectSettledSession(
        title: '贏 A',
        players: const [wm, a],
        nets: const {'wm': 100, 'a': -100},
        mode: GameMode.hongKong,
        date: DateTime(2026, 12, 1),
      );
      // 第 2 場：wm 輸 B -250
      await repo.createDirectSettledSession(
        title: '輸 B',
        players: const [wm, b],
        nets: const {'wm': -250, 'b': 250},
        mode: GameMode.hongKong,
        date: DateTime(2026, 12, 2),
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: FriendBalancesScreen(repo: repo, api: api),
      ),
    );
    await _settle(tester);

    expect(find.text('淨輸俾人（1人）'), findsOneWidget);
    expect(find.text('淨贏緊人（1人）'), findsOneWidget);
    expect(find.text('總淨額'), findsOneWidget);
  });
}
