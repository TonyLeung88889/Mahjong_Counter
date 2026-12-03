// P0 MJ-BUG-POKER-SETTLE：德州枱必須有「找數」入口。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/screens/poker_table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P0：無籌碼德州有 AppBar＋枱面找數', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2000);
    addTearDown(tester.view.reset);

    final session = GameSession(
      id: 'p0nc',
      title: '無籌碼',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
        Player(id: 'c', name: 'C'),
        Player(id: 'd', name: 'D'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.noChips),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final game = GameController.readOnly(session, mePlayerId: 'a');
    game.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 0,
      'handInProgress': false,
      'street': 'preflop',
      'pot': 0,
      'currentBet': 0,
      'chips': {'a': 0, 'b': 0, 'c': 0, 'd': 0},
      'moneyIn': {},
      'contributions': {},
      'folded': [],
      'stoodUp': [],
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: game,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('poker-settle')), findsOneWidget);
    expect(find.byKey(const Key('poker-nocards-settle')), findsOneWidget);
  });

  testWidgets('P0：有籌碼唯讀仍有找數入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2000);
    addTearDown(tester.view.reset);

    final session = GameSession(
      id: 'p0ch',
      title: '有籌碼',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
        Player(id: 'c', name: 'C'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(
          mode: PokerMode.chips,
          buyInChips: 1000,
          buyInMoney: 100,
        ),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final game = GameController.readOnly(session, mePlayerId: 'a');
    game.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 0,
      'handInProgress': false,
      'street': 'preflop',
      'pot': 0,
      'currentBet': 0,
      'chips': {'a': 1000, 'b': 1000, 'c': 1000},
      'moneyIn': {'a': 100, 'b': 100, 'c': 100},
      'contributions': {},
      'folded': [],
      'stoodUp': [],
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: game,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('poker-settle')), findsOneWidget);
    expect(find.byKey(const Key('poker-chips-settle-view')), findsOneWidget);
  });
}
