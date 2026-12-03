// G-P1-07：記鋪可多選 winner（一炮多響）；包自摸僅自摸；零和。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/screens/record_hand_sheet.dart';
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

  testWidgets('G-P1-07：一炮多響多選 winner＋零和；包自摸僅自摸可見', (tester) async {
    final path =
        '$inMemoryDatabasePath/p107-${DateTime.now().microsecondsSinceEpoch}';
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
        title: 'p107',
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

    expect(find.textContaining('一炮多響'), findsOneWidget);
    expect(find.byKey(const Key('record-bao')), findsNothing);

    await tester.tap(find.byKey(const Key('record-winner-a')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('record-winner-c')));
    await settle(tester);
    expect(find.byKey(const Key('record-multi-winner-hint')), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'B'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('record-submit')));
    await settle(tester);

    expect(game.session.hands.length, 1);
    expect(game.session.hands.first.winnerIds.length, 2);
    final nets = game.session.nets();
    expect(nets.values.fold<int>(0, (a, b) => a + b), 0);

    // 再開：自摸可見包自摸，唔見多選提示路徑
    await tester.tap(find.text('open-record'));
    await settle(tester);
    await tester.tap(find.widgetWithText(SwitchListTile, '2. 自摸'));
    await settle(tester);
    expect(find.byKey(const Key('record-bao')), findsOneWidget);
    expect(find.textContaining('自摸只可一位'), findsOneWidget);
  });
}
