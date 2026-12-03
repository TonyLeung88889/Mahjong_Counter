// 網頁版登入閘：未登入／未驗證／token 過期都入唔到 App；換帳號清本機資料。
// 手機 App（requireLogin: false）照舊唔使登入。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/main.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/screens/home_screen.dart';
import 'package:mahjong_counter/screens/login_screen.dart';
import 'package:mahjong_counter/screens/web_gate.dart';
import 'package:mahjong_counter/tutorial/tutorial.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const server = ServerConfig(builtInUrl: 'https://mj.test', allowCustom: false);

Map<String, dynamic> user(String id, {bool verified = true}) => {
      'id': id,
      'username': id,
      'displayName': id,
      if (verified) 'email': '$id@example.com',
      if (!verified) 'pendingEmail': '$id@example.com',
      'emailVerified': verified,
    };

Future<void> pumpFor(WidgetTester tester, Finder f) async {
  for (var i = 0; i < 60; i++) {
    if (f.evaluate().isNotEmpty) return;
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(f, findsWidgets);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    suppressAutoTutorial = true;
  });

  late AppDatabase db;
  setUp(() async {
    db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
  });

  /// [me]：GET /me 回乜（null = 401）。
  Future<void> boot(WidgetTester tester,
      {String? token,
      Map<String, dynamic>? me,
      Map<String, dynamic>? cached,
      bool requireLogin = true,
      String? owner}) async {
    SharedPreferences.setMockInitialValues({
      if (cached != null) 'me_cache': jsonEncode(cached),
      if (owner != null) WebAuthGate.ownerKey: owner,
    });
    final mock = MockClient((req) async {
      if (req.url.path == '/me') {
        return me == null
            ? http.Response(jsonEncode({'error': 'unauthorized'}), 401)
            : http.Response(jsonEncode(me), 200,
                headers: {'content-type': 'application/json; charset=utf-8'});
      }
      if (req.url.path == '/auth/refresh' && me != null) {
        return http.Response(jsonEncode({'token': 't2', 'user': me}), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      return http.Response(jsonEncode({}), 200);
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(AppRoot(
        openDb: () async => db,
        makeApi: () => ApiClient(
          server: server,
          store:
              MemoryCredentialStore({if (token != null) 'auth_token': token}),
        ),
        requireLogin: requireLogin,
      ));
      await pumpFor(
          tester,
          find.byWidgetPredicate((w) =>
              w is LoginScreen ||
              w is HomeScreen ||
              w.key == const Key('web-verify-first') ||
              w.key == const Key('web-offline') ||
              w.key == const Key('web-gate-busy')));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 200));
      }
    }, () => mock);
  }

  testWidgets('網頁：未登入只見登入頁，冇主頁', (tester) async {
    await boot(tester);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.text('忘記密碼'), findsOneWidget);
  });

  testWidgets('網頁：token 過期（401）+ 有快取 → 返登入頁，唔靠快取入去', (tester) async {
    await boot(tester, token: 't', me: null, cached: user('ming'));
    expect(find.byType(HomeScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('網頁：未驗證電郵 → 驗證頁，入唔到主頁', (tester) async {
    await boot(tester, token: 't', me: user('ming', verified: false));
    expect(find.byKey(const Key('web-verify-first')), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
    // 有等緊驗證嘅電郵 → 直接入驗證碼
    expect(find.text('輸入驗證碼'), findsOneWidget);
  });

  testWidgets('網頁：已登入兼驗證 → 主頁', (tester) async {
    await boot(tester, token: 't', me: user('ming'));
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('網頁：換咗另一個帳號登入 → 清走上一個人嘅本機牌局', (tester) async {
    expect(await tester.runAsync(() => _seed(db)), 1);
    await boot(tester, token: 't', me: user('ming'), owner: 'amy');
    expect(find.byType(HomeScreen), findsOneWidget);
    final n = await tester.runAsync(() async =>
        (await db.db.rawQuery('SELECT COUNT(*) AS n FROM sessions'))
            .first['n']);
    expect(n, 0);
  });

  testWidgets('Android（requireLogin: false）：冇登入照入主頁、離線記分', (tester) async {
    await boot(tester, requireLogin: false);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
  });
}

Future<int> _seed(AppDatabase db) async {
  await db.db.insert('sessions', {
    'id': 'old',
    'title': '上一個人',
    'status': 'settled',
    'rules_json': jsonEncode(const RuleSet().toJson()),
    'started_at': 0,
  });
  return (await db.db.rawQuery('SELECT COUNT(*) AS n FROM sessions')).first['n']
      as int;
}
