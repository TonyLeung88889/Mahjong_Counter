// 1.0.16：自訂快捷玩法；production 開枱文案。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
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
  for (var i = 0; i < 6; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  late GameRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    suppressAutoTutorial = true;
    SharedPreferences.setMockInitialValues({});
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
    expect(await db.db.getVersion(), AppDatabase.schemaVersion);
  });

  group('自訂快捷玩法', () {
    test('repo：儲存／列出／刪除', () async {
      final a = await repo.saveRulesPreset(
        name: '我嘅全銃',
        rules: RuleSet.hongKongFull,
      );
      expect(a.name, '我嘅全銃');
      final list = await repo.listRulesPresets();
      expect(list.map((p) => p.name), contains('我嘅全銃'));
      await repo.deleteRulesPreset(a.id);
      expect(await repo.listRulesPresets(), isEmpty);
      expect(await repo.rulesPresetTombstones(), contains(a.id));
    });

    testWidgets('開枱顯示自訂快捷可套用；production 文案', (tester) async {
      await repo.saveRulesPreset(name: '公司十蚊', rules: RuleSet.hongKongFull);
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}));
      expect(find.byKey(const Key('rules-presets')), findsOneWidget);
      await tester.tap(find.byKey(const Key('setup-guild-manage')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('rules-preset-save')), findsOneWidget);
      expect(find.text('開始記分'), findsOneWidget);
      expect(find.textContaining('寫入資料庫'), findsNothing);
      expect(find.textContaining('分開計帳'), findsNothing);
      expect(find.text('阿明'), findsNothing);
      expect(find.text('公司十蚊'), findsOneWidget);

      final paomaPreset = find.textContaining('跑馬仔').first;
      await tester.ensureVisible(paomaPreset);
      await tester.pumpAndSettle();
      await tester.tap(paomaPreset);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('公司十蚊'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('公司十蚊'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  test('內建快捷仍然存在', () {
    expect(builtInRulesPresets().length, greaterThanOrEqualTo(4));
  });
}
