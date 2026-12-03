import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/tutorial/tutorial.dart';
import 'package:mahjong_counter/tutorial/tutorial_content.dart';
import 'package:mahjong_counter/tutorial/tutorial_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late GameRepository repo;

  setUp(() async {
    suppressAutoTutorial = false;
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    repo = GameRepository(db);
  });

  test('教學覆蓋主要功能（完整頁數）', () {
    expect(tutorialPages.length, greaterThanOrEqualTo(14));
    final blob =
        tutorialPages.map((p) => '${p.title}\n${p.body}').join('\n');
    for (final needle in [
      '主頁', '開枱', '東南西北', '記分', '流水', '找數', '對帳', '統計',
      '帳號', 'Premium', '好友', '即時', '同步', '圈子', '網頁',
    ]) {
      expect(blob, contains(needle), reason: 'missing $needle');
    }
    expect(blob, isNot(contains('管理後台')));
  });

  test('未睇過 → mark 之後已睇', () async {
    expect(await hasSeenTutorial(repo), isFalse);
    await markTutorialSeen(repo);
    expect(await hasSeenTutorial(repo), isTrue);
  });

  test('主頁接線：教學掣同首次自動彈', () {
    final src = File('lib/screens/home_screen.dart').readAsStringSync();
    expect(src, contains("Key('home-tutorial')"));
    expect(src, contains('openTutorial'));
    expect(src, contains('maybeShowTutorialOnFirstRun'));
    expect(src, contains("'教學'"));
  });

  testWidgets('跳過會呼叫 onFinished', (tester) async {
    var finished = false;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TutorialScreen(onFinished: () async {
        finished = true;
      }),
    ));
    await tester.pump();
    expect(find.text(tutorialPages.first.title), findsOneWidget);
    await tester.tap(find.byKey(const Key('tutorial-skip')));
    await tester.pump();
    expect(finished, isTrue);
  });

  testWidgets('下一步可翻頁', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TutorialScreen(onFinished: () async {}),
    ));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tutorial-next')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(tutorialPages[1].title), findsOneWidget);
    expect(find.text('下一步'), findsOneWidget);
  });
}
