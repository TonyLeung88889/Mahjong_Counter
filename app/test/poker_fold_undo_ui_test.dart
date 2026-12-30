import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/screens/poker_table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GameRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    final path =
        '$inMemoryDatabasePath/poker-fu-${DateTime.now().microsecondsSinceEpoch}';
    final db = await AppDatabase.openAt(path);
    repo = GameRepository(db);
  });

  test('auto fold-win, tracked pot, undo, seat1 button', () async {
    final players = [
      Player(id: 'a', name: 'A'),
      Player(id: 'b', name: 'B'),
      Player(id: 'c', name: 'C'),
    ];
    for (final p in players) {
      await repo.upsertPlayer(p);
    }
    final session = await repo.createSession(
      title: 'pk',
      players: players,
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(
          mode: PokerMode.noChips,
          buyInChips: 1000,
          buyInMoney: 100,
          smallBlind: 1,
          bigBlind: 2,
        ),
      ),
    );
    final game = GameController(session, repo);
    await game.ensurePokerState();
    // 避免 loadAvatars 標咗 me 令到唔可以代操作
    game.mePlayerId = null;
    expect(game.pokerState!.buttonIndex, 0);

    await game.pokerStartHand();
    expect(game.pokerState!.handInProgress, isTrue);
    expect(game.pokerState!.buttonIndex, 0);

    Future<void> actAsCurrent(Future<void> Function() fn) async {
      final id = game.players[game.pokerState!.actingIndex].id;
      game.mePlayerId = id;
      await fn();
      game.mePlayerId = null;
    }

    await actAsCurrent(() => game.pokerNext()); // A call
    await actAsCurrent(() => game.pokerFoldActing()); // B
    await actAsCurrent(() => game.pokerFoldActing()); // C → auto
    expect(game.pokerState!.handInProgress, isFalse);
    expect(game.session.hands, isNotEmpty);
    expect(game.session.hands.last.winnerIds, ['a']);
    final aNet = game.session.hands.last.deltas
        .firstWhere((d) => d.playerId == 'a')
        .amount;
    expect(aNet, greaterThan(0));

    expect(game.pokerCanUndo, isTrue);
    await game.pokerUndo();
    expect(game.pokerState!.handInProgress, isTrue);
    expect(game.session.hands, isEmpty);
  });

  testWidgets('UI: no 彩池; contrast Raise; slider depth', (tester) async {
    final session = GameSession(
      id: 'g',
      title: '德州',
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
      'folded': [],
      'stoodUp': [],
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(controller: g, child: const PokerTableScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.dragUntilVisible(
      find.byKey(const Key('poker-raise')),
      find.byType(ListView),
      const Offset(0, -120),
    );
    await tester.ensureVisible(find.byKey(const Key('poker-raise')));
    await tester.pump();
    final raiseBtn =
        tester.widget<FilledButton>(find.byKey(const Key('poker-raise')));
    expect(raiseBtn.style?.foregroundColor?.resolve({}), Colors.white);

    await tester.tap(find.byKey(const Key('poker-raise')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('poker-raise-slider-wrap')), findsOneWidget);
    expect(find.byKey(const Key('poker-raise-slider')), findsOneWidget);
    expect(find.textContaining('彩池'), findsNothing);
  });
}
