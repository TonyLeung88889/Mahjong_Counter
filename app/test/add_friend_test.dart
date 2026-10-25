// 加好友頁：搜尋（debounce + 關係狀態）、申請、你可能認識、離線、窄機。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/screens/add_friend_screen.dart';
import 'package:mahjong_counter/screens/friends_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_friend_server.dart';

late FakeFriendServer server;

Future<ApiClient> loggedIn({String url = 'https://mj.test'}) async {
  SharedPreferences.setMockInitialValues({
    'server_url': url,
    'me_cache': jsonEncode(fakeUser('u1', 'ming', '阿明')),
  });
  final api = ApiClient(store: MemoryCredentialStore({'auth_token': 't1'}));
  await api.load(online: false);
  return api;
}

Future<void> pumpPage(
  WidgetTester tester,
  ApiClient api, {
  double width = 390,
  double scale = 1.0,
  Widget? page,
}) async {
  tester.view.physicalSize = Size(width * 3, 1800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(),
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: page ?? AddFriendScreen(api: api, avatarOf: (_) async => null),
  ));
  await tester.pump();
  await tester.pump();
}

/// 搵某段文字附近嘅掣（同一行／同一張卡）。
Finder buttonNear(String name, String label) => find.descendant(
      of: find
          .ancestor(
            of: find.text(name),
            matching: find.byWidgetPredicate(
              (w) => w is Row || (w is SizedBox && w.width == 152),
            ),
          )
          .first,
      matching: find.text(label),
    );

