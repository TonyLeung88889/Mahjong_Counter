import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/screens/csv_import_screen.dart';
import 'package:mahjong_counter/stats/csv_export.dart';
import 'package:mahjong_counter/stats/csv_import.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:mahjong_counter/sync/sync_service.dart';
import 'package:scoring/scoring.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  group('parseSessionsCsv', () {
    test('parses template CSV (paired columns + extra 5th player beyond header)', () {
      final res = parseSessionsCsv(csvImportTemplate);
      expect(res.fatalError, isNull);
      expect(res.rows.length, 2);
      expect(res.validRows.length, 2);

      final first = res.rows[0];
      expect(first.title, '週末清章');
      expect(first.mode, GameMode.hongKong);
      expect(first.date.year, 2026);
      expect(first.date.month, 12);
      expect(first.date.day, 20);
      expect(first.players.length, 4);
      expect(first.sumNet, 0);

      final second = res.rows[1];
      expect(second.title, '跑馬仔5人局');
      expect(second.mode, GameMode.paoma);
      expect(second.players.length, 5);
      expect(second.sumNet, 0);
    });

    test('parses matrix table format with player names as headers', () {
      const csv = '\uFEFF日期,牌局名稱,玩法,圈子,Tony,阿明,阿強,阿珍,阿偉\n'
          '2026-12-18,週五德州,德州撲克,老友圈,500,-200,-300,,\n'
          '2026/12/19,,清章,,-\$100,+\$100,,,\n';
      final res = parseSessionsCsv(csv);
      expect(res.fatalError, isNull);
      expect(res.validRows.length, 2);

      expect(res.rows[0].mode, GameMode.poker);
      expect(res.rows[0].groupName, '老友圈');
      expect(res.rows[0].players.length, 3);
      expect(res.rows[0].sumNet, 0);

      expect(res.rows[1].mode, GameMode.hongKong);
      expect(res.rows[1].title, contains('2026-12-19'));
      expect(res.rows[1].players.length, 2);
      expect(res.rows[1].sumNet, 0);
    });

    test('parses packed players column format', () {
      const csv = 'date,title,mode,players\n'
          '2026-12-15,Pack Test,paoma,"Tony:250;Ben:-150;Cat:-100"\n';
      final res = parseSessionsCsv(csv);
      expect(res.fatalError, isNull);
      expect(res.validRows.length, 1);
      expect(res.rows.first.mode, GameMode.paoma);
      expect(res.rows.first.players.length, 3);
      expect(res.rows.first.sumNet, 0);
    });

    test('flags non-zero sum, duplicate players, and invalid mode per row', () {
      const csv = '日期,牌局名稱,玩法,玩家1,淨額1,玩家2,淨額2\n'
          '2026-12-20,唔平衡,清章,Tony,100,阿明,-50\n'
          '2026-12-20,重名,清章,Tony,100,tony,-100\n'
          '2026-12-20,錯玩法,十三張,Tony,100,阿明,-100\n'
          '2026-12-20,正常局,清章,Tony,100,阿明,-100\n';
      final res = parseSessionsCsv(csv);
      expect(res.fatalError, isNull);
      expect(res.rows.length, 4);
      expect(res.validRows.length, 1);
      expect(res.invalidRows.length, 3);
      expect(res.rows[0].errors.join(), contains('總和'));
      expect(res.rows[1].errors.join(), contains('重複玩家'));
      expect(res.rows[2].errors.join(), contains('唔認識嘅玩法'));
      expect(res.rows[3].isValid, isTrue);
    });

    test('ignores Jackpot and non-player metadata columns in matrix CSV', () {
      const csv = '日期,牌局名稱,玩法,圈子,Tony,阿明,阿強,阿珍,Jackpot,備註,Total\n'
          '2026-12-20,清章局,清章,老友圈,200,-100,-50,-50,50,測試,0\n';
      final res = parseSessionsCsv(csv);
      expect(res.fatalError, isNull);
      expect(res.validRows.length, 1);
      final names = res.validRows.single.players.map((p) => p.name).toSet();
      expect(names, {'Tony', '阿明', '阿強', '阿珍'});
      expect(names.contains('Jackpot'), isFalse);
      expect(names.contains('備註'), isFalse);
      expect(names.contains('Total'), isFalse);
    });

    test('sessionsToCsv export round-trips cleanly through parseSessionsCsv', () {
      final exported = sessionsToCsv('me', [
        SessionRecord(
          id: 's1',
          title: '週五清章',
          groupName: '老友圈',
          startedAt: DateTime(2026, 12, 20, 20),
          settledAt: DateTime(2026, 12, 20, 23),
          nets: const {'me': 300, 'a': -100, 'b': -150, 'c': -50},
          names: const {'me': 'Tony', 'a': '阿明', 'b': '阿強', 'c': '阿珍'},
          mode: GameMode.hongKong,
        ),
        SessionRecord(
          id: 's2',
          title: '德州5人',
          groupName: '德州圈',
          startedAt: DateTime(2026, 12, 21, 21),
          settledAt: DateTime(2026, 12, 22, 1),
          nets: const {'me': -200, 'a': 400, 'b': -100, 'c': -50, 'd': -50},
          names: const {
            'me': 'Tony',
            'a': '阿明',
            'b': '阿強',
            'c': '阿珍',
            'd': '阿偉',
          },
          mode: GameMode.poker,
        ),
      ]);
      final parsed = parseSessionsCsv(exported);
      expect(parsed.fatalError, isNull);
      expect(parsed.invalidRows, isEmpty);
      expect(parsed.validRows.length, 2);
      expect(parsed.validRows[0].title, '德州5人');
      expect(parsed.validRows[0].mode, GameMode.poker);
      expect(parsed.validRows[0].groupName, '德州圈');
      expect(parsed.validRows[0].players.length, 5);
      expect(parsed.validRows[1].title, '週五清章');
      expect(parsed.validRows[1].mode, GameMode.hongKong);
      expect(parsed.validRows[1].players.length, 4);
    });
  });

  group('CsvImportScreen widget & manual account linking', () {
    testWidgets(
        'reuses existing linked players on CSV import without alias splitting, while creating unlinked local players for new names',
        (tester) async {
      final db = await AppDatabase.openAt(inMemoryDatabasePath);
      final repo = GameRepository(db);
      addTearDown(db.db.close);

      // 預先存在已連結雲端帳號嘅同名玩家（模擬已登入自己 + 好友）
      const linkedTony = Player(id: 'linked-tony', name: 'Tony');
      const linkedMing = Player(id: 'linked-ming', name: '阿明');
      await repo.upsertPlayer(linkedTony);
      await repo.upsertPlayer(linkedMing);
      await repo.linkAccount(linkedTony.id, 'acc-tony', markSessionsPending: false);
      await repo.linkAccount(linkedMing.id, 'acc-ming', markSessionsPending: false);

      await tester.pumpWidget(
        MaterialApp(
          home: CsvImportScreen(gameRepo: repo),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('csv-fill-sample')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('csv-summary-banner')), findsOneWidget);
      expect(find.textContaining('共 2 場全部通過驗證'), findsOneWidget);

      final submit = find.byKey(const Key('csv-import-submit'));
      await tester.scrollUntilVisible(
        submit,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();

      final sessions = await repo.listSessions();
      expect(sessions.length, 2);
      expect(sessions.every((s) => s.status == 'settled'), isTrue);

      // 已連結同名玩家 Tony / 阿明應直接重用，絕唔分裂出新本機玩家；未連結嘅阿強則建立為本機玩家
      final linksBefore = await repo.accountLinks();
      final playersBefore = await repo.allPlayers();
      expect(playersBefore.where((p) => p.name == 'Tony').length, 1);
      expect(playersBefore.where((p) => p.name == '阿明').length, 1);
      final unlinkedKeung = playersBefore.firstWhere(
        (p) => p.name == '阿強' && !linksBefore.containsKey(p.id),
      );

      // 假設該兩場先同步上雲
      for (final s in sessions) {
        await repo.markSynced(s.id);
      }
      expect(await repo.unsyncedIds(), isEmpty);

      // 用戶手動將 CSV 新建立嘅本機牌友「阿強」連結到對應雲端帳號
      await repo.linkAccount(unlinkedKeung.id, 'acc-keung', displayName: '阿強');

      // 連結後：相關牌局自動標為待同步，且 uploadPayload 帶齊三個已連結 userId
      final pending = (await repo.unsyncedIds()).toSet();
      expect(pending, containsAll([for (final s in sessions) s.id]));

      final linksAfter = await repo.accountLinks();
      final records = await repo.settledRecords();
      expect(records.length, 2);
      for (final r in records) {
        final total = r.nets.values.fold<int>(0, (a, b) => a + b);
        expect(total, 0);
        final payload = uploadPayload(r, linksAfter);
        final uploadedPlayers = (payload['players'] as List)
            .cast<Map<String, dynamic>>();
        final userIds = {
          for (final p in uploadedPlayers)
            if (p['userId'] != null) p['userId'] as String,
        };
        expect(userIds, containsAll(['acc-tony', 'acc-ming', 'acc-keung']));
      }
    });

    testWidgets(
        'reuses existing same-name group on CSV import without duplicates, treats empty cells as absent, and supports mergeGroupInto for distinct CSV group names',
        (tester) async {
      final db = await AppDatabase.openAt(inMemoryDatabasePath);
      final repo = GameRepository(db);
      addTearDown(db.db.close);

      // 預先存在一個既有圈子（例如已同步雲端嘅「老友圈」）
      final existingGroup = await repo.createGroup('老友圈');

      await tester.pumpWidget(
        MaterialApp(
          home: CsvImportScreen(gameRepo: repo),
        ),
      );
      await tester.pumpAndSettle();

      // 1) 同名「老友圈」應直接沿用既有圈子，絕唔會建立同名重複圈子；
      // 第 2 局「阿強」留空、「阿珍」填「-」代表當日冇參加，唔應計入該局參與者
      const csvSameGroup = '日期,牌局名稱,玩法,圈子,Tony,阿明,阿強,阿珍\n'
          '2026-12-18,舊紀錄1,清章,老友圈,200,-100,-50,-50\n'
          '2026-12-19,舊紀錄2,跑馬仔,老友圈,-100,100,,-\n';
      await tester.enterText(
          find.byKey(const Key('csv-input-text')), csvSameGroup);
      await tester.pumpAndSettle();

      final submit = find.byKey(const Key('csv-import-submit'));
      await tester.scrollUntilVisible(
        submit,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();

      final groupsAfterSameImport = await repo.allGroups();
      expect(groupsAfterSameImport.length, 1);
      expect(groupsAfterSameImport.single.id, existingGroup.id);

      final recordsSame = await repo.settledRecords();
      expect(recordsSame.length, 2);
      expect(recordsSame.every((r) => r.groupId == existingGroup.id), isTrue);

      // 驗證第 2 局只有 Tony 同阿明（留空同「-」嘅阿強、阿珍冇被計入）
      final secondRec = recordsSame.firstWhere((r) => r.title == '舊紀錄2');
      expect(secondRec.names.values.toSet(), {'Tony', '阿明'});

      // 2) 不同名圈子（「舊老友圈」）會建立新圈子，之後仍可 mergeGroupInto 既有圈子
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('second-csv-import-app'),
          home: CsvImportScreen(gameRepo: repo),
        ),
      );
      await tester.pumpAndSettle();

      const csvOtherGroup = '日期,牌局名稱,玩法,圈子,Tony,阿明\n'
          '2026-12-20,舊紀錄3,清章,舊老友圈,150,-150\n';
      await tester.enterText(
          find.byKey(const Key('csv-input-text')), csvOtherGroup);
      await tester.pumpAndSettle();

      final submit2 = find.byKey(const Key('csv-import-submit'));
      await tester.scrollUntilVisible(
        submit2,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(submit2);
      await tester.pumpAndSettle();
      await tester.tap(submit2);
      await tester.pumpAndSettle();

      final groupsAfterOther = await repo.allGroups();
      expect(groupsAfterOther.length, 2);
      final importedGroup = groupsAfterOther.firstWhere(
        (g) => g.id != existingGroup.id,
      );
      expect(importedGroup.name, '舊老友圈');

      final recordsBeforeMerge = await repo.settledRecords();
      for (final r in recordsBeforeMerge) {
        await repo.markSynced(r.id);
      }
      expect(await repo.unsyncedIds(), isEmpty);

      final moved = await repo.mergeGroupInto(
        fromGroupId: importedGroup.id,
        intoGroupId: existingGroup.id,
      );
      expect(moved, 1);

      final groupsAfterMerge = await repo.allGroups();
      expect(groupsAfterMerge.length, 1);
      expect(groupsAfterMerge.single.id, existingGroup.id);
      expect(await repo.groupTombstones(), contains(importedGroup.id));

      final mergedRec = (await repo.settledRecords())
          .firstWhere((r) => r.title == '舊紀錄3');
      expect(await repo.unsyncedIds(), contains(mergedRec.id));
      expect(mergedRec.groupId, existingGroup.id);
      expect(mergedRec.groupName, existingGroup.name);
      final payload = uploadPayload(mergedRec, await repo.accountLinks());
      expect(payload['groupId'], existingGroup.id);
      expect(payload['groupName'], existingGroup.name);

      expect(await repo.pairGameBalances(groupId: importedGroup.id), isEmpty);
      expect(
        await repo.pairGameBalances(groupId: existingGroup.id),
        isNotEmpty,
      );
    });

    testWidgets(
        'reuses mePlayerId on CSV import so self identity is not split',
        (tester) async {
      final db = await AppDatabase.openAt(inMemoryDatabasePath);
      final repo = GameRepository(db);
      addTearDown(db.db.close);

      const me = Player(id: 'me-1234', name: '1234');
      await repo.upsertPlayer(me);
      await repo.linkAccount(me.id, 'acc-1234', markSessionsPending: false);
      await repo.setMePlayerId(me.id);

      await tester.pumpWidget(
        MaterialApp(
          home: CsvImportScreen(gameRepo: repo),
        ),
      );
      await tester.pumpAndSettle();

      const csv = '日期,牌局名稱,玩法,1234,阿明\n'
          '2026-12-22,測試局,清章,300,-300\n';
      await tester.enterText(find.byKey(const Key('csv-input-text')), csv);
      await tester.pumpAndSettle();

      final submit = find.byKey(const Key('csv-import-submit'));
      await tester.scrollUntilVisible(
        submit,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();

      final all1234 = (await repo.allPlayers())
          .where((p) => p.name == '1234')
          .toList();
      expect(all1234.length, 1);
      expect(all1234.single.id, me.id);

      final records = await repo.settledRecords();
      expect(records.single.nets[me.id], 300);
    });
  });
}
