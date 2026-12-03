// P0：跑馬「槓／豬」唔應出現德州買入（ExtraKind.pokerBuyIn 串線）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/screens/extra_sheet.dart';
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

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('P0：跑馬槓／豬無德州買入；有放槓／明槓／暗槓／追豬', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 4000);
    addTearDown(tester.view.reset);

    final path =
        '$inMemoryDatabasePath/p0-paoma-${DateTime.now().microsecondsSinceEpoch}';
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
        title: '跑馬P0',
        players: players,
        rules: RuleSet.paomaDefault,
      );
      game = GameController(s, repo);
    });

    expect(game.rules.isPaoma, isTrue);
    expect(game.rules.isPoker, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: game,
          child: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => showExtraSheet(context, game),
                child: const Text('open-extra'),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('open-extra'));
    await settle(tester);

    expect(find.text('槓／追豬'), findsOneWidget);
    expect(find.text('放槓'), findsOneWidget);
    expect(find.text('明槓'), findsOneWidget);
    expect(find.text('暗槓'), findsOneWidget);
    expect(find.text('追豬'), findsOneWidget);
    expect(find.text('德州買入'), findsNothing);
    expect(find.textContaining('德州'), findsNothing);
  });
}