void main() {
  setUp(() => server = FakeFriendServer());

  Future<void> run(Future<void> Function() body) =>
      http.runWithClient(body, () => server.client);

  test('推介原因文字', () {
    const u = RemoteUser(id: 'x', username: 'x', displayName: 'X');
    expect(
      const FriendSuggestion(user: u, coPlays: 5, groupName: '大學同學').reason,
      '同你打過 5 場 · 同屬「大學同學」圈',
    );
    expect(const FriendSuggestion(user: u, mutualFriends: 3).reason, '3 位共同好友');
    expect(
      const FriendSuggestion(
              user: u, coPlays: 1, groupName: 'A', mutualFriends: 2)
          .reason,
      '同你打過 1 場 · 同屬「A」圈',
    );
    expect(const FriendSuggestion(user: u).reason, '你可能認識');
  });

  testWidgets('顯示我嘅用戶名、好友申請、你可能認識、已送出', (tester) async {
    await run(() async {
      final api = await loggedIn();
      await pumpPage(tester, api);
      expect(find.text('@ming'), findsOneWidget);
      expect(find.text('好友申請（1）'), findsOneWidget);
      expect(find.text('張家輝'), findsOneWidget);
      expect(find.text('你可能認識'), findsOneWidget);
      expect(find.text('同你打過 5 場 · 同屬「大學同學」圈'), findsOneWidget);
      expect(find.text('3 位共同好友'), findsOneWidget);
      expect(find.text('已送出（1）'), findsOneWidget);
      expect(find.text('李嘉欣'), findsOneWidget);
      // 冇說明字
      expect(find.textContaining('撳'), findsNothing);
    });
  });

  testWidgets('推介：加好友 → 已送出 → 再撳取消；✕ 收埋並記住', (tester) async {
    await run(() async {
      final api = await loggedIn();
      await pumpPage(tester, api);
      await tester.tap(buttonNear('梁朝偉', '加好友'));
      await tester.pump();
      await tester.pump();
      expect(buttonNear('梁朝偉', '已送出'), findsOneWidget);
      expect(server.outgoing, contains('s1'));

      await tester.tap(buttonNear('梁朝偉', '已送出'));
      await tester.pump();
      await tester.pump();
      expect(buttonNear('梁朝偉', '加好友'), findsOneWidget);
      expect(server.outgoing, isNot(contains('s1')));

      final close = find.descendant(
        of: find.ancestor(
          of: find.text('劉嘉玲'),
          matching:
              find.byWidgetPredicate((w) => w is SizedBox && w.width == 152),
        ),
        matching: find.byIcon(Icons.close),
      );
      await tester.tap(close);
      await tester.pump();
      await tester.pump();
      expect(find.text('劉嘉玲'), findsNothing);
      expect(server.dismissed, contains('s2'));
    });
  });

  testWidgets('接受／拒絕好友申請', (tester) async {
    await run(() async {
      final api = await loggedIn();
      await pumpPage(tester, api);
      await tester.tap(buttonNear('張家輝', '接受'));
      await tester.pump();
      await tester.pump();
      expect(server.friends, contains('p1'));
      expect(find.text('好友申請（1）'), findsNothing);
    });
  });

  testWidgets('搜尋有 debounce；結果顯示 加好友／已送出／已是好友／接受', (tester) async {
    await run(() async {
      final api = await loggedIn();
      await pumpPage(tester, api);
      final field = find.byType(TextField);
      await tester.enterText(field, 'a');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(field, 'am');
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.calls.where((c) => c.startsWith('GET /users')), isEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      final searches = server.calls.where((c) => c.startsWith('GET /users'));
      expect(searches, ['GET /users?q=am']);
      expect(buttonNear('陳美美', '已是好友'), findsOneWidget);
      expect(buttonNear('Amber 林', '加好友'), findsOneWidget);

      await tester.enterText(field, 'o');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(buttonNear('李嘉欣', '已送出'), findsOneWidget);
      expect(buttonNear('梁朝偉', '加好友'), findsOneWidget);

      await tester.enterText(field, 'kenny');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(buttonNear('張家輝', '接受'), findsOneWidget);

      await tester.enterText(field, 'zzz');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('搵唔到'), findsOneWidget);

      // 清空返原本頁面
      await tester.enterText(field, '');
      await tester.pump();
      expect(find.text('你可能認識'), findsOneWidget);
    });
  });

  testWidgets('伺服器熄咗：短短顯示離線 + 再試，唔會卡住', (tester) async {
    server.offline = true;
    await run(() async {
      final api = await loggedIn();
      await pumpPage(tester, api);
      expect(find.text('連唔到伺服器'), findsOneWidget);
      expect(find.text('再試'), findsOneWidget);
      server.offline = false;
      await tester.tap(find.text('再試'));
      await tester.pump();
      await tester.pump();
      expect(find.text('你可能認識'), findsOneWidget);
    });
  });

  testWidgets('伺服器卡死：逾時後顯示離線', (tester) async {
    server.hang = true;
    await run(() async {
      final api = await loggedIn();
      await pumpPage(tester, api);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pump(ApiClient.timeout + const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('連唔到伺服器'), findsOneWidget);
    });
  });

  testWidgets('本機模式：唔連網', (tester) async {
    await run(() async {
      final api = await loggedIn(url: '');
      await pumpPage(tester, api);
      expect(find.text('本機模式'), findsOneWidget);
      expect(server.calls, isEmpty);
    });
  });

  testWidgets('好友列表有 + 掣去加好友；有申請顯示「好友申請」', (tester) async {
    await run(() async {
      final api = await loggedIn();
      late GameRepository repo;
      await tester.runAsync(() async {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfiNoIsolate;
        repo = GameRepository(await AppDatabase.openAt(inMemoryDatabasePath));
      });
      await pumpPage(tester, api, page: FriendsScreen(api: api, repo: repo));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      expect(find.text('好友申請'), findsOneWidget);
      await tester.tap(find.byTooltip('加好友'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(AddFriendScreen), findsOneWidget);
      expect(find.text('@ming'), findsOneWidget);
    });
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('窄機 320px · 字 ${scale}x 唔會 overflow', (tester) async {
      await run(() async {
        final api = await loggedIn();
        await pumpPage(tester, api, width: 320, scale: scale);
        expect(find.text('你可能認識'), findsOneWidget);
        // 捲到最右睇晒長名卡
        await tester.drag(find.text('梁朝偉'), const Offset(-600, 0));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'o');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.text('李嘉欣'), findsOneWidget);
      });
    });
  }
}
