import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/screens/friend_profile_screen.dart';
import 'package:mahjong_counter/stats/session_stats.dart';
import 'package:mahjong_counter/sync/sync_service.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _meUser = {
  'id': 'acc-me',
  'username': 'host1',
  'displayName': 'Host1',
  'emailVerified': true,
};

const _pMe = Player(id: 'p-me', name: 'Host1');
const _pFriend = Player(id: 'p-friend', name: '1234');
const _pC = Player(id: 'p-c', name: '阿珍');
const _pD = Player(id: 'p-d', name: '阿芬');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  late GameRepository repo;
  late ApiClient api;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(_meUser),
    });
    api = ApiClient(
      store: MemoryCredentialStore({
        'auth_token': 'tok-1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }),
    );
    repo = GameRepository(await AppDatabase.openAt(inMemoryDatabasePath));
  });

  test('Jackpot 炸糊後 netsForSettlement 合計為 0，settlement() 唔拋 StateError 且可找數',
      () async {
    final s = await repo.createSession(
      title: 'Jackpot 測試',
      players: const [_pMe, _pFriend, _pC, _pD],
      rules: const RuleSet(jackpotEnabled: true),
    );
    final hand = s.record(
      const HandDraft(
        type: HandType.falseHu,
        winnerIds: [],
        discarderId: 'p-me',
      ),
    );
    await repo.insertHand(s.id, hand);

    expect(s.jackpotPool, greaterThan(0));
    final preview = s.netsForSettlement();
    expect(preview.values.fold<int>(0, (a, b) => a + b), 0);

    final transfers = s.settlement();
    expect(transfers, isA<List<Transfer>>());

    await repo.settleSession(s);
    expect(s.status, SessionStatus.settled);
    await repo.settleSession(s);
    expect(s.status, SessionStatus.settled);
  });

  test('連續兩場小數分拆金額寫入 pair_game_balances 唔會 TypeError', () async {
    Future<void> playAndSettle(String title) async {
      final s = await repo.createSession(
        title: title,
        players: const [_pMe, _pFriend, _pC, _pD],
        rules: const RuleSet(),
      );
      await repo.insertHand(
        s.id,
        HandResult(
          index: 1,
          type: HandType.discard,
          winnerIds: const ['p-me'],
          discarderId: 'p-c',
          faan: 3,
          deltas: const [
            PlayerDelta(playerId: 'p-me', amount: 100, hu: 1),
            PlayerDelta(playerId: 'p-friend', amount: 50),
            PlayerDelta(playerId: 'p-c', amount: -100, chong: 1),
            PlayerDelta(playerId: 'p-d', amount: -50),
          ],
        ),
      );
      final loaded = (await repo.loadSession(s.id))!;
      await repo.settleSession(loaded);
    }

    await playAndSettle('第一場小數');
    await playAndSettle('第二場小數');

    final rows = await repo.pairGameBalances(groupId: '');
    expect(rows, isNotEmpty);
  });

  test('wipeAll 換帳號後 hydrateLocalSessions 標記已同步且 loadMyRecords 計到好友對帳',
      () async {
    await repo.wipeAll();
    expect(await repo.mePlayerId(), isNull);

    final startedAt = DateTime.utc(2026, 12, 12, 10).millisecondsSinceEpoch;
    final settledAt = DateTime.utc(2026, 12, 12, 11).millisecondsSinceEpoch;

    final remoteSession = GameSession(
      id: 'sess-shared-1',
      title: '今晚牌局',
      players: const [_pMe, _pFriend, _pC, _pD],
      rules: const RuleSet(),
      startedAt: DateTime.fromMillisecondsSinceEpoch(startedAt),
    );
    remoteSession.record(
      const HandDraft(
        type: HandType.discard,
        winnerIds: ['p-friend'],
        discarderId: 'p-me',
        faan: 4,
      ),
    );
    final encoded = encodeSession(remoteSession);

    final summary = {
      'id': 'sess-shared-1',
      'title': '今晚牌局',
      'startedAt': startedAt,
      'settledAt': settledAt,
      'live': false,
      'mode': 'hongKong',
      'players': [
        {'key': 'p-me', 'name': 'Host1', 'userId': 'acc-me', 'net': -16},
        {'key': 'p-friend', 'name': '1234', 'userId': 'acc-1234', 'net': 16},
        {'key': 'p-c', 'name': '阿珍', 'userId': null, 'net': 0},
        {'key': 'p-d', 'name': '阿芬', 'userId': null, 'net': 0},
      ],
      'transfers': [
        {'from': 'p-me', 'to': 'p-friend', 'amount': 16},
      ],
    };

    var putCalls = 0;
    final client = MockClient((req) async {
      http.Response ok(Object body) => http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
      if (req.method == 'PUT' && req.url.path.startsWith('/sessions/')) {
        putCalls++;
        return ok({'ok': true});
      }
      if (req.url.path == '/me') return ok(_meUser);
      if (req.url.path == '/me/sessions') return ok({'sessions': [summary]});
      if (req.url.path == '/sessions/sess-shared-1') {
        return ok({...summary, 'game': encoded});
      }
      if (req.url.path == '/me/groups') return ok({'groups': []});
      if (req.url.path == '/me/rules-presets') return ok({'presets': []});
      return http.Response('{}', 404);
    });

    await http.runWithClient(() async {
      await api.load();

      final beforeHydrate = await loadMyRecords(repo, api);
      expect(beforeHydrate.meId, isNotNull);
      expect(beforeHydrate.records, hasLength(1));
      final h2h = headToHead(
        beforeHydrate.meId!,
        'u:acc-1234',
        beforeHydrate.records,
      );
      expect(h2h.games, 1);
      expect(h2h.net, -16);

      final svc = SyncService(repo, api);
      final hydrated = await svc.hydrateLocalSessions();
      expect(hydrated, 1);
      expect(await repo.pendingSyncCount(), 0);
      final loaded = await repo.loadSession('sess-shared-1');
      expect(loaded, isNotNull);
      expect(loaded!.status, SessionStatus.settled);
      expect(loaded.settledAt, isNotNull);

      await svc.syncDetailed();
      expect(putCalls, 0);
    }, () => client);
  });

  testWidgets('FriendProfileScreen 當 remote.username 為空時唔顯示空白 @',
      (tester) async {
    final client = MockClient((req) async {
      if (req.url.path == '/me') {
        return http.Response(
          jsonEncode(_meUser),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    });

    await http.runWithClient(() async {
      await api.load();
      await tester.pumpWidget(
        MaterialApp(
          home: FriendProfileScreen(
            repo: repo,
            api: api,
            remote: const RemoteUser(
              id: 'acc-1234',
              username: '',
              displayName: '1234',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('@'), findsNothing);
      expect(find.text('Mac Mini 帳號'), findsOneWidget);
    }, () => client);
  });
}
