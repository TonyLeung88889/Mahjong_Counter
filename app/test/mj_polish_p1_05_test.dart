// G-P1-05：開枱進階預設摺疊；找數調整摺疊；記鋪主路徑（炸糊進進階）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/record_hand_sheet.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/screens/settlement_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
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

  testWidgets('G-P1-05：開枱進階規則預設摺疊，展開後可見自摸固定', (tester) async {
    final path =
        '$inMemoryDatabasePath/p105-setup-${DateTime.now().microsecondsSinceEpoch}';
    late GameRepository repo;
    await tester.runAsync(() async {
      repo = GameRepository(await AppDatabase.openAt(path));
    });
    await pumpHome(
      tester,
      SetupScreen(repo: repo, api: ApiClient(), onStarted: () {}),
    );

    expect(find.byKey(const Key('setup-advanced-rules')), findsOneWidget);
    expect(find.byKey(const Key('setup-guild-manage')), findsOneWidget);
    expect(find.text('開始記分'), findsOneWidget);
    expect(find.text('快捷玩法'), findsOneWidget);
    expect(find.text('進階規則'), findsOneWidget);
    expect(find.text('三番起糊'), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('setup-advanced-rules')));
    await tester.tap(find.byKey(const Key('setup-advanced-rules')));
    await settle(tester);
    expect(find.text('三番起糊'), findsOneWidget);
    expect(find.byKey(const Key('hk-self-draw-fixed')), findsOneWidget);
  });

  testWidgets('G-P1-05：找數調整金額預設摺疊', (tester) async {
    final path =
        '$inMemoryDatabasePath/p105-settle-${DateTime.now().microsecondsSinceEpoch}';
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
        title: 'p105',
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
          faan: 3,
        ),
      );
    });

    await pumpHome(
      tester,
      GameScope(controller: game, child: const SettlementScreen()),
    );

    expect(find.byKey(const Key('settle-adjust')), findsOneWidget);
    expect(find.byKey(const Key('confirm-settle')), findsOneWidget);
    expect(find.textContaining('調整金額'), findsOneWidget);
    expect(find.text('淨勝負'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('settle-adjust')));
    await tester.tap(find.byKey(const Key('settle-adjust')));
    await settle(tester);
    expect(find.byKey(const Key('settle-scale-0.5')), findsOneWidget);
  });

  testWidgets('G-P1-05：記鋪炸糊在進階；預設番可 3 擊入數', (tester) async {
    final path =
        '$inMemoryDatabasePath/p105-rec-${DateTime.now().microsecondsSinceEpoch}';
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
        title: 'p105r',
        players: players,
        rules: const RuleSet(
          selfDrawMultiplier: defaultSelfDrawMultiplier,
          zimoRuleVersion: currentZimoRuleVersion,
        ),
      );
      game = GameController(s, repo);
    });

    await pumpHome(
      tester,
      GameScope(
        controller: game,
        child: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showRecordHandSheet(context, game),
              child: const Text('open-record'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-record'));
    await settle(tester);

    expect(find.textContaining('約 3 擊'), findsOneWidget);
    expect(find.byKey(const Key('record-advanced')), findsOneWidget);
    expect(find.byKey(const Key('record-false-hu')), findsNothing);

    await tester.tap(find.widgetWithText(FilterChip, 'A'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'B'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('record-submit')));
    await settle(tester);

    expect(game.session.hands.length, 1);
    final nets = game.session.nets();
    expect(nets.values.fold<int>(0, (a, b) => a + b), 0);
  });
}
