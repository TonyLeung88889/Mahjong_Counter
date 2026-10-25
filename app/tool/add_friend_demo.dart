// 示範／截圖用（唔會入 release：release 只編譯 lib/main.dart）。
// flutter build web -t tool/add_friend_demo.dart；網址加 ?q=o 會即刻搜尋。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/screens/add_friend_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/fake_friend_server.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final server = FakeFriendServer();
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('server_url', 'https://demo.invalid');
  await prefs.setString('me_cache', jsonEncode(fakeUser('u1', 'ming', '阿明')));
  final api = ApiClient(store: MemoryCredentialStore({'auth_token': 'demo'}));
  await api.load(online: false);
  final q = Uri.base.queryParameters['q'];
  http.runWithClient(
    () => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: AddFriendScreen(
        api: api,
        initialQuery: q,
        avatarOf: (_) async => null,
      ),
    )),
    () => server.client,
  );
}
