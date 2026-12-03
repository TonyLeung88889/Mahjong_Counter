// 1.0.14：推薦好友只喺好友／加好友區，唔喺開枱。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/billing/entitlement_service.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/screens/add_friend_screen.dart';
import 'package:mahjong_counter/screens/friends_screen.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:mahjong_counter/tutorial/tutorial.dart';
import 'package:mahjong_counter/widgets/player_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_friend_server.dart';

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 420, double height = 2800}) async {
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

Future<T> net<T>(Future<T> Function() body, http.Client client) =>
    http.runWithClient(body, () => client);

void main() {
  late GameRepository repo;
  late FakeFriendServer server;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    suppressAutoTutorial = true;
    server = FakeFriendServer();
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode({
        'id': 'u1',
        'username': 'tony',
        'displayName': '大文',
        'emailVerified': true,
      }),
    });
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
  });

  Future<ApiClient> signedIn() async {
    final api = ApiClient(
      store: MemoryCredentialStore({
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }),
    );
    await net(() => api.load(online: false), server.client);
    api.baseUrl = 'https://mj.test';
    return api;
  }

  group('推薦好友位置', () {
    testWidgets('開枱頁唔顯示「你可能認識」；去好友掣開 FriendsScreen', (tester) async {
      server.friends.clear(); // 開枱顯示「未有朋友／去好友」
      final api = await signedIn();
      await net(() async {
        await pumpAt(
          tester,
          PremiumScope(
            service: EntitlementService(api)..debugPremium = true,
            child: SetupScreen(repo: repo, api: api, onStarted: () {}),
          ),
        );
        expect(find.text('你可能認識'), findsNothing);
        expect(find.byType(AddFriendScreen), findsNothing);
        expect(find.byKey(const ValueKey('setup-add-friend')), findsOneWidget);
        expect(find.text(addFriendLabel), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('setup-add-friend')));
        await tester.pumpAndSettle();
        expect(find.byType(FriendsScreen), findsOneWidget);
        expect(find.byType(SetupScreen), findsNothing);
        expect(find.byType(AddFriendScreen), findsNothing);
        // 入咗好友區先見到推薦
        expect(find.text('你可能認識'), findsOneWidget);
      }, server.client);
    });

    testWidgets('加好友頁（好友區）有「你可能認識」', (tester) async {
      final api = await signedIn();
      await net(() async {
        await pumpAt(
          tester,
          PremiumScope(
            service: EntitlementService(api)..debugPremium = true,
            child: AddFriendScreen(api: api, repo: repo),
          ),
        );
      }, server.client);
      expect(find.text('你可能認識'), findsOneWidget);
      expect(find.byType(SetupScreen), findsNothing);
    });

    testWidgets('好友頁摘要有「你可能認識」，全部去加好友頁', (tester) async {
      final api = await signedIn();
      await net(() async {
        await pumpAt(
          tester,
          PremiumScope(
            service: EntitlementService(api)..debugPremium = true,
            child: FriendsScreen(api: api, repo: repo),
          ),
        );
        expect(find.text('你可能認識'), findsOneWidget);
        await tester.tap(find.text('全部'));
        await tester.pumpAndSettle();
        expect(find.byType(AddFriendScreen), findsOneWidget);
        // AddFriendScreen 再載建議；等一兩個 frame
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 40)));
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(find.text('你可能認識'), findsWidgets);
      }, server.client);
    });
  });
}
