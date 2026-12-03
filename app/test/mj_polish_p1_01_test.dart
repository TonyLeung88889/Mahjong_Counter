// G-P1-01：找數精簡／原貌切換；原貌加總＝淨額；可複製。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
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

  testWidgets('G-P1-01：可切原貌；複製掣存在', (tester) async {
    final path =
        '$inMemoryDatabasePath/p101-${DateTime.now().microsecondsSinceEpoch}';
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
        title: 'p101',
        players: players,
        rules: const RuleSet(
          selfDrawMultiplier: defaultSelfDrawMultiplier,
          zimoRuleVersion: currentZimoRuleVersion,
        ),
      );
      game = GameController(s, repo);
      await game.record(HandDraft(
        type: HandType.discard,
        winnerIds: ['a'],
        discarderId: 'b',
        faan: 3,
      ));
      await game.record(HandDraft(
        type: HandType.discard,
        winnerIds: ['c'],
        discarderId: 'a',
        faan: 5,
      ));
    });

    await pumpHome(
      tester,
      GameScope(controller: game, child: const SettlementScreen()),
    );

    expect(find.byKey(const Key('settle-mode')), findsOneWidget);
    expect(find.text('精簡'), findsOneWidget);
    expect(find.text('原貌'), findsOneWidget);
    expect(find.text('複製找數'), findsOneWidget);

    final compactCount = game.session.settlement().length;
    final originalCount = game.session.originalSettlement().length;
    expect(originalCount >= compactCount, isTrue);

    await tester.ensureVisible(find.text('原貌'));
    await tester.tap(find.text('原貌'));
    await settle(tester);
    expect(find.byKey(const Key('settle-original-checksum')), findsOneWidget);

    final nets = game.session.nets();
    final realized = {for (final id in nets.keys) id: 0};
    for (final t in game.session.originalSettlement()) {
      realized[t.fromId] = realized[t.fromId]! - t.amount;
      realized[t.toId] = realized[t.toId]! + t.amount;
    }
    expect(realized, nets);
  });
}
