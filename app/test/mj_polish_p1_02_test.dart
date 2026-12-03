// G-P1-02：已找數場顯示「申請更正」入口（SESSION_LOCKED 路徑，唔直接 PUT 改帳）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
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

  testWidgets('G-P1-02：已找數＋已登入顯示申請更正', (tester) async {
    final path =
        '$inMemoryDatabasePath/p102-${DateTime.now().microsecondsSinceEpoch}';
    late GameController game;
    final api = ApiClient();
    api.baseUrl = 'https://mj.test';
    api.me = const RemoteUser(
      id: 'u1',
      username: 'host',
      displayName: 'Host',
      emailVerified: true,
    );

    await tester.runAsync(() async {
      final repo = GameRepository(await AppDatabase.openAt(path));
      final players = [
        for (final e in [('a', 'A'), ('b', 'B'), ('c', 'C'), ('d', 'D')])
          Player(id: e.$1, name: e.$2),
      ];
      for (final p in players) {
        await repo.upsertPlayer(p);
      }
      final s = await repo.createSession(
        title: 'p102',
        players: players,
        rules: const RuleSet(
          selfDrawMultiplier: defaultSelfDrawMultiplier,
          zimoRuleVersion: currentZimoRuleVersion,
        ),
      );
      game = GameController(s, repo, api: api);
      await game.markSettled();
    });

    expect(game.locked, isTrue);

    await pumpHome(
      tester,
      GameScope(controller: game, child: const SettlementScreen()),
    );

    expect(find.text('已找數'), findsOneWidget);
    expect(find.byKey(const Key('request-correction')), findsOneWidget);
    expect(find.byKey(const Key('confirm-settle')), findsNothing);
  });

  testWidgets('G-P1-02：本機模式已找數唔顯示申請更正', (tester) async {
    final path =
        '$inMemoryDatabasePath/p102b-${DateTime.now().microsecondsSinceEpoch}';
    late GameController game;

    await tester.runAsync(() async {
      final repo = GameRepository(await AppDatabase.openAt(path));
      final players = [
        for (final e in [('a', 'A'), ('b', 'B'), ('c', 'C'), ('d', 'D')])
          Player(id: e.$1, name: e.$2),
      ];
      for (final p in players) {
        await repo.upsertPlayer(p);
      }
      final s = await repo.createSession(
        title: 'p102b',
        players: players,
        rules: const RuleSet(
          selfDrawMultiplier: defaultSelfDrawMultiplier,
          zimoRuleVersion: currentZimoRuleVersion,
        ),
      );
      game = GameController(s, repo, api: ApiClient());
      await game.markSettled();
    });

    await pumpHome(
      tester,
      GameScope(controller: game, child: const SettlementScreen()),
    );

    expect(find.text('已找數'), findsOneWidget);
    expect(find.byKey(const Key('request-correction')), findsNothing);
  });

  test('G-P1-02：ApiException.isSessionLocked', () {
    final e = ApiException('locked', statusCode: 409, code: 'SESSION_LOCKED');
    expect(e.isSessionLocked, isTrue);
    expect(
      ApiException('x', statusCode: 409, code: 'OTHER').isSessionLocked,
      isFalse,
    );
  });
}
