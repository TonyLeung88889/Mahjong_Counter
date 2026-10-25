// 開機唔可以卡死：加密存放 throw／卡住、伺服器卡住、資料庫開唔到，
// 都一定入到主頁（或者有「再試」嘅錯誤畫面），唔會停喺 splash。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/sync/sync_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 好似部分 Samsung keystore 出事：讀寫都 throw。
class ThrowingStore implements CredentialStore {
  @override
  Future<String?> read(String key) async => throw Exception('keystore 壞咗');
  @override
  Future<void> write(String key, String? value) async =>
      throw Exception('keystore 壞咗');
}

/// 讀寫永遠唔返（卡死）。
class HangingStore implements CredentialStore {
  @override
  Future<String?> read(String key) => Completer<String?>().future;
  @override
  Future<void> write(String key, String? value) => Completer<void>().future;
}

const home = '流水 · 找數 · 圈子對帳';

/// 假時間 + 真 IO（sqflite ffi）交替推進，直到見到 [f]。
Future<void> pumpUntil(WidgetTester tester, Finder f, {int max = 60}) async {
  for (var i = 0; i < max; i++) {
    if (f.evaluate().isNotEmpty) return;
    await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 20),
        ));
    await tester.pump(const Duration(milliseconds: 500));
  }
  expect(f, findsWidgets);
}

Future<AppDatabase> memDb() => AppDatabase.openAt(inMemoryDatabasePath);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  testWidgets('加密存放 throw：照入主頁（本機模式）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(AppRoot(
      openDb: memDb,
      makeApi: () => ApiClient(store: ThrowingStore()),
    ));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await pumpUntil(tester, find.text(home));
    expect(find.text('開唔到 App'), findsNothing);
  });

  testWidgets('加密存放卡死：時限一到照入主頁', (tester) async {
    SharedPreferences.setMockInitialValues({'server_url': 'https://mj.test'});
    await tester.pumpWidget(AppRoot(
      openDb: memDb,
      makeApi: () => ApiClient(store: HangingStore()),
    ));
    await pumpUntil(tester, find.text(home));
  });

  testWidgets('伺服器卡死（request 永遠唔返）：主頁即出，登入狀態保留', (tester) async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode({
        'id': 'u1',
        'username': 'ming',
        'displayName': '阿明',
        'emailVerified': true,
      }),
    });
    final calls = <String>[];
    final hang = MockClient((req) {
      calls.add('${req.method} ${req.url.path}');
      return Completer<http.Response>().future;
    });
    late AppRootState root;
    await http.runWithClient(() async {
      await tester.pumpWidget(AppRoot(
        openDb: memDb,
        makeApi: () => ApiClient(
          store: MemoryCredentialStore({'auth_token': 't1'}),
        ),
      ));
      await pumpUntil(tester, find.text(home));
      root = tester.state<AppRootState>(find.byType(AppRoot));
      expect(root.api!.me?.displayName, '阿明', reason: '離線都當登入咗');
      // 背景確認登入／同步要逾時，唔會令主頁消失
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(seconds: 1));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
      }
    }, () => hang);
    expect(calls, isNotEmpty, reason: '真係有試過連網');
    expect(find.text(home), findsWidgets);
    expect(root.api!.me, isNotNull);
    // 背景嘢逾時完咗，唔會一直卡喺「同步中…」
    expect(root.sync!.state, isNot(SyncState.syncing));
    root.sync!.dispose();
    root.sync = null;
  });

  testWidgets('資料庫開唔到：顯示錯誤畫面 + 再試，再試成功入主頁', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var attempts = 0;
    await tester.pumpWidget(AppRoot(
      openDb: () async {
        attempts += 1;
        if (attempts == 1) throw Exception('磁碟出錯');
        return memDb();
      },
      makeApi: () => ApiClient(store: MemoryCredentialStore()),
    ));
    await pumpUntil(tester, find.text('再試'));
    expect(find.text('開唔到 App'), findsOneWidget);
    expect(find.textContaining('磁碟出錯'), findsWidgets);
    await tester.tap(find.text('再試'));
    await pumpUntil(tester, find.text(home));
  });

  testWidgets('資料庫卡死：時限後顯示錯誤畫面，唔會停喺 splash', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(AppRoot(
      openDb: () => Completer<AppDatabase>().future,
      dbTimeout: const Duration(seconds: 2),
      makeApi: () => ApiClient(store: MemoryCredentialStore()),
    ));
    await pumpUntil(tester, find.text('再試'));
  });
}
