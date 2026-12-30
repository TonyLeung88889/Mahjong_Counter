// 1.0.13：房間碼入房、CSV／月報、圈子預設玩法＋快捷玩法。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/screens/home_screen.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/stats/csv_export.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/tutorial/tutorial.dart';
import 'package:mahjong_counter/widgets/rules_preset_picker.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 420, double height = 3200}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  for (var i = 0; i < 5; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<T> net<T>(Future<T> Function() body, MockClient client) =>
    http.runWithClient(body, () => client);

void main() {
  late GameRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    suppressAutoTutorial = true;
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
    });
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
  });

  group('圈子預設玩法（本機）', () {
    test('setGroupDefaultRules 寫入 groups.rules_json；defaultRulesFor 優先於 lastRules',
        () async {
      final g = await repo.createGroup('週末');
      expect(g.rulesJson, isNull);

      const paoma = RuleSet(
        name: '跑馬仔 \$10/\$20',
        mode: GameMode.paoma,
        paoma: PaomaRules.defaults,
      );
      await repo.saveLastRules(g.id, RuleSet.hongKongFull);
      await repo.setGroupDefaultRules(g.id, paoma);

      final row = (await repo.allGroups()).firstWhere((x) => x.id == g.id);
      expect(row.rulesJson, isNotNull);
      final parsed =
          RuleSet.fromJson(jsonDecode(row.rulesJson!) as Map<String, dynamic>);
      expect(parsed.isPaoma, isTrue);
      expect(parsed.paoma.stake, PaomaRules.defaults.stake);

      final def = await repo.defaultRulesFor(g.id);
      expect(def!.isPaoma, isTrue, reason: '圈子預設應蓋過 lastRules 清章');

      await repo.setGroupDefaultRules(g.id, null);
      expect(
        (await repo.allGroups()).firstWhere((x) => x.id == g.id).rulesJson,
        isNull,
        reason: '清除後 groups.rules_json 要空',
      );
      // setGroupDefaultRules(非 null) 會一併更新 lastRules，所以清預設後
      // defaultRulesFor 退回 lastRules（跑馬仔），唔係更早嘅清章。
      final fallback = await repo.defaultRulesFor(g.id);
      expect(fallback!.isPaoma, isTrue,
          reason: '清圈子預設後仍可用 lastRules（寫入預設時一併存過）');
    });

    test('開枱開始後會把今次規則寫入圈子預設（方便下次快捷）', () async {
      final g = await repo.createGroup('公司');
      await repo.setGroupDefaultRules(g.id, RuleSet.hongKongFull);
      // 模擬 setup_screen _go：開枱後 saveLastRules + setGroupDefaultRules
      final next = RuleSet(
        name: '跑馬仔 \$20',
        mode: GameMode.paoma,
        paoma: PaomaRules.forStake(20),
      );
      await repo.saveLastRules(g.id, next);
      await repo.setGroupDefaultRules(g.id, next);
      final def = await repo.defaultRulesFor(g.id);
      expect(def!.isPaoma, isTrue);
      expect(def.paoma.stake, 20);
    });
  });

  group('CSV／月報匯出（對住規格：可帶走自己的資料）', () {
    test('sessionsToCsv 只計已找數、有我份；表頭同內容齊', () {
      final records = [
        SessionRecord(
          id: '1',
          title: '週五',
          groupName: '大學',
          startedAt: DateTime(2026, 10, 1, 20),
          settledAt: DateTime(2026, 10, 1, 23),
          nets: const {'me': 100, 'a': -100},
          names: const {'me': '我', 'a': 'A'},
          mode: GameMode.hongKong,
        ),
        SessionRecord(
          id: '2',
          title: '未找數',
          startedAt: DateTime(2026, 10, 2),
          nets: const {'me': 10, 'a': -10},
          names: const {'me': '我', 'a': 'A'},
          live: true,
        ),
        SessionRecord(
          id: '3',
          title: '冇我',
          startedAt: DateTime(2026, 10, 3),
          settledAt: DateTime(2026, 10, 3),
          nets: const {'a': 5, 'b': -5},
          names: const {'a': 'A', 'b': 'B'},
        ),
      ];
      final csv = sessionsToCsv('me', records);
      expect(csv.split('\n').first, contains('玩家1,淨額1'));
      expect(csv, contains('週五'));
      expect(csv, contains('大學'));
      expect(csv, contains('清章'));
      expect(csv, contains('100'));
      expect(csv, isNot(contains('未找數')));
      expect(csv, isNot(contains('冇我')));
    });

    test('periodStatsToCsv 同 monthSessionsToCsv 跟每月統計一致', () {
      final records = [
        SessionRecord(
          id: '1',
          title: 'A',
          startedAt: DateTime(2026, 1, 5),
          settledAt: DateTime(2026, 1, 5),
          nets: const {'me': 50, 'x': -50},
          names: const {'me': '我', 'x': 'X'},
        ),
        SessionRecord(
          id: '2',
          title: 'B',
          startedAt: DateTime(2026, 1, 20),
          settledAt: DateTime(2026, 1, 20),
          nets: const {'me': -20, 'x': 20},
          names: const {'me': '我', 'x': 'X'},
        ),
        SessionRecord(
          id: '3',
          title: 'C',
          startedAt: DateTime(2026, 2, 1),
          settledAt: DateTime(2026, 2, 1),
          nets: const {'me': 10, 'x': -10},
          names: const {'me': '我', 'x': 'X'},
        ),
      ];
      final months = monthlyStats('me', records);
      expect(months.map((m) => m.label).toList(),
          ['2026年2月', '2026年1月']);
      final jan = months.firstWhere((m) => m.month == 1);
      expect(jan.games, 2);
      expect(jan.net, 30);

      final csv = periodStatsToCsv(months);
      expect(csv, contains('期間'));
      expect(csv, contains('2026年1月'));
      expect(csv, contains('2026年2月'));

      final janCsv = monthSessionsToCsv('me', records, year: 2026, month: 1);
      expect(janCsv, contains('A'));
      expect(janCsv, contains('B'));
      expect(janCsv.contains('C'), isFalse);
    });
  });

  group('快捷玩法', () {
    test('內建快捷有清章同跑馬仔', () {
      final labels = builtInRulesPresets().map((p) => p.label).toList();
      expect(labels.any((l) => l.contains('清章')), isTrue);
      expect(labels.any((l) => l.contains('跑馬仔')), isTrue);
      expect(rulesPresetLabel(RuleSet.hongKongFull), contains('全銃'));
      expect(rulesPresetLabel(RuleSet.paomaDefault), contains('跑馬仔'));
    });

    testWidgets('開枱顯示快捷；圈子有預設時出現「名預設」chip 可套用', (tester) async {
      final g = await repo.createGroup('大學同學');
      await repo.setGroupDefaultRules(
        g.id,
        const RuleSet(
          name: '跑馬仔',
          mode: GameMode.paoma,
          paoma: PaomaRules.defaults,
        ),
      );
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}));
      expect(find.byKey(const Key('rules-presets')), findsOneWidget);
      expect(find.textContaining('清章全銃'), findsWidgets);
      expect(find.textContaining('大學同學預設'), findsOneWidget);

      await tester.ensureVisible(find.textContaining('大學同學預設'));
      await tester.tap(find.textContaining('大學同學預設'));
      await tester.pumpAndSettle();
      expect(find.text('跑馬仔'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('房間碼入房（client）', () {
    test('joinByCode 轉大楷、POST /sessions/join', () async {
      String? path;
      Map<String, dynamic>? body;
      final client = MockClient((req) async {
        path = req.url.path;
        if (req.body.isNotEmpty) {
          body = jsonDecode(req.body) as Map<String, dynamic>;
        }
        return http.Response(
          jsonEncode({
            'ok': true,
            'id': 'S1',
            'joinCode': 'ABC234',
            'title': '局',
            'live': true,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = ApiClient(
        store: MemoryCredentialStore({
          'auth_token': 't1',
          'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
        }),
      );
      await net(() async {
        await api.load(online: false);
        api.baseUrl = 'https://mj.test';
        final res = await api.joinByCode('abc234');
        expect(path, '/sessions/join');
        expect(body!['code'], 'ABC234');
        expect(res['id'], 'S1');
        expect(res['joinCode'], 'ABC234');
      }, client);
    });
  });

  group('主頁房間碼掣', () {
    testWidgets('有伺服器時顯示「房間碼入房」同「開枱」', (tester) async {
      final api = ApiClient(
        store: MemoryCredentialStore({
          'auth_token': 't1',
          'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
        }),
      );
      await api.load(online: false);
      api.baseUrl = 'https://mj.test';
      expect(api.hasServer, isTrue);

      await pumpAt(tester, HomeScreen(repo: repo, api: api));
      expect(tester.takeException(), isNull);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('開枱'), findsOneWidget);
      expect(find.byKey(const Key('join-room')), findsOneWidget);
      expect(find.text('房間碼入房'), findsOneWidget);
    });

    testWidgets('本機模式（無伺服器）唔顯示房間碼入房', (tester) async {
      final api = ApiClient(store: MemoryCredentialStore());
      api.baseUrl = '';
      expect(api.hasServer, isFalse);
      await pumpAt(tester, HomeScreen(repo: repo, api: api));
      expect(find.byKey(const Key('join-room')), findsNothing);
      expect(find.text('開枱'), findsOneWidget);
    });
  });
}
