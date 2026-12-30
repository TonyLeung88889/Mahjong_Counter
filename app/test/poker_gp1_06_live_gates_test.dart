// G-P1-06：無籌碼 live 權限／rollback／chips 無 action bar／outbox 去重。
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
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    final path =
        '$inMemoryDatabasePath/gp106-${DateTime.now().microsecondsSinceEpoch}';
    final db = await AppDatabase.openAt(path);
    repo = GameRepository(db);
  });

  GameSession noChipsSession() => GameSession(
        id: 'g-nc',
        title: '無籌碼',
        players: [
          Player(id: 'a', name: 'A'),
          Player(id: 'b', name: 'B'),
          Player(id: 'c', name: 'C'),
        ],
        rules: const RuleSet(
          name: '德州',
          mode: GameMode.poker,
          poker: PokerRules(mode: PokerMode.noChips, bigBlind: 2, smallBlind: 1),
        ),
        startedAt: DateTime(2026, 1, 1),
      );

  Map<String, dynamic> snap({required int acting, int pot = 3}) => {
        'buttonIndex': 0,
        'actingIndex': acting,
        'handInProgress': true,
        'street': 'preflop',
        'pot': pot,
        'currentBet': 2,
        'chips': {'a': 98, 'b': 99, 'c': 100},
        'moneyIn': {},
        'contributions': {'a': 2, 'b': 1, 'c': 0},
        'betThisStreet': {'a': 2, 'b': 1, 'c': 0},
        'folded': <String>[],
        'stoodUp': <String>[],
        'toAct': ['b', 'c', 'a'],
        'actionSeq': 2,
      };

  test('AC-1：非行動者 Fold／Call／Raise → NOT_YOUR_ACTION，pot／turn 不變', () async {
    final g = GameController.readOnly(noChipsSession(), mePlayerId: 'b');
    g.applyPokerSnapshot(snap(acting: 0)); // 輪到 A
    final potBefore = g.pokerState!.pot;
    final actingBefore = g.pokerState!.actingIndex;
    final chipsBefore = Map<String, int>.of(g.pokerState!.chips);

    expect(g.pokerIsMyTurn, isFalse);
    await g.pokerFoldActing();
    expect(g.error, 'NOT_YOUR_ACTION');
    expect(g.pokerState!.pot, potBefore);
    expect(g.pokerState!.actingIndex, actingBefore);
    expect(g.pokerState!.chips, chipsBefore);

    g.error = null;
    await g.pokerNext();
    expect(g.error, 'NOT_YOUR_ACTION');
    expect(g.pokerState!.pot, potBefore);

    g.error = null;
    await g.pokerRaiseTo(4);
    expect(g.error, 'NOT_YOUR_ACTION');
    expect(g.pokerState!.pot, potBefore);
    expect(g.pokerState!.actingIndex, actingBefore);
  });

  test('AC-1／4：sync reject flag → consume 撤回樂觀一手', () async {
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
          smallBlind: 1,
          bigBlind: 2,
        ),
      ),
    );
    final g = GameController(session, repo);
    await g.ensurePokerState();
    g.mePlayerId = null; // 本機枱主代撳
    await g.pokerStartHand();
    final potAfterBlinds = g.pokerState!.pot;
    g.mePlayerId = g.players[g.pokerState!.actingIndex].id;
    await g.pokerFoldActing(); // 樂觀 fold
    expect(g.pokerState!.folded.contains(g.mePlayerId), isTrue);

    await repo.setKv(
      GameController.pokerRejectKey(session.id),
      'NOT_YOUR_ACTION',
    );
    final consumed = await g.consumePokerServerReject();
    expect(consumed, isTrue);
    expect(g.error, 'NOT_YOUR_ACTION');
    expect(g.pokerState!.pot, potAfterBlinds);
    expect(g.pokerState!.folded, isEmpty);
    expect(await repo.getKv(GameController.pokerRejectKey(session.id)), isNull);
  });

  test('AC-3：outbox 同 client_id 重試唔入第二次（唔雙扣）', () async {
    final ok1 = await repo.enqueuePokerAction(
      sessionId: 's1',
      clientId: 'same-cid',
      seq: 1,
      playerId: 'a',
      action: {'type': 'call', 'amount': 2, 'client_id': 'same-cid'},
    );
    final ok2 = await repo.enqueuePokerAction(
      sessionId: 's1',
      clientId: 'same-cid',
      seq: 1,
      playerId: 'a',
      action: {'type': 'call', 'amount': 2, 'client_id': 'same-cid'},
    );
    expect(ok1, isTrue);
    expect(ok2, isFalse);
    expect((await repo.pendingPokerActions('s1')).length, 1);
  });

  testWidgets('AC-2：非枱主（readOnly）無「選贏家」；Fold 喺非自己回合 disabled',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2000);
    addTearDown(tester.view.reset);
    final g = GameController.readOnly(noChipsSession(), mePlayerId: 'b');
    g.applyPokerSnapshot(snap(acting: 0)); // 輪到 A → B 唔係行動者
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: g,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('poker-pick-winners')), findsNothing);
    expect(find.byKey(const Key('poker-fold')), findsOneWidget);
    final fold = tester.widget<OutlinedButton>(find.byKey(const Key('poker-fold')));
    expect(fold.onPressed, isNull);
    expect(find.byKey(const Key('poker-waiting')), findsOneWidget);
  });

  testWidgets('AC-5：chips 模式無 live Fold／Call／Raise bar', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2000);
    addTearDown(tester.view.reset);
    final session = GameSession(
      id: 'chips',
      title: '有籌碼',
      players: [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
      ],
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.chips, buyInChips: 1000, buyInMoney: 100),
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
      'moneyIn': {'a': 100, 'b': 100},
      'contributions': {},
      'folded': [],
      'stoodUp': [],
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: g,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('poker-fold')), findsNothing);
    expect(find.byKey(const Key('poker-check-call')), findsNothing);
    expect(find.byKey(const Key('poker-raise')), findsNothing);
    expect(find.byKey(const Key('poker-chips-buyin-table')), findsOneWidget);
    expect(g.pokerIsMyTurn, isFalse);
  });

  testWidgets('無籌碼模式：枱主可代未連結本機座位行動，且唔顯示 Rebuy', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2000);
    addTearDown(tester.view.reset);

    final players = [
      const Player(id: 'a', name: 'Host'),
      const Player(id: 'b', name: 'LocalSeat'),
      const Player(id: 'c', name: 'LinkedFriend'),
    ];
    for (final p in players) {
      await repo.upsertPlayer(p);
    }
    await repo.linkAccount('a', 'acc-host', markSessionsPending: false);
    await repo.linkAccount('c', 'acc-friend', markSessionsPending: false);

    final session = await repo.createSession(
      title: '無籌碼代操作',
      players: players,
      rules: const RuleSet(
        name: '德州',
        mode: GameMode.poker,
        poker: PokerRules(mode: PokerMode.noChips, smallBlind: 1, bigBlind: 2),
      ),
    );
    final g = GameController(session, repo);
    await g.ensurePokerState();
    g.mePlayerId = 'a';
    g.applyPokerSnapshot(snap(acting: 1)); // 輪到未連結本機座位 b

    expect(g.pokerIsHostActingForLocalSeat, isTrue);
    expect(g.pokerIsMyTurn, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: GameScope(
          controller: g,
          child: const PokerTableScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('無實體籌碼 · 記帳分數'), findsOneWidget);
    expect(find.textContaining('枱主代操作'), findsOneWidget);
    expect(find.textContaining('Rebuy'), findsNothing);
    final fold =
        tester.widget<OutlinedButton>(find.byKey(const Key('poker-fold')));
    expect(fold.onPressed, isNotNull);

    // 輪到已連結好友 c → 枱主唔可以代操作
    g.applyPokerSnapshot(snap(acting: 2));
    await tester.pump();
    expect(g.pokerIsHostActingForLocalSeat, isFalse);
    expect(g.pokerIsMyTurn, isFalse);
  });
}
