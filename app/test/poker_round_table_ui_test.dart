import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/screens/poker_table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:scoring/scoring.dart';

void main() {
  GameSession session() => GameSession(
        id: 'g-round',
        title: '德州圓桌',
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

  testWidgets('圓桌 key 同 All in 座位標示', (tester) async {
    final g = GameController.readOnly(session(), mePlayerId: 'b');
    g.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 1,
      'handInProgress': true,
      'street': 'flop',
      'pot': 40,
      'currentBet': 10,
      'lastRaiseSize': 10,
      'chips': {'a': 0, 'b': 80, 'c': 90, 'd': 100},
      'moneyIn': {},
      'contributions': {'a': 20, 'b': 10, 'c': 0, 'd': 0},
      'folded': [],
      'stoodUp': [],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: GameScope(
          controller: g,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('poker-round-table')), findsOneWidget);
    expect(find.byKey(const Key('seat-allin-badge-0')), findsOneWidget);
    expect(find.byKey(const Key('seat-btn-badge-0')), findsOneWidget);
    expect(find.text('All in'), findsWidgets);
  });
}
