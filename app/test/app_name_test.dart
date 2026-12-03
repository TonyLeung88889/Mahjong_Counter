// App 名：麻雀發燒友（MaterialApp title + 主頁標題），窄機大字都唔爆。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/tutorial/tutorial.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  testWidgets('App 叫麻雀發燒友', (tester) async {
    suppressAutoTutorial = true;
    SharedPreferences.setMockInitialValues({});
    late GameRepository repo;
    final api = ApiClient(store: MemoryCredentialStore());
    await tester.runAsync(() async {
      await deleteDatabase('app_name.sqlite');
      repo = GameRepository(await AppDatabase.openAt('app_name.sqlite'));
      await api.load();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MahjongApp(repo: repo, api: api));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, '麻雀發燒友');
    expect(find.text('麻雀發燒友'), findsOneWidget);
    expect(find.textContaining('麻雀計分器'), findsNothing);
  });
}
