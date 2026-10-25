// 示範／截圖用（唔會入 release：release 只編譯 lib/main.dart）。
// flutter build web -t tool/release_102_demo.dart；?view=stats 或 ?view=live。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/screens/game_stats_screen.dart';
import 'package:mahjong_counter/screens/live_game_screen.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';

const me = Player(id: 'me', name: '阿明');
const a = Player(id: 'a', name: '阿強');
const b = Player(id: 'b', name: '阿美');
const c = Player(id: 'c', name: 'Tony');
const d = Player(id: 'd', name: '阿輝');

GameSession demoGame() {
  final s = GameSession(
    id: 'demo',
    title: '星期五晚',
    players: const [me, a, b, c],
    rules: const RuleSet(),
  );
  s.record(const HandDraft(
      type: HandType.discard,
      winnerIds: ['a', 'b'],
      discarderId: 'me',
      faan: 5));
  s.record(const HandDraft(type: HandType.selfDraw, winnerIds: ['c'], faan: 4));
  s.record(const HandDraft(
      type: HandType.discard, winnerIds: ['me'], discarderId: 'c', faan: 8));
  s.swap(seat: 3, incoming: d);
  s.record(const HandDraft(type: HandType.selfDraw, winnerIds: ['d'], faan: 6));
  s.record(const HandDraft(type: HandType.draw, winnerIds: []));
  s.record(const HandDraft(
      type: HandType.discard, winnerIds: ['me'], discarderId: 'b', faan: 6));
  return s;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final game = demoGame();
  final view = Uri.base.queryParameters['view'] ?? 'stats';
  if (view == 'stats') {
    runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: GameStatsScreen(session: game),
    ));
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('server_url', 'https://demo.invalid');
  await prefs.setString('me_cache',
      jsonEncode({'id': 'u2', 'username': 'keung', 'displayName': '阿強'}));
  final api = ApiClient(store: MemoryCredentialStore({'auth_token': 'demo'}));
  await api.load(online: false);
  final client = MockClient((req) async => http.Response(
        jsonEncode({
          'id': game.id,
          'title': game.title,
          'ownerName': '阿明',
          'live': true,
          'updatedAt': 1,
          'players': [
            for (final s in game.standings().values)
              {'key': s.player.id, 'name': s.player.name, 'net': s.net},
          ],
          'game': encodeSession(game),
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ));
  http.runWithClient(
    () => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: LiveGameScreen(api: api, sessionId: game.id),
    )),
    () => client,
  );
}
