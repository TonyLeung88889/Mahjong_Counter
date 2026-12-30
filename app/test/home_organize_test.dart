import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/day_session_repository.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/home_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/tutorial/tutorial.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    suppressAutoTutorial = true;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('同日同圈子多場獨立局可偵測並合併做全日局，且唔會重複計帳', () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    final repo = GameRepository(db);
    await repo.wipeAll();
    final dayRepo = DaySessionRepository(db, repo);

    const me = Player(id: 'me', name: '我');
    const a = Player(id: 'a', name: 'A');
    const b = Player(id: 'b', name: 'B');
    const c = Player(id: 'c', name: 'C');
    for (final p in [me, a, b, c]) {
      await repo.upsertPlayer(p);
    }
    await repo.setMePlayerId(me.id);

    final g1 = await repo.createGroup('大學局');
    final g2 = await repo.createGroup('公司局');

    // 同日（12/10）同圈子（g1）兩場已找數
    await repo.createDirectSettledSession(
      title: '12/10 午場',
      players: const [me, a, b, c],
      nets: const {'me': 100, 'a': -100, 'b': 0, 'c': 0},
      mode: GameMode.hongKong,
      date: DateTime(2026, 12, 10, 14, 0),
      groupId: g1.id,
    );
    await repo.createDirectSettledSession(
      title: '12/10 晚場',
      players: const [me, a, b, c],
      nets: const {'me': -40, 'a': 40, 'b': 0, 'c': 0},
      mode: GameMode.paoma,
      date: DateTime(2026, 12, 10, 20, 0),
      groupId: g1.id,
    );
    // 不同日（12/11）同圈子（g1）一場 → 唔應被合併
    await repo.createDirectSettledSession(
      title: '12/11 單場',
      players: const [me, a, b, c],
      nets: const {'me': 50, 'a': -50, 'b': 0, 'c': 0},
      mode: GameMode.hongKong,
      date: DateTime(2026, 12, 11, 15, 0),
      groupId: g1.id,
    );
    // 同日（12/10）不同圈子（g2）一場 → 唔應同 g1 合併
    await repo.createDirectSettledSession(
      title: '12/10 公司局',
      players: const [me, a, b, c],
      nets: const {'me': 20, 'a': -20, 'b': 0, 'c': 0},
      mode: GameMode.hongKong,
      date: DateTime(2026, 12, 10, 16, 0),
      groupId: g2.id,
    );
    // 同日（12/10）無圈子兩場 → 唔屬於同圈子，唔應合併
    await repo.createDirectSettledSession(
      title: '12/10 無圈子1',
      players: const [me, a],
      nets: const {'me': 10, 'a': -10},
      mode: GameMode.poker,
      date: DateTime(2026, 12, 10, 12, 0),
    );
    await repo.createDirectSettledSession(
      title: '12/10 無圈子2',
      players: const [me, a],
      nets: const {'me': 10, 'a': -10},
      mode: GameMode.poker,
      date: DateTime(2026, 12, 10, 13, 0),
    );

    final ledgerBefore = await repo.ledgerFor(me.id);
    final totalBefore = ledgerBefore
        .firstWhere((r) => r.otherId == a.id && r.groupId == '')
        .netFromMyView;

    final mergeable = await dayRepo.findMergeableSameDayGroups();
    expect(mergeable.length, 1);
    expect(mergeable.first.date, '2026-12-10');
    expect(mergeable.first.groupId, g1.id);
    expect(mergeable.first.sessionIds.length, 2);

    final merged = await dayRepo.mergeSameDayGroup(
      date: mergeable.first.date,
      groupId: mergeable.first.groupId,
    );
    expect(merged.games.length, 2);
    expect(merged.isSettled, isTrue);
    expect(merged.combinedNets()[me.id], 60);
    expect(merged.combinedNets()[a.id], -60);

    // 合併唔可以重複改動 pair_balances
    final ledgerAfter = await repo.ledgerFor(me.id);
    final totalAfter = ledgerAfter
        .firstWhere((r) => r.otherId == a.id && r.groupId == '')
        .netFromMyView;
    expect(totalAfter, totalBefore);

    // 再補多一場同日同圈子獨立局 → 應偵測到可併入現有全日局
    await repo.createDirectSettledSession(
      title: '12/10 宵夜場',
      players: const [me, a, b, c],
      nets: const {'me': 20, 'a': -20, 'b': 0, 'c': 0},
      mode: GameMode.hongKong,
      date: DateTime(2026, 12, 10, 23, 0),
      groupId: g1.id,
    );
    final mergeable2 = await dayRepo.findMergeableSameDayGroups();
    expect(mergeable2.length, 1);
    expect(mergeable2.first.existingDaySessionId, merged.id);
    final merged2 = await dayRepo.mergeSameDayGroup(
      date: '2026-12-10',
      groupId: g1.id,
    );
    expect(merged2.id, merged.id);
    expect(merged2.games.length, 3);
    expect(await dayRepo.findMergeableSameDayGroups(), isEmpty);
  });

  testWidgets('主頁支援分類篩選、玩法篩選、新舊排序切換、以及一鍵合併統一垂直全日局清單', (tester) async {
    late GameRepository repo;
    late String g1Id;
    late String g2Id;
    final api = ApiClient();

    await tester.runAsync(() async {
      final db = await AppDatabase.openAt(inMemoryDatabasePath);
      repo = GameRepository(db);
      await repo.wipeAll();
      const me = Player(id: 'me', name: '我');
      const a = Player(id: 'a', name: 'A');
      const b = Player(id: 'b', name: 'B');
      const c = Player(id: 'c', name: 'C');
      for (final p in [me, a, b, c]) {
        await repo.upsertPlayer(p);
      }
      await repo.setMePlayerId(me.id);
      final g1 = await repo.createGroup('大學局');
      final g2 = await repo.createGroup('公司局');
      g1Id = g1.id;
      g2Id = g2.id;

      await repo.createDirectSettledSession(
        title: '舊場大學跑馬',
        players: const [me, a, b, c],
        nets: const {'me': 50, 'a': -50, 'b': 0, 'c': 0},
        mode: GameMode.paoma,
        date: DateTime(2026, 12, 1, 14, 0),
        groupId: g1Id,
      );
      await repo.createDirectSettledSession(
        title: '舊場大學清章',
        players: const [me, a, b, c],
        nets: const {'me': 30, 'a': -30, 'b': 0, 'c': 0},
        mode: GameMode.hongKong,
        date: DateTime(2026, 12, 1, 18, 0),
        groupId: g1Id,
      );
      await repo.createDirectSettledSession(
        title: '新場公司德州',
        players: const [me, a],
        nets: const {'me': -20, 'a': 20},
        mode: GameMode.poker,
        date: DateTime(2026, 12, 5, 20, 0),
        groupId: g2Id,
      );
    });

    await tester.binding.setSurfaceSize(const Size(360, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: HomeScreen(repo: repo, api: api),
      ),
    );
    await _settle(tester);

    // 手機窄屏下「麻雀發燒友」必須單行橫排顯示，絕唔可以打豎換行
    final titleSize = tester.getSize(find.text('麻雀發燒友'));
    expect(titleSize.height, lessThan(48));
    expect(titleSize.width, greaterThan(titleSize.height));

    // 預設新至舊：「新場公司德州」排喺「舊場大學跑馬」前面
    final yNewBefore = tester.getTopLeft(find.text('新場公司德州')).dy;
    final yOldBefore = tester.getTopLeft(find.text('舊場大學跑馬')).dy;
    expect(yNewBefore, lessThan(yOldBefore));

    // 切換成舊至新
    await tester.tap(find.byKey(const Key('home-sort-toggle')));
    await _settle(tester);
    expect(find.text('舊至新'), findsOneWidget);
    final yNewAfter = tester.getTopLeft(find.text('新場公司德州')).dy;
    final yOldAfter = tester.getTopLeft(find.text('舊場大學跑馬')).dy;
    expect(yOldAfter, lessThan(yNewAfter));

    // 按分類篩選：只睇「公司局」
    await tester.tap(find.byKey(Key('home-filter-group-$g2Id')));
    await _settle(tester);
    expect(find.text('新場公司德州'), findsOneWidget);
    expect(find.text('舊場大學跑馬'), findsNothing);

    // 切返「全部分類」
    await tester.tap(find.byKey(const Key('home-filter-group-all')));
    await _settle(tester);
    expect(find.byKey(const Key('home-merge-day-sessions')), findsOneWidget);

    // 打開合併 sheet 並合併「2026-12-01 · 大學局」
    await tester.tap(find.byKey(const Key('home-merge-day-sessions')));
    await _settle(tester);
    await tester.tap(find.byKey(Key('merge-day-group-2026-12-01-$g1Id')));
    await _settle(tester);

    // 合併後：全部玩法／全部分類直接喺主清單顯示全日局，細項子場唔再出現
    expect(find.byKey(const Key('home-merge-day-sessions')), findsNothing);
    expect(find.text('舊場大學跑馬'), findsNothing);
    expect(find.text('舊場大學清章'), findsNothing);
    expect(find.text('12/1 大學局 全日局'), findsOneWidget);
    expect(find.text('新場公司德州'), findsOneWidget);

    // 喺「舊至新」排序下，12/1 全日局應排喺 12/5 獨立局上面
    final yDayOldFirst = tester.getTopLeft(find.text('12/1 大學局 全日局')).dy;
    final yPokerOldFirst = tester.getTopLeft(find.text('新場公司德州')).dy;
    expect(yDayOldFirst, lessThan(yPokerOldFirst));

    // 切去「跑馬仔」玩法篩選 → 睇得到全日局入面嘅跑馬仔局
    await tester.tap(find.byKey(const Key('home-filter-mode-paoma')));
    await _settle(tester);
    expect(find.text('舊場大學跑馬'), findsOneWidget);
    expect(find.text('舊場大學清章'), findsNothing);
    expect(find.text('新場公司德州'), findsNothing);

    // 切去「清章」玩法篩選 → 只睇清章局
    await tester.tap(find.byKey(const Key('home-filter-mode-hongKong')));
    await _settle(tester);
    expect(find.text('舊場大學清章'), findsOneWidget);
    expect(find.text('舊場大學跑馬'), findsNothing);
    expect(find.text('新場公司德州'), findsNothing);

    // 切去「德州撲克」玩法篩選 → 只睇德州撲克局
    await tester.tap(find.byKey(const Key('home-filter-mode-poker')));
    await _settle(tester);
    expect(find.text('新場公司德州'), findsOneWidget);
    expect(find.text('舊場大學跑馬'), findsNothing);

    // 切返「全部玩法」→ 還原乾淨嘅全日局＋未合併單場統一清單
    await tester.tap(find.byKey(const Key('home-filter-mode-all')));
    await _settle(tester);
    expect(find.text('12/1 大學局 全日局'), findsOneWidget);
    expect(find.text('舊場大學跑馬'), findsNothing);
    expect(find.text('舊場大學清章'), findsNothing);
  });

  test('空全日局加單場獨立局（總場數 < 2）唔應出現喺合併清單', () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    final repo = GameRepository(db);
    await repo.wipeAll();
    final dayRepo = DaySessionRepository(db, repo);

    const me = Player(id: 'me', name: '我');
    const a = Player(id: 'a', name: 'A');
    await repo.upsertPlayer(me);
    await repo.upsertPlayer(a);
    await repo.setMePlayerId(me.id);
    final g = await repo.createGroup('單場圈');

    await dayRepo.create(
      title: '12/12 空全日局',
      date: '2026-12-12',
      groupId: g.id,
      players: const [me, a],
    );
    await repo.createDirectSettledSession(
      title: '12/12 單場',
      players: const [me, a],
      nets: const {'me': 50, 'a': -50},
      mode: GameMode.poker,
      date: DateTime(2026, 12, 12, 20, 0),
      groupId: g.id,
    );

    expect(await dayRepo.findMergeableSameDayGroups(), isEmpty);
  });

  test('deduplicateGroupsByName 會自動合併同名圈子並保留已同步圈子', () async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    final repo = GameRepository(db);
    await repo.wipeAll();

    const me = Player(id: 'me', name: '我');
    const a = Player(id: 'a', name: 'A');
    await repo.upsertPlayer(me);
    await repo.upsertPlayer(a);

    final now = DateTime.now().millisecondsSinceEpoch;
    await db.db.insert('groups', {
      'id': 'grp-local',
      'name': '老友圈',
      'created_at': now - 1000,
      'updated_at': now - 1000,
    });
    await db.db.insert('groups', {
      'id': 'grp-synced',
      'name': ' 老友圈 ',
      'created_at': now,
      'updated_at': now,
      'synced_at': now,
    });
    await repo.createDirectSettledSession(
      title: '本地舊局',
      players: const [me, a],
      nets: const {'me': 100, 'a': -100},
      mode: GameMode.hongKong,
      date: DateTime(2026, 12, 14, 20, 0),
      groupId: 'grp-local',
    );

    final merged = await repo.deduplicateGroupsByName();
    expect(merged, 1);
    final groups = await repo.allGroups();
    expect(groups.length, 1);
    expect(groups.single.id, 'grp-synced');
    final records = await repo.settledRecords();
    expect(records.single.groupId, 'grp-synced');
  });

  testWidgets('窄屏 360px 放大字體（1.3x）主頁卡片與篩選列唔會爆框', (tester) async {
    late GameRepository repo;
    final api = ApiClient();

    await tester.runAsync(() async {
      final db = await AppDatabase.openAt(inMemoryDatabasePath);
      repo = GameRepository(db);
      await repo.wipeAll();
      const me = Player(id: 'me', name: '我');
      const a = Player(id: 'a', name: '阿明');
      const b = Player(id: 'b', name: '阿強');
      const c = Player(id: 'c', name: '阿珍');
      for (final p in [me, a, b, c]) {
        await repo.upsertPlayer(p);
      }
      await repo.setMePlayerId(me.id);
      final g = await repo.createGroup('超長名字嘅週末麻雀老友圈子');
      await repo.createDirectSettledSession(
        title: '2026年聖誕前夕跑馬仔加清章馬拉松長標題測試牌局',
        players: const [me, a, b, c],
        nets: const {'me': 120, 'a': -40, 'b': -40, 'c': -40},
        mode: GameMode.paoma,
        date: DateTime(2026, 12, 20, 21, 0),
        groupId: g.id,
      );
    });

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(1.3),
          ),
          child: child!,
        ),
        home: HomeScreen(repo: repo, api: api),
      ),
    );
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('麻雀發燒友'), findsOneWidget);
    expect(find.text('2026年聖誕前夕跑馬仔加清章馬拉松長標題測試牌局'), findsOneWidget);
  });
}
