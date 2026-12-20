import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/live/host_control.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/sync/sync_service.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;

  test('自動佔位名（玩家1～99）邊界判斷；未連結佔位名唔列作候選人，玩家100／實名／已連結帳號保留', () {
    expect(isAutoPlaceholderPlayerName('玩家1'), isTrue);
    expect(isAutoPlaceholderPlayerName('玩家4'), isTrue);
    expect(isAutoPlaceholderPlayerName(' 玩家 12 '), isTrue);
    expect(isAutoPlaceholderPlayerName('玩家99'), isTrue);
    expect(isAutoPlaceholderPlayerName('玩家100'), isFalse);
    expect(isAutoPlaceholderPlayerName('玩家0'), isFalse);
    expect(isAutoPlaceholderPlayerName('玩家A'), isFalse);
    expect(isAutoPlaceholderPlayerName('老玩家1'), isFalse);
    expect(isAutoPlaceholderPlayerName('阿明'), isFalse);

    final cands = buildCandidates(
      localPlayers: const [
        (id: 'p1', name: '玩家1'),
        (id: 'p2', name: '玩家2'),
        (id: 'p3', name: '玩家3'),
        (id: 'p4', name: '玩家4'),
        (id: 'p99', name: '玩家99'),
        (id: 'p100', name: '玩家100'),
        (id: 'p-linked', name: '玩家1'),
        (id: 'p-ming', name: '阿明'),
      ],
      accountLinks: const {'p-linked': 'acc-1'},
      friends: const [],
    );
    expect(cands.map((c) => c.playerId), ['p100', 'p-linked', 'p-ming']);
  });

  test('連結本機玩家（含中途入替玩家）去帳號後，舊已找數牌局自動標為待同步並附帶 userId；重覆連結同帳號唔會誤標', () async {
    final appDb = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(appDb.db.close);
    final repo = GameRepository(appDb);

    final me = Player(id: 'p-me', name: '我');
    final ming = Player(id: 'p-ming', name: '阿明');
    final p3 = Player(id: 'p-3', name: '玩家3');
    final p4 = Player(id: 'p-4', name: '玩家4');
    final keung = Player(id: 'p-keung', name: '阿強');
    final group = await repo.createGroup('大學局');

    final session = await repo.createSession(
      title: '未註冊前牌局',
      players: [me, ming, p3, p4],
      rules: RuleSet.hongKongFull,
      groupId: group.id,
    );
    // 自動佔位名唔應該被加進圈子成員
    final members = await repo.groupMembers(group.id);
    expect(members.map((p) => p.name), contains('阿明'));
    expect(members.map((p) => p.name), isNot(contains('玩家3')));
    expect(members.map((p) => p.name), isNot(contains('玩家4')));

    // 中途換人：阿強入替玩家3
    await repo.insertSwap(
      session.id,
      SeatSwap(
        afterHand: 0,
        seq: 0,
        seat: 2,
        outgoing: p3,
        incoming: keung,
      ),
    );

    await repo.settleSession(session);
    await repo.markSynced(session.id);
    expect(await repo.unsyncedIds(), isEmpty);

    // 1. 之後阿明註冊咗帳號並連結 → 舊牌局自動標為待同步
    await repo.linkAccount(ming.id, 'acc-ming');
    expect(await repo.unsyncedIds(), contains(session.id));

    final links = await repo.accountLinks();
    final record = (await repo.syncRecords()).single;
    final payload = uploadPayload(record, links);
    final players = (payload['players'] as List).cast<Map<String, dynamic>>();
    final mingRow = players.firstWhere((p) => p['key'] == ming.id);
    expect(mingRow['userId'], 'acc-ming');

    // 同步後，再次以同一 accountId 呼叫 linkAccount 唔應該重覆標為待同步
    await repo.markSynced(session.id);
    await repo.linkAccount(ming.id, 'acc-ming');
    expect(await repo.unsyncedIds(), isEmpty);

    // 2. 中途入替嘅阿強日後連結帳號 → 同一場舊牌局亦應自動標為待同步
    await repo.linkAccount(keung.id, 'acc-keung');
    expect(await repo.unsyncedIds(), contains(session.id));
  });

  testWidgets('開枱頁唔會顯示玩家1～4做可選 chip，但會顯示實名本機玩家「阿明」；留空座位會自動顯示 hint',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 4000);
    addTearDown(tester.view.reset);

    final appDb = await tester.runAsync(
      () => AppDatabase.openAt(inMemoryDatabasePath),
    );
    addTearDown(() async => tester.runAsync(() => appDb!.db.close()));
    final repo = GameRepository(appDb!);

    await tester.runAsync(() async {
      await repo.upsertPlayer(Player(id: 'p1', name: '玩家1'));
      await repo.upsertPlayer(Player(id: 'p2', name: '玩家2'));
      await repo.upsertPlayer(Player(id: 'p3', name: '玩家3'));
      await repo.upsertPlayer(Player(id: 'p4', name: '玩家4'));
      await repo.upsertPlayer(Player(id: 'p-ming', name: '阿明'));
    });

    await tester.pumpWidget(
      MaterialApp(
        home: SetupScreen(repo: repo, onStarted: () {}),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    expect(find.widgetWithText(ChoiceChip, '阿明'), findsWidgets);
    expect(find.widgetWithText(ChoiceChip, '玩家1'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '玩家2'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '玩家3'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '玩家4'), findsNothing);
    expect(find.text('留空自動叫「玩家2」'), findsOneWidget);
  });

  test('對方帳號拉落已補連嘅雲端牌局（importHostedGame）：正確對應到自己本機身份，且唔會誤標為待上傳',
      () async {
    final appDb = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(appDb.db.close);
    final repo = GameRepository(appDb);

    // 模擬阿明部機：已經有自己嘅本機身份 ming-local-me 連住 acc-ming
    final mingLocalMe = await repo.ensureMePlayer(
      accountId: 'acc-ming',
      displayName: '阿明',
    );

    // 枱主補連後上傳到伺服器嘅牌局
    final hostSession = GameSession(
      id: 'sess-from-host-1',
      title: '未註冊前嘅麻雀局',
      players: [
        Player(id: 'host-p-me', name: '枱主'),
        Player(id: 'host-p-ming', name: '阿明'),
        Player(id: 'host-p-3', name: '玩家3'),
        Player(id: 'host-p-4', name: '玩家4'),
      ],
      rules: RuleSet.hongKongFull,
      status: SessionStatus.settled,
      settledAt: DateTime.fromMillisecondsSinceEpoch(1700003600000),
    );
    final rawGame = encodeSession(hostSession);
    final players = [
      {'key': 'host-p-me', 'name': '枱主', 'userId': 'acc-host', 'net': 0},
      {'key': 'host-p-ming', 'name': '阿明', 'userId': 'acc-ming', 'net': 0},
      {'key': 'host-p-3', 'name': '玩家3', 'userId': null, 'net': 0},
      {'key': 'host-p-4', 'name': '玩家4', 'userId': null, 'net': 0},
    ];

    await importHostedGame(
      repo,
      rawGame,
      players,
      markSynced: true,
      settledAtMs: 1700003600000,
    );

    // 1. 唔應該出現「未同步」，避免對方部機誤 PUT 去伺服器撞 409 NOT_HOST
    expect(await repo.unsyncedIds(), isEmpty);
    // 2. 牌局座位入面嘅阿明已經自動對應到 mingLocalMe
    final imported = await repo.loadSession('sess-from-host-1');
    expect(imported, isNotNull);
    expect(imported!.initialPlayers.map((p) => p.id), contains(mingLocalMe));
    // 3. 枱主帳號亦已記低連結
    expect(await repo.playerForAccount('acc-host'), 'host-p-me');
  });

  test('uniqueUnlinkedLocalId 唔會將自動佔位名（玩家1）誤併成好友', () {
    final hit = uniqueUnlinkedLocalId(
      name: '玩家1',
      localPlayers: const [(id: 'p1', name: '玩家1')],
      accountLinks: const {},
    );
    expect(hit, isNull);

    final realHit = uniqueUnlinkedLocalId(
      name: '阿明',
      localPlayers: const [(id: 'p-ming', name: '阿明')],
      accountLinks: const {},
    );
    expect(realHit, 'p-ming');
  });

  test('importCloudStub 匯入雲端摘要時會重用本機已連結身份，唔會拆走自己帳號連結亦唔會標待同步',
      () async {
    final appDb = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(appDb.db.close);
    final repo = GameRepository(appDb);

    final mingLocalMe = await repo.ensureMePlayer(
      accountId: 'acc-ming',
      displayName: '阿明',
    );

    await repo.importCloudStub({
      'id': 'sess-stub-1',
      'title': '舊雲端牌局摘要',
      'startedAt': 1700000000000,
      'settledAt': 1700003600000,
      'players': [
        {'key': 'host-p-me', 'name': '枱主', 'userId': 'acc-host', 'net': 40},
        {'key': 'host-p-ming', 'name': '阿明', 'userId': 'acc-ming', 'net': -40},
        {'key': 'host-p-3', 'name': '玩家3', 'userId': null, 'net': 0},
        {'key': 'host-p-4', 'name': '玩家4', 'userId': null, 'net': 0},
      ],
    });

    // 唔會拆走自己原本嘅本機身份
    expect(await repo.playerForAccount('acc-ming'), mingLocalMe);
    expect(await repo.unsyncedIds(), isEmpty);
    final seatRows = await repo.db.query(
      'seats',
      where: 'session_id = ?',
      whereArgs: ['sess-stub-1'],
    );
    expect(seatRows.map((r) => r['player_id']), contains(mingLocalMe));
  });

  test('將未連結本機玩家連結到已連帳號：合併成單一玩家、對帳合計不重複、戰績齊全、只標新合併牌局待同步',
      () async {
    final appDb = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(appDb.db.close);
    final repo = GameRepository(appDb);

    final me = Player(id: 'p-me', name: '我');
    final oldFriend = Player(id: 'p-old-1234', name: '1234');
    final newLocal = Player(id: 'p-new-1234', name: '1234');
    final p3 = Player(id: 'p-3', name: '玩家3');
    final p4 = Player(id: 'p-4', name: '玩家4');

    await repo.upsertPlayer(me);
    await repo.setMePlayerId(me.id);
    await repo.upsertPlayer(oldFriend);
    await repo.linkAccount(oldFriend.id, 'acc-1234', markSessionsPending: false);

    // 場 1：原本已連結好友 oldFriend 贏 $12
    final s1 = await repo.createSession(
      title: '舊已連牌局',
      players: [me, oldFriend, p3, p4],
      rules: RuleSet.hongKongFull,
    );
    final h1 = HandResult(
      index: 0,
      type: HandType.discard,
      winnerIds: [oldFriend.id],
      discarderId: me.id,
      faan: 3,
      deltas: [
        PlayerDelta(playerId: oldFriend.id, amount: 12, hu: 1),
        PlayerDelta(playerId: me.id, amount: -12, chong: 1),
      ],
    );
    s1.restore(hands: [h1]);
    await repo.insertHand(s1.id, h1);
    await repo.settleSession(s1);
    await repo.markSynced(s1.id);

    // 場 2：未連結本機玩家 newLocal 贏 $12
    final s2 = await repo.createSession(
      title: '未連本機牌局',
      players: [me, newLocal, p3, p4],
      rules: RuleSet.hongKongFull,
    );
    final h2 = HandResult(
      index: 0,
      type: HandType.discard,
      winnerIds: [newLocal.id],
      discarderId: me.id,
      faan: 3,
      deltas: [
        PlayerDelta(playerId: newLocal.id, amount: 12, hu: 1),
        PlayerDelta(playerId: me.id, amount: -12, chong: 1),
      ],
    );
    s2.restore(hands: [h2]);
    await repo.insertHand(s2.id, h2);
    await repo.settleSession(s2);
    await repo.markSynced(s2.id);
    expect(await repo.unsyncedIds(), isEmpty);

    // 將 newLocal 連結到 acc-1234 → 合併入 oldFriend
    await repo.linkAccount(newLocal.id, 'acc-1234');

    final players = await repo.allPlayers();
    expect(players.map((p) => p.id), contains(oldFriend.id));
    expect(players.map((p) => p.id), isNot(contains(newLocal.id)));
    expect(await repo.playerForAccount('acc-1234'), oldFriend.id);

    final ledger = await repo.ledgerFor(me.id);
    final totalRows = ledger.where((r) => r.groupId.isEmpty).toList();
    expect(totalRows, hasLength(1));
    expect(totalRows.single.otherId, oldFriend.id);
    expect(totalRows.single.gamesCount, 2);
    expect(totalRows.single.netFromMyView, -24);

    final records = await repo.settledRecords();
    expect(records, hasLength(2));
    for (final rec in records) {
      expect(rec.nets[oldFriend.id], 12);
      expect(rec.nets.containsKey(newLocal.id), isFalse);
    }

    final unsynced = await repo.unsyncedIds();
    expect(unsynced, [s2.id]);
  });
}
