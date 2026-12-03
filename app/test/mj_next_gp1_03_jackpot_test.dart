// G-P1-03：清章 Jackpot 開關；跑馬／德州無開關。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/screens/table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> pumpSettle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> expandAdvanced(WidgetTester tester) async {
  final tile = find.byKey(const Key('setup-advanced-rules'));
  if (tile.evaluate().isEmpty) return;
  await tester.ensureVisible(tile);
  await tester.tap(tile);
  await pumpSettle(tester);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  Future<GameRepository> repo() async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    return GameRepository(db);
  }

  Future<void> openSetup(WidgetTester tester, GameRepository r,
      {GameMode mode = GameMode.hongKong}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 3000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: SetupScreen(
          repo: r,
          initialMode: mode,
          onStarted: () {},
        ),
      ),
    );
    await pumpSettle(tester);
  }

  testWidgets('清章見 Jackpot 開關，預設關', (tester) async {
    final r = await repo();
    await openSetup(tester, r);
    await expandAdvanced(tester);
    expect(find.byKey(const Key('hk-jackpot')), findsOneWidget);
    final tile =
        tester.widget<SwitchListTile>(find.byKey(const Key('hk-jackpot')));
    expect(tile.value, isFalse);
  });

  testWidgets('跑馬開枱無 Jackpot 開關', (tester) async {
    final r = await repo();
    await openSetup(tester, r, mode: GameMode.paoma);
    expect(find.byKey(const Key('hk-jackpot')), findsNothing);
    expect(find.textContaining('Jackpot'), findsNothing);
  });

  testWidgets('德州開枱無 Jackpot 開關', (tester) async {
    final r = await repo();
    await openSetup(tester, r, mode: GameMode.poker);
    expect(find.byKey(const Key('hk-jackpot')), findsNothing);
  });

  testWidgets('開 Jackpot 寫入 rules_json', (tester) async {
    final r = await repo();
    await openSetup(tester, r);
    await expandAdvanced(tester);
    await tester.ensureVisible(find.byKey(const Key('hk-jackpot')));
    await tester.tap(find.byKey(const Key('hk-jackpot')));
    await tester.pump();
    final tile =
        tester.widget<SwitchListTile>(find.byKey(const Key('hk-jackpot')));
    expect(tile.value, isTrue);

    await r.saveLastRules(null, const RuleSet(jackpotEnabled: true));
    await openSetup(tester, r);
    await expandAdvanced(tester);
    expect(
      tester.widget<SwitchListTile>(find.byKey(const Key('hk-jackpot'))).value,
      isTrue,
    );
  });


  testWidgets('進行中枱面無 Jackpot 開關', (tester) async {
    final r = await repo();
    final players = [
      const Player(id: 'a', name: '阿明'),
      const Player(id: 'b', name: '阿強'),
      const Player(id: 'c', name: '阿珍'),
      const Player(id: 'd', name: '阿芬'),
    ];
    final session = await r.createSession(
      title: 'jp',
      players: players,
      rules: const RuleSet(jackpotEnabled: true),
    );
    final game = GameController(session, r);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: game,
          child: TableScreen(onExit: () {}),
        ),
      ),
    );
    await pumpSettle(tester);
    expect(find.byKey(const Key('hk-jackpot')), findsNothing);
    expect(find.byKey(const Key('table-jackpot-pool')), findsOneWidget);
    // API 拒中途改
    expect(
      game.refuseJackpotRuleChange(const RuleSet(jackpotEnabled: false)),
      isFalse,
    );
    expect(game.error, contains('SESSION_LOCKED'));
    expect(game.rules.jackpotEnabled, isTrue);
  });

  test('repo tryReplaceSessionRules 拒 Jackpot 偷改', () async {
    final r = await repo();
    final session = await r.createSession(
      title: 'jp2',
      players: const [
        Player(id: 'a', name: '阿明'),
        Player(id: 'b', name: '阿強'),
        Player(id: 'c', name: '阿珍'),
        Player(id: 'd', name: '阿芬'),
      ],
      rules: const RuleSet(jackpotEnabled: false),
    );
    final ok = await r.tryReplaceSessionRules(
      session.id,
      const RuleSet(jackpotEnabled: true),
    );
    expect(ok, isFalse);
    final loaded = await r.loadSession(session.id);
    expect(loaded!.rules.jackpotEnabled, isFalse);
  });

}
