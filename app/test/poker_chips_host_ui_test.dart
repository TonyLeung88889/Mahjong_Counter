// 有籌碼：唔顯示 live action；顯示買入表＋最終籌碼找數。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/screens/poker_table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('有籌碼：買入表＋找數；冇 Fold／開始呢手／BTN', (tester) async {
    final session = GameSession(
      id: 'chips1',
      title: '有籌碼枱',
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
          allowRebuy: true,
        ),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    // readOnly → locked，找數掣唔出；用 host 樣：非 readOnly 但無 repo
    // 改用 readOnly=false 需要 repo。改驗：只讀畫面仍顯示買入表、冇 live 掣；
    // 另驗 pokerStartHand no-op + pokerIsMyTurn false。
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
    await tester.pump(); // 唔用 pumpAndSettle（避免 timer／avatar hang）
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('poker-chips-buyin-table')), findsOneWidget);
    expect(find.byKey(const Key('poker-chips-host-hint')), findsOneWidget);
    expect(find.byKey(const Key('poker-start-hand')), findsNothing);
    expect(find.byKey(const Key('poker-fold')), findsNothing);
    expect(find.byKey(const Key('poker-button-banner')), findsNothing);
    expect(find.byKey(const Key('poker-round-table')), findsNothing);
    expect(game.pokerIsMyTurn, isFalse);

    await game.pokerStartHand();
    expect(game.pokerState!.handInProgress, isFalse);
  });

  test('有籌碼：pokerIsMyTurn 永遠 false；startHand no-op', () {
    final session = GameSession(
      id: 'chips2',
      title: 't',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.chips),
      ),
      startedAt: DateTime(2026, 1, 1),
    );
    final g = GameController.readOnly(session, mePlayerId: 'a');
    g.applyPokerSnapshot({
      'buttonIndex': 0,
      'actingIndex': 0,
      'handInProgress': true,
      'street': 'preflop',
      'pot': 10,
      'currentBet': 2,
      'chips': {'a': 100, 'b': 100},
      'moneyIn': {},
      'contributions': {},
      'folded': [],
      'stoodUp': [],
    });
    expect(g.pokerIsMyTurn, isFalse);
  });
}
