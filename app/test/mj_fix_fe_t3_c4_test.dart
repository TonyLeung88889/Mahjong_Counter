// MJ-FIX-FE：FE-T3 找數二次確認；FE-C4 清章自摸固定 1.5、開枱無倍數選擇。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/screens/settlement_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/widgets/confirm_settle.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> pumpHome(WidgetTester tester, Widget home) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 4000);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  await settle(tester);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('FE-C4：開枱顯示固定 1.5，無倍數選擇 chips', (tester) async {
    final path =
        '$inMemoryDatabasePath/fe-c4-${DateTime.now().microsecondsSinceEpoch}';
    late GameRepository repo;
    await tester.runAsync(() async {
      repo = GameRepository(await AppDatabase.openAt(path));
    });
    await pumpHome(
      tester,
      SetupScreen(repo: repo, api: ApiClient(), onStarted: () {}),
    );
    // G-P1-05：進階規則預設摺疊——先展開再驗 FE-C4 文案
    expect(find.byKey(const Key('setup-advanced-rules')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('setup-advanced-rules')));
    await tester.tap(find.byKey(const Key('setup-advanced-rules')));
    await settle(tester);
    expect(find.byKey(const Key('hk-self-draw-fixed')), findsOneWidget);
    expect(find.textContaining('自摸固定'), findsWidgets);
    expect(find.textContaining('開枱不可改'), findsOneWidget);
    // 不應再有 1.0 / 2.0 倍數選擇（舊版 Segmented／ChoiceChip）
    expect(find.text('×1'), findsNothing);
    expect(find.text('×2'), findsNothing);
    expect(find.text('1.0'), findsNothing);
  });

  testWidgets('FE-T3：確認找數先彈二次確認；取消不鎖定', (tester) async {
    final path =
        '$inMemoryDatabasePath/fe-t3-${DateTime.now().microsecondsSinceEpoch}';
    late GameRepository repo;
    late GameController game;
    await tester.runAsync(() async {
      repo = GameRepository(await AppDatabase.openAt(path));
      final players = [
        for (final e in [('a', 'A'), ('b', 'B'), ('c', 'C'), ('d', 'D')])
          Player(id: e.$1, name: e.$2),
      ];
      for (final p in players) {
        await repo.upsertPlayer(p);
      }
      final s = await repo.createSession(
        title: 't3',
        players: players,
        rules: const RuleSet(
          selfDrawMultiplier: defaultSelfDrawMultiplier,
          zimoRuleVersion: currentZimoRuleVersion,
        ),
      );
      game = GameController(s, repo);
      await game.record(
        HandDraft(
          type: HandType.discard,
          winnerIds: ['a'],
          discarderId: 'b',
          faan: 10,
        ),
      );
    });

    await pumpHome(
      tester,
      GameScope(controller: game, child: const SettlementScreen()),
    );
    expect(game.locked, isFalse);
    await tester.ensureVisible(find.byKey(const Key('confirm-settle')));
    await tester.tap(find.byKey(const Key('confirm-settle')));
    await settle(tester);
    expect(find.text(confirmSettleTitle), findsOneWidget);
    expect(find.textContaining('不可還原'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancel-confirm-settle')));
    await settle(tester);
    expect(game.locked, isFalse);
    expect(game.session.isSettled, isFalse);

    await tester.tap(find.byKey(const Key('confirm-settle')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('confirm-settle-ok')));
    await settle(tester);
    expect(game.session.isSettled, isTrue);
  });
}
