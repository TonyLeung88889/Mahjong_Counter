// 1.0.6：跑馬仔炸糊揀唔揀全中馬／包自摸；港麻（清章）炸糊揀唔揀包自摸；
// 帳號名唔可以重複（大細楷當一樣）。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/auth/auth_errors.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/screens/login_screen.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/screens/record_hand_sheet.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const players4 = [
  Player(id: 'a', name: '阿明'),
  Player(id: 'b', name: '阿強'),
  Player(id: 'c', name: '阿珍'),
  Player(id: 'd', name: '阿芬'),
];

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 320, double height = 3000}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  late GameRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
  });

  Future<void> tapSwitch(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pump();
  }

  bool switchOn(WidgetTester tester, String key) =>
      tester.widget<SwitchListTile>(find.byKey(Key(key))).value;

  Future<void> expandAdvanced(WidgetTester tester) async {
    final tile = find.byKey(const Key('setup-advanced-rules'));
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  group('開枱設定', () {
    testWidgets('跑馬仔：開枱唔再揀詐糊／點讀；固定俾大 + 每馬加一個大', (tester) async {
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}));
      await tester.tap(find.text('跑馬仔'));
      await tester.pump();
      await expandAdvanced(tester);
      expect(find.byKey(const Key('paoma-falsehu-horses')), findsNothing);
      expect(find.byKey(const Key('paoma-falsehu-bao')), findsNothing);
      expect(find.textContaining('出銃包三家'), findsNothing);
      expect(find.textContaining('每馬加錢'), findsNothing);
      expect(find.textContaining('兩個數點讀'), findsNothing);
      // \$10/\$20：出銃／自摸都俾大；中 0 馬 \$20；中 2 馬 \$60
      expect(find.textContaining('固定規則'), findsWidgets);
      expect(find.textContaining('中2馬：出銃 \$60'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('港麻：預設唔包；開咗包自摸預覽 ×3', (tester) async {
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}));
      await expandAdvanced(tester);
      expect(switchOn(tester, 'hk-falsehu-bao'), isFalse);
      // zimoRuleVersion 3（10番 $128）：自摸每家 $64，唔包合共 $192；包自摸每家 $192、合共 $576
      expect(find.textContaining('每家 \$64，合共 \$192'), findsOneWidget);
      await tapSwitch(tester, 'hk-falsehu-bao');
      expect(switchOn(tester, 'hk-falsehu-bao'), isTrue);
      expect(find.textContaining('（包自摸）：每家 \$192，合共 \$576'), findsOneWidget);
    });

    testWidgets('上次設定（包自摸）開枱時還原', (tester) async {
      await repo.saveLastRules(null, const RuleSet(falseHuBao: true));
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}));
      await expandAdvanced(tester);
      expect(switchOn(tester, 'hk-falsehu-bao'), isTrue);
    });
  });

  group('記鋪、Undo、歷史', () {
    test('跑馬仔包自摸冇馬：存落 DB 再讀返照計；Undo 正常', () async {
      final rules = RuleSet(
          mode: GameMode.paoma,
          paoma: PaomaRules.defaults
              .copyWith(falseHuAllHorses: false, falseHuBao: true));
      final s =
          await repo.createSession(title: 't', players: players4, rules: rules);
      final game = GameController(s, repo);
      await game.record(const HandDraft(
          type: HandType.falseHu, winnerIds: [], discarderId: 'a'));
      expect(game.hands.single.amountOf('a'), -180);
      await game.idle;
      final saved = await repo.loadSession(s.id);
      expect(saved!.rules.paoma.falseHuBao, isTrue);
      expect(saved.rules.paoma.falseHuAllHorses, isFalse);
      expect(saved.hands.single.amountOf('b'), 60);
      await game.undo();
      await game.idle;
      expect((await repo.loadSession(s.id))!.hands, isEmpty);
    });

    test('舊牌局（冇新欄）照舊計', () {
      final legacy = RuleSet.fromJson({
        'mode': 'paoma',
        'paoma': {'stake': 10, 'horses': 4},
      });
      expect(falseHuNote(legacy), '炸糊 全中馬自摸');
      expect(legacy.falseHuEach, 100);
      expect(falseHuNote(RuleSet.fromJson({'capFaan': 10})), '炸糊 10番自摸');
    });
  });

  group('帳號名唔可以重複', () {
    test('USERNAME_TAKEN → 「呢個帳號名已經有人用」', () {
      expect(
          authErrorText(
              ApiException('x', statusCode: 409, code: 'USERNAME_TAKEN')),
          '呢個帳號名已經有人用');
    });

    testWidgets('註冊撞名：表格顯示錯誤，可以改名再試', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = ApiClient(
        store: MemoryCredentialStore({}),
        server: const ServerConfig(
            builtInUrl: 'https://mj.test', allowCustom: false),
      );
      await api.load(online: false);
      final sent = <String>[];
      final mock = MockClient((req) async {
        if (req.url.path == '/register') {
          sent.add((jsonDecode(req.body) as Map)['username'] as String);
          return http.Response(
              jsonEncode({'error': '呢個帳號名已經有人用', 'code': 'USERNAME_TAKEN'}),
              409,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response('{}', 404);
      });
      await http.runWithClient(() async {
        await pumpAt(tester, LoginScreen(api: api, onDone: () {}),
            height: 1400);
        await tester.tap(find.text('未有帳號？去註冊'));
        await tester.pump();
        await tester.enterText(find.byKey(const Key('login-identifier')), 'Ming');
        await tester.enterText(
            find.widgetWithText(TextField, '電郵'), 'm@example.com');
        await tester.enterText(
            find.widgetWithText(TextField, '密碼'), 'pass1234');
        await tester.tap(find.byKey(const Key('login-submit')));
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(sent, ['Ming']);
        expect(find.text('呢個帳號名已經有人用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }, () => mock);
    });
  });
}
