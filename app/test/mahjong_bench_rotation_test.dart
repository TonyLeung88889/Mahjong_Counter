import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/screens/table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

late GameRepository repo;

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> pump(WidgetTester tester, Widget home) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(420, 4000);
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
    await deleteDatabase('mahjong_bench_rotation.sqlite');
  });

  Future<void> open(WidgetTester tester) => tester.runAsync(() async {
        repo = GameRepository(
          await AppDatabase.openAt('mahjong_bench_rotation.sqlite'),
        );
      });

  testWidgets('清章開枱可加超過4人進候補排隊，但冇跑馬仔輪換控制列', (tester) async {
    await open(tester);
    await pump(
      tester,
      SetupScreen(
        repo: repo,
        api: ApiClient(),
        initialMode: GameMode.hongKong,
        onStarted: () {},
      ),
    );

    expect(find.byKey(const Key('setup-paoma-auto-rotate')), findsNothing);
    expect(find.byKey(const Key('setup-seat-plus')), findsOneWidget);

    await tester.tap(find.byKey(const Key('setup-seat-plus')));
    await settle(tester);

    expect(find.byKey(const ValueKey('seat-4')), findsOneWidget);
    expect(find.text('候補 1（排隊）'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('seat-4')), '阿五');
    await settle(tester);

    await tester.tap(find.byKey(const Key('start-game')));
    await settle(tester);

    expect(find.byKey(const Key('paoma-rotation-bar')), findsNothing);
    expect(find.byKey(const Key('off-table-bench-panel')), findsOneWidget);
    await tester.tap(find.byKey(const Key('off-table-bench-panel')));
    await settle(tester);
    expect(find.byKey(const Key('off-table-bench-overlay')), findsOneWidget);
    expect(find.text('阿五'), findsOneWidget);

    // 直接由同頁展開嘅候補浮動面板拖拉「阿五」到東位替換
    final benchCenter = tester.getCenter(find.text('阿五'));
    final seatCenter =
        tester.getCenter(find.byKey(const ValueKey('seat-drop-0')));
    final gesture = await tester.startGesture(benchCenter);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(seatCenter);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await settle(tester);

    // 拖放成功後自動收返細圓圈，且東位變成阿五
    expect(find.byKey(const Key('off-table-bench-overlay')), findsNothing);
    expect(find.byKey(const Key('off-table-bench-panel')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('seat-card-0')),
        matching: find.text('阿五'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('跑馬仔開枱可加超過4人、預設開自動輪換，並於牌枱清晰顯示輪換按鈕', (tester) async {
    await open(tester);
    await pump(
      tester,
      SetupScreen(
        repo: repo,
        api: ApiClient(),
        initialMode: GameMode.paoma,
        onStarted: () {},
      ),
    );

    expect(find.byKey(const Key('setup-paoma-auto-rotate')), findsOneWidget);

    await tester.tap(find.byKey(const Key('setup-seat-plus')));
    await settle(tester);

    expect(find.byKey(const ValueKey('seat-4')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('seat-4')), '阿明');
    await settle(tester);

    await tester.tap(find.byKey(const Key('start-game')));
    await settle(tester);

    expect(find.byKey(const Key('paoma-rotation-bar')), findsOneWidget);
    expect(find.byKey(const Key('paoma-rotation-toggle')), findsOneWidget);
    expect(find.text('自動輪換：開'), findsOneWidget);
    expect(find.byKey(const Key('paoma-dealer-cycle')), findsOneWidget);
    expect(find.byKey(const Key('paoma-add-bench')), findsOneWidget);
    expect(find.text('1. 阿明'), findsOneWidget);

    await tester.tap(find.byKey(const Key('paoma-rotation-toggle')));
    await settle(tester);

    expect(find.text('自動輪換：關（點此開啟）'), findsOneWidget);
    expect(find.byKey(const Key('paoma-add-bench')), findsOneWidget);
  });

  testWidgets('牌枱支援透過換人掣同直接拖拉互換場上兩位玩家座位，並可一鍵還原', (tester) async {
    await open(tester);
    late GameController game;
    await tester.runAsync(() async {
      const ps = [
        Player(id: 'p1', name: '東家一'),
        Player(id: 'p2', name: '南家二'),
        Player(id: 'p3', name: '西家三'),
        Player(id: 'p4', name: '北家四'),
      ];
      for (final p in ps) {
        await repo.upsertPlayer(p);
      }
      final s = await repo.createSession(
        title: '換位測試局',
        players: ps,
        rules: RuleSet.hongKongFull,
      );
      game = GameController((await repo.loadSession(s.id))!, repo);
    });

    await pump(
      tester,
      GameScope(
        controller: game,
        child: TableScreen(onExit: () {}, onDeleted: () {}),
      ),
    );

    // 1. 經座位右上角「換人掣」互換東位同南位
    await tester.tap(find.byKey(const ValueKey('seat-swap-0')));
    await settle(tester);
    expect(find.byKey(const Key('swap-seat-exchange-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('swap-seat-exchange-1')));
    await settle(tester);

    expect(game.players[0].id, 'p2');
    expect(game.players[1].id, 'p1');
    expect(game.session.departed, isEmpty);

    // 2. Undo 應一次過還原兩個座位
    await tester.runAsync(() async {
      await game.undo();
      await game.idle;
    });
    await settle(tester);
    expect(game.players[0].id, 'p1');
    expect(game.players[1].id, 'p2');

    // 3. 直接喺牌枱拖拉 seat-card-0 去 seat-drop-1 互換座位
    final fromCenter =
        tester.getCenter(find.byKey(const ValueKey('seat-card-0')));
    final toCenter =
        tester.getCenter(find.byKey(const ValueKey('seat-drop-1')));
    final gesture = await tester.startGesture(fromCenter);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(toCenter);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await settle(tester);

    expect(game.players[0].id, 'p2');
    expect(game.players[1].id, 'p1');

    // 4. 由 SQLite 重載後座位仍然保持互換後結果
    await tester.runAsync(() async {
      await game.idle;
      final reloaded = await repo.loadSession(game.session.id);
      expect(reloaded, isNotNull);
      expect(reloaded!.players[0].id, 'p2');
      expect(reloaded.players[1].id, 'p1');
    });
  });
}
