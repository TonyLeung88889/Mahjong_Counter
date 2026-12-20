// 伺服器網址：release 自動用內置網址（唔可以揀／填），debug 先有揀伺服器。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/auth/social_sign_in.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:mahjong_counter/net/server_targets.dart';
import 'package:mahjong_counter/screens/account_screen.dart';
import 'package:mahjong_counter/screens/login_screen.dart';
import 'package:mahjong_counter/screens/profile_screen.dart';
import 'package:mahjong_counter/widgets/server_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const releaseServer =
    ServerConfig(builtInUrl: 'https://mj.fixed.test/', allowCustom: false);
const releaseLocalOnly = ServerConfig(builtInUrl: '', allowCustom: false);
const debugServer =
    ServerConfig(builtInUrl: 'https://mj.fixed.test', allowCustom: true);

class NoSocial implements SocialSignIn {
  @override
  bool get googleAvailable => false;
  @override
  bool appleAvailable(String serverUrl) => false;
  @override
  Future<SocialCredential?> google() async => null;
  @override
  Future<SocialCredential?> apple(String serverUrl) async => null;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  group('ServerConfig', () {
    test('內置網址：SERVER_URL，冇就 publicServerUrl', () {
      expect(ServerConfig.standard.builtInUrl, builtInServerUrl);
      expect(
        const String.fromEnvironment('SERVER_URL').isEmpty
            ? builtInServerUrl == publicServerUrl
            : true,
        isTrue,
      );
      expect(publicServerUrl.isEmpty || publicServerUrl.startsWith('https://'),
          isTrue);
      expect(publicServerUrl, isNot(contains(':8787')));
      // 測試 = debug build：可以自訂
      expect(ServerConfig.standard.allowCustom, isTrue);
    });

    test('release：永遠用內置網址（去尾 /），存低嘅唔理', () {
      expect(releaseServer.resolve(null), 'https://mj.fixed.test');
      expect(
          releaseServer.resolve('http://evil.test'), 'https://mj.fixed.test');
      expect(releaseServer.resolve(''), 'https://mj.fixed.test');
      expect(releaseLocalOnly.resolve('http://x.test'), '');
    });

    test('debug：存低嘅優先（空 = 本機模式），冇存就內置', () {
      expect(debugServer.resolve(null), 'https://mj.fixed.test');
      expect(debugServer.resolve('http://127.0.0.1:8787/'),
          'http://127.0.0.1:8787');
      expect(debugServer.resolve(''), '');
    });
  });

  group('ApiClient（release）', () {
    test('第一次開就自動用內置網址', () async {
      SharedPreferences.setMockInitialValues({});
      final api =
          ApiClient(store: MemoryCredentialStore(), server: releaseServer);
      expect(api.baseUrl, 'https://mj.fixed.test');
      await api.load(online: false);
      expect(api.hasServer, isTrue);
      expect(api.baseUrl, 'https://mj.fixed.test');
    });

    test('舊版存低嘅自訂地址會清走，唔可以蓋過內置網址', () async {
      SharedPreferences.setMockInitialValues(
          {'server_url': 'http://192.168.1.5:8787'});
      final api =
          ApiClient(store: MemoryCredentialStore(), server: releaseServer);
      await api.load(online: false);
      expect(api.baseUrl, 'https://mj.fixed.test');
      final p = await SharedPreferences.getInstance();
      expect(p.containsKey('server_url'), isFalse);
      await api.setBaseUrl('http://other.test');
      expect(api.baseUrl, 'https://mj.fixed.test', reason: 'release 唔理');
      expect(p.containsKey('server_url'), isFalse);
    });

    test('SERVER_URL 空：只有本機模式，/health 唔會連網', () async {
      SharedPreferences.setMockInitialValues({'server_url': 'https://x.test'});
      final api =
          ApiClient(store: MemoryCredentialStore(), server: releaseLocalOnly);
      await api.load(online: false);
      expect(api.hasServer, isFalse);
      expect(await api.health(), isFalse);
    });
  });

  test('debug：揀本機模式重開都係本機（唔會跳返內置）', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient(store: MemoryCredentialStore(), server: debugServer);
    await api.load(online: false);
    expect(api.baseUrl, 'https://mj.fixed.test');
    await api.setBaseUrl('');
    expect(api.hasServer, isFalse);
    final again =
        ApiClient(store: MemoryCredentialStore(), server: debugServer);
    await again.load(online: false);
    expect(again.hasServer, isFalse);
  });

  test('連唔到伺服器唔會拋出，亦唔會清 token', () async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'http://127.0.0.1:9',
      'auth_token': 'abc',
    });
    final api = ApiClient();
    await api.load();
    expect(api.me, isNull);
    expect(api.token, 'abc');
    expect(await api.ping(), isFalse);
  });

  group('介面', () {
    Future<void> pump(WidgetTester tester, Widget home) async {
      await tester.pumpWidget(MaterialApp(home: home));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    testWidgets('release 登入頁：冇揀伺服器、冇地址欄', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api =
          ApiClient(store: MemoryCredentialStore(), server: releaseServer);
      await pump(
          tester, LoginScreen(api: api, onDone: () {}, social: NoSocial()));
      expect(find.byType(ServerPicker), findsNothing);
      expect(find.text('伺服器地址'), findsNothing);
      expect(find.text('Email 或用戶名'), findsOneWidget);
    });

    testWidgets('debug 登入頁：有揀伺服器（開發用）', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api =
          ApiClient(store: MemoryCredentialStore(), server: debugServer);
      await pump(
          tester, LoginScreen(api: api, onDone: () {}, social: NoSocial()));
      expect(find.byType(ServerPicker), findsOneWidget);
      expect(find.text('內置伺服器'), findsOneWidget);
    });

    testWidgets('release 帳號頁：冇揀伺服器', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db =
          await tester.runAsync(() => AppDatabase.openAt(inMemoryDatabasePath));
      addTearDown(() => tester.runAsync(db!.db.close));
      final api =
          ApiClient(store: MemoryCredentialStore(), server: releaseServer);
      await pump(
          tester,
          AccountScreen(
              api: api, repo: GameRepository(db!), social: NoSocial()));
      expect(find.byType(ServerPicker), findsNothing);
      expect(find.text('帳號'), findsOneWidget);
      expect(find.text('未登入'), findsOneWidget);
    });

    testWidgets('只有本機嘅 release：個人檔冇帳號入口', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db =
          await tester.runAsync(() => AppDatabase.openAt(inMemoryDatabasePath));
      addTearDown(() => tester.runAsync(db!.db.close));
      final api =
          ApiClient(store: MemoryCredentialStore(), server: releaseLocalOnly);
      await pump(tester, ProfileScreen(api: api, repo: GameRepository(db!)));
      expect(find.byTooltip('帳號'), findsNothing);
      expect(find.byType(ServerPicker), findsNothing);
    });
  });
}
