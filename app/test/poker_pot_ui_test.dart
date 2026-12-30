import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/poker/poker_pot.dart';
import 'package:mahjong_counter/screens/poker_table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:scoring/scoring.dart';

void main() {
  test('pokerPotRaiseTo clamps to min / all-in', () {
    expect(
      pokerPotRaiseTo(
        pot: 100,
        currentBet: 10,
        have: 0,
        fraction: 0.5,
        minRaiseTo: 20,
        maxRaiseTo: 500,
      ),
      65, // 10 + 0.5*(100+10)
    );
    expect(
      pokerPotRaiseTo(
        pot: 8,
        currentBet: 2,
        have: 0,
        fraction: 0.25,
        minRaiseTo: 4,
        maxRaiseTo: 200,
      ),
      5,
    );
    // tiny pot → clamp up to min
    expect(
      pokerPotRaiseTo(
        pot: 0,
        currentBet: 2,
        have: 0,
        fraction: 0.25,
        minRaiseTo: 4,
        maxRaiseTo: 200,
      ),
      4,
    );
    // over stack → all-in
    expect(
      pokerPotRaiseTo(
        pot: 1000,
        currentBet: 10,
        have: 0,
        fraction: 1.0,
        minRaiseTo: 20,
        maxRaiseTo: 50,
      ),
      50,
    );
  });

  test('1/4 1/3 1/2 pot sizes', () {
    const pot = 120;
    const bet = 20;
    const have = 0;
    expect(
      pokerPotRaiseTo(
        pot: pot,
        currentBet: bet,
        have: have,
        fraction: 0.25,
        minRaiseTo: 40,
        maxRaiseTo: 9999,
      ),
      bet + ((pot + 20) * 0.25).round(),
    );
    expect(
      pokerPotRaiseTo(
        pot: pot,
        currentBet: bet,
        have: have,
        fraction: 1 / 3,
        minRaiseTo: 40,
        maxRaiseTo: 9999,
      ),
      bet + ((pot + 20) / 3).round(),
    );
    expect(
      pokerPotRaiseTo(
        pot: pot,
        currentBet: bet,
        have: have,
        fraction: 0.5,
        minRaiseTo: 40,
        maxRaiseTo: 9999,
      ),
      bet + ((pot + 20) * 0.5).round(),
    );
  });

  testWidgets('hand in progress shows pot; raise dialog has pot quick keys',
      (tester) async {
    final session = GameSession(
      id: 'g-pot',
      title: '德州Pot',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
        Player(id: 'c', name: 'C'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.noChips, bigBlind: 2),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final g = GameController.readOnly(session, mePlayerId: 'b');
    g.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 1,
      'handInProgress': true,
      'street': 'flop',
      'pot': 60,
      'currentBet': 10,
      'lastRaiseSize': 10,
      'chips': {'a': 90, 'b': 80, 'c': 100},
      'moneyIn': {},
      'contributions': {'a': 20, 'b': 10, 'c': 20},
      'betThisStreet': {'a': 10, 'b': 10, 'c': 10},
      'toAct': ['a', 'c'],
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
    expect(find.byKey(const Key('poker-pot-display')), findsOneWidget);
    expect(find.byKey(const Key('poker-pot-amount')), findsOneWidget);
    expect(find.text('60'), findsWidgets);
    // status card 可能喺 ListView 畫面外；滾落先 assert
    await tester.dragUntilVisible(
      find.byKey(const Key('poker-pot-status')),
      find.byType(ListView),
      const Offset(0, -80),
    );
    expect(find.byKey(const Key('poker-pot-status')), findsOneWidget);

    await tester.dragUntilVisible(
      find.byKey(const Key('poker-raise')),
      find.byType(ListView),
      const Offset(0, -100),
    );
    await tester.tap(find.byKey(const Key('poker-raise')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('poker-raise-quick-row')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-quick-1/4')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-quick-1/3')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-quick-1/2')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-quick-2/3')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-quick-pot')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-quick-2x')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-allin')), findsOneWidget);

    await tester.tap(find.byKey(const Key('poker-raise-quick-1/2')));
    await tester.pumpAndSettle();
    // 10 + 0.5*(60+0) since have=10==currentBet → callNeed 0 → 40
    final field = tester.widget<TextField>(
      find.byKey(const Key('poker-raise-amount')),
    );
    expect(field.controller?.text, '40');
  });

  testWidgets('side pots shown when contribution layers differ', (tester) async {
    final session = GameSession(
      id: 'g-side',
      title: '德州邊池',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
        Player(id: 'c', name: 'C'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.noChips),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final g = GameController.readOnly(session, mePlayerId: 'b');
    g.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 1,
      'handInProgress': true,
      'street': 'turn',
      'pot': 90,
      'currentBet': 40,
      'lastRaiseSize': 20,
      'chips': {'a': 0, 'b': 60, 'c': 80},
      'moneyIn': {},
      'contributions': {'a': 20, 'b': 40, 'c': 30},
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
    expect(find.byKey(const Key('poker-main-pot')), findsOneWidget);
    expect(find.byKey(const Key('poker-side-pot-1')), findsOneWidget);
  });

  test('pokerLiveSidePots does not split when nobody is all-in', () {
    final potsNoAllIn = pokerLiveSidePots(
      contributions: const {'a': 10, 'b': 20, 'c': 0},
      folded: const {},
      chips: const {'a': 990, 'b': 980, 'c': 1000},
    );
    expect(potsNoAllIn.length, 1);
    expect(potsNoAllIn.first.amount, 30);

    final potsWithAllIn = pokerLiveSidePots(
      contributions: const {'a': 20, 'b': 40, 'c': 40},
      folded: const {},
      chips: const {'a': 0, 'b': 960, 'c': 960},
    );
    expect(potsWithAllIn.length, 2);
    expect(potsWithAllIn[0].amount, 60);
    expect(potsWithAllIn[1].amount, 40);
  });
}
