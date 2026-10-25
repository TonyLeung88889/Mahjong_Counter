// 封頂番數：自訂輸入 + 番數表／記鋪選項只去到封頂番。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/screens/record_hand_sheet.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/screens/table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

late GameRepository repo;

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> pump(WidgetTester tester, Widget home) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 4000);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  await settle(tester);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await deleteDatabase('faan_cap_ui.sqlite');
  });
  Future<void> open(WidgetTester tester) => tester.runAsync(() async {
        repo = GameRepository(await AppDatabase.openAt('faan_cap_ui.sqlite'));
      });

  testWidgets('開枱：預設 10番封頂，表冇 11–13番', (tester) async {
    await open(tester);
    await pump(
        tester, SetupScreen(repo: repo, api: ApiClient(), onStarted: () {}));
    expect(find.text('10番'), findsWidgets);
    for (final n in [11, 12]) {
      expect(find.text('$n番'), findsNothing, reason: '$n番 唔應該出現喺表');
    }
    // 「13番」只係封頂預設 chip，唔係表入面嘅一行
    expect(find.text('13番'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '13番'), findsOneWidget);
  });

  testWidgets('開枱：自訂 15番，表去到 15番；25番報錯', (tester) async {
    await open(tester);
    await pump(
        tester, SetupScreen(repo: repo, api: ApiClient(), onStarted: () {}));
    final custom = find.widgetWithText(TextField, '自訂番數');
    await tester.enterText(custom, '15');
    await settle(tester);
    expect(find.text('15番'), findsOneWidget);
    expect(find.text('16番'), findsNothing);
    expect(find.text('15番 幾多錢'), findsOneWidget);
    await tester.enterText(custom, '25');
    await settle(tester);
    expect(find.text('封頂番數要 3–20 番'), findsOneWidget);
    await tester.enterText(custom, '2');
    await settle(tester);
    expect(find.text('封頂番數要 3–20 番'), findsOneWidget);
    await tester.enterText(custom, '6');
    await settle(tester);
    expect(find.text('封頂番數要 3–20 番'), findsNothing);
    expect(find.text('6番'), findsOneWidget);
    expect(find.text('7番'), findsNothing);
  });

  testWidgets('記鋪：番數選項只去到封頂（6番）', (tester) async {
    await open(tester);
    late GameController g;
    await tester.runAsync(() async {
      const ps = [
        Player(id: 'a', name: 'A'),
        Player(id: 'b', name: 'B'),
        Player(id: 'c', name: 'C'),
        Player(id: 'd', name: 'D'),
      ];
      for (final p in ps) {
        await repo.upsertPlayer(p);
      }
      final s = await repo.createSession(
          title: 't',
          players: ps,
          rules: const RuleSet(capFaan: 6, capMoney: 64));
      g = GameController((await repo.loadSession(s.id))!, repo);
    });
    await pump(
        tester,
        GameScope(
            controller: g,
            child: TableScreen(onExit: () {}, onDeleted: () {})));
    showRecordHandSheet(tester.element(find.byType(TableScreen)), g);
    await settle(tester);
    expect(find.text('6 \$64'), findsOneWidget);
    expect(find.text('雞 \$2'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^(7|8|10|13) \$')), findsNothing);
  });
}
