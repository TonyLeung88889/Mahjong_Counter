// 1.0.7：東南西北座位 +「自己」；朋友同枱主睇同一個牌枱（唯讀）；
// 枱主唔使坐、可以轉讓；伺服器話唔係枱主就唔再上傳。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/live/host_control.dart';
import 'package:mahjong_counter/main.dart' show GameScope;
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/roster/candidates.dart';
import 'package:mahjong_counter/roster/ranking.dart';
import 'package:mahjong_counter/roster/seats.dart';
import 'package:mahjong_counter/screens/live_game_screen.dart';
import 'package:mahjong_counter/screens/setup_screen.dart';
import 'package:mahjong_counter/screens/table_screen.dart';
import 'package:mahjong_counter/state/game_controller.dart';
import 'package:mahjong_counter/sync/sync_service.dart';
import 'package:mahjong_counter/theme.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const user = {
  'id': 'u1',
  'username': 'tony',
  'displayName': '大文',
  'emailVerified': true,
};

class FakeServer {
  final calls = <String>[];
  final puts = <Map<String, dynamic>>[];
  final hostPosts = <Map<String, dynamic>>[];
  Map<String, dynamic>? session;

  /// PUT 回咩（null = 200）。
  http.Response? putReply;

  MockClient get client => MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        http.Response ok(Object body) => http.Response(jsonEncode(body), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
        final path = req.url.path;
        if (path == '/health') return ok({'ok': true});
        if (path == '/me') return ok(user);
        if (path == '/me/live-sessions') return ok({'sessions': []});
        if (path.endsWith('/host') && req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          hostPosts.add(body);
          return ok({'ok': true, 'ownerId': body['userId']});
        }
        if (path.startsWith('/sessions/') && req.method == 'GET') {
          return session == null
              ? http.Response('{"error":"x"}', 404,
                  headers: {'content-type': 'application/json'})
              : ok(session!);
        }
        if (req.method == 'PUT') {
          puts.add(jsonDecode(req.body) as Map<String, dynamic>);
          return putReply ?? ok({'ok': true});
        }
        return http.Response('{"error":"x"}', 404,
            headers: {'content-type': 'application/json'});
      });
}

Future<void> pumpAt(WidgetTester tester, Widget home,
    {double width = 420, double height = 2600}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

String seatText(WidgetTester tester, int i) =>
    tester.widget<TextField>(find.byKey(ValueKey('seat-$i'))).controller!.text;

void main() {
  late GameRepository repo;
  late FakeServer server;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    server = FakeServer();
    final db = await AppDatabase.openAt(inMemoryDatabasePath);
    addTearDown(db.db.close);
    repo = GameRepository(db);
  });

  Future<ApiClient> signedIn() async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(user),
    });
    final c = ApiClient(
      store: MemoryCredentialStore({
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }),
    );
    await c.load(online: false);
    return c;
  }

  group('座位同「自己」（純邏輯）', () {
    test('東南西北', () {
      expect(seatWinds, ['東', '南', '西', '北']);
      expect([for (var i = 0; i < 4; i++) seatWind(i)].join(), '東南西北');
    });

    test('登入咗：「自己」排第一、帶 @帳號名、用返已連結嘅本機玩家，唔會出兩次', () {
      final list = buildCandidates(
        localPlayers: [(id: 'p1', name: '你'), (id: 'p2', name: '阿明')],
        accountLinks: {'p1': 'u1', 'p2': 'u2'},
        friends: [(id: 'u2', name: '明'), (id: 'u1', name: '大文')],
        me: (id: 'u1', name: '大文', username: 'tony'),
      );
      expect(list.first.self, isTrue);
      expect(list.first.playerId, 'p1');
      expect(list.first.accountId, 'u1');
      expect(list.first.handle, '@tony');
      expect(list.first.name, '大文');
      expect(list.where((c) => c.accountId == 'u1'), hasLength(1));
      expect(list.where((c) => c.playerId == 'p1'), hasLength(1));
    });

    test('未連結：用之前揀過嘅「我」；嗰個人連咗第二個帳號就唔用', () {
      Candidate selfOf(Map<String, String> links) => buildCandidates(
            localPlayers: [(id: 'p1', name: '你')],
            accountLinks: links,
            friends: const [],
            me: (id: 'u1', name: '大文', username: 'tony'),
            mePlayerHint: 'p1',
          ).first;
      expect(selfOf(const {}).playerId, 'p1');
      expect(selfOf(const {'p1': 'u9'}).playerId, isNull);
    });

    test('未登入：冇「自己」，同以前一樣', () {
      final list = buildCandidates(
        localPlayers: [(id: 'p1', name: '你')],
        accountLinks: const {},
        friends: const [],
      );
      expect(list.any((c) => c.self), isFalse);
    });

    test('排序：「自己」第一段；開枱坐咗第二個位都照顯示（搬位用），換人就剔走', () {
      const self = Candidate(
          name: '大文',
          playerId: 'p1',
          accountId: 'u1',
          self: true,
          handle: '@tony');
      const friend =
          Candidate(name: '阿明', playerId: 'p2', accountId: 'u2', friend: true);
      List<CandidateSection> rank({required bool movable}) => rankCandidates(
            candidates: const [self, friend],
            seated: const [self],
            membership: const {},
            groupNames: const {},
            selfMovable: movable,
          );
      final setup = rank(movable: true);
      expect(setup.first.kind, SectionKind.self);
      expect(setup.first.title, '自己');
      expect(setup.first.items.single.accountId, 'u1');
      expect(
          rank(movable: false).any((s) => s.kind == SectionKind.self), isFalse);
      // 搜尋帳號名都搵到
      expect(matchesQuery(self, 'ton'), isTrue);
    });
  });

  group('開枱', () {
    testWidgets('登入咗：四個位叫東南西北；東預設係自己；搬去南會同南對調；只坐一個位', (tester) async {
      final api = await signedIn();
      await http.runWithClient(() async {
        await pumpAt(
            tester, SetupScreen(repo: repo, api: api, onStarted: () {}));
        for (final w in seatWinds) {
          expect(find.widgetWithText(TextField, w), findsOneWidget);
        }
        expect(find.text('座位 1'), findsNothing);
        expect(seatText(tester, 0), '大文');
        expect(find.text('@tony'), findsWidgets);
        expect(find.text('自己：'), findsWidgets);

        // 座位唔再預填示範名：先喺南位打「阿明」，再撳「自己」對調。
        await tester.enterText(find.byKey(const ValueKey('seat-1')), '阿明');
        await settle(tester);
        expect(seatText(tester, 1), '阿明');
        // 南位撳「自己」→ 自己去南，原本南位（阿明）去東
        await tester
            .ensureVisible(find.byKey(const ValueKey('pick-self')).at(1));
        await tester.tap(find.byKey(const ValueKey('pick-self')).at(1));
        await settle(tester);
        expect(seatText(tester, 1), '大文');
        expect(seatText(tester, 0), '阿明');
        expect(
            [for (var i = 0; i < 4; i++) seatText(tester, i)]
                .where((t) => t == '大文'),
            hasLength(1));

        // 其餘空位打名先開得局（唔再預填阿強／阿美）
        await tester.enterText(find.byKey(const ValueKey('seat-2')), '阿強');
        await tester.enterText(find.byKey(const ValueKey('seat-3')), '阿美');
        await settle(tester);

        await tester.ensureVisible(find.text('開始記分'));
        await tester.tap(find.text('開始記分'));
        await settle(tester);
        expect(find.byType(TableScreen), findsOneWidget);
        for (final w in seatWinds) {
          expect(find.byKey(ValueKey('seat-wind-$w')), findsOneWidget);
        }
      }, () => server.client);
      final sessions = await tester.runAsync(() => repo.listSessions());
      final s =
          await tester.runAsync(() => repo.loadSession(sessions!.first.id));
      final links = await tester.runAsync(() => repo.accountLinks());
      expect(s!.players[1].name, '大文');
      expect(links![s.players[1].id], 'u1', reason: '連住自己帳號');
      expect(await tester.runAsync(() => repo.getKv('me_player_id')),
          s.players[1].id);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('未登入／本機模式：冇「自己」，東位照用本機「你」', (tester) async {
      await pumpAt(tester, SetupScreen(repo: repo, onStarted: () {}));
      expect(find.widgetWithText(TextField, '東'), findsOneWidget);
      expect(seatText(tester, 0), '你');
      expect(find.byKey(const ValueKey('pick-self')), findsNothing);
    });

    testWidgets('自己做緊另一場枱主：容許同時多場進行中牌局，東位照常預設係「自己」', (tester) async {
      final api = await signedIn();
      await tester.runAsync(() => repo.createSession(
          title: '第一場',
          players: const [
            Player(id: 'x1', name: '甲'),
            Player(id: 'x2', name: '乙'),
            Player(id: 'x3', name: '丙'),
            Player(id: 'x4', name: '丁'),
          ],
          rules: const RuleSet()));
      await http.runWithClient(() async {
        await pumpAt(
            tester, SetupScreen(repo: repo, api: api, onStarted: () {}));
        expect(seatText(tester, 0), '大文');
        expect(find.byKey(const ValueKey('busy-a:u1')), findsNothing);
      }, () => server.client);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('枱主', () {
    GameSession hostGame() {
      final s = GameSession(
        id: 'live9',
        title: '週五局',
        players: const [
          Player(id: 'h-me', name: '大文'),
          Player(id: 'h-a', name: '阿明'),
          Player(id: 'h-b', name: '阿強'),
          Player(id: 'h-c', name: '阿美'),
        ],
        rules: const RuleSet(),
      );
      s.record(const HandDraft(
          type: HandType.discard,
          winnerIds: ['h-a'],
          discarderId: 'h-b',
          faan: 3));
      return s;
    }

    Map<String, dynamic> json(GameSession g, {required String ownerId}) => {
          'id': g.id,
          'title': g.title,
          'ownerId': ownerId,
          'ownerName': ownerId == 'u1' ? '大文' : '阿明',
          'live': true,
          'updatedAt': 5,
          'players': [
            for (final p in g.participants)
              {
                'key': p.id,
                'name': p.name,
                'userId': {'h-me': 'u1', 'h-a': 'u2'}[p.id],
                'net': g.standings()[p.id]!.net,
              },
          ],
          'game': encodeSession(g),
        };

    test('remapIds：值同 key 都換', () {
      expect(
          remapIds({
            'w': ['a', 'b'],
            'a': 1,
            'n': 'a'
          }, {
            'a': 'z'
          }),
          {
            'w': ['z', 'b'],
            'z': 1,
            'n': 'z'
          });
    });

    testWidgets('朋友睇：同枱主一樣嘅牌枱，但係改唔到（冇刪除、冇轉讓、冇記分掣）', (tester) async {
      final api = await signedIn();
      server.session = json(hostGame(), ownerId: 'u2');
      await http.runWithClient(() async {
        await pumpAt(
            tester, LiveGameScreen(api: api, sessionId: 'live9', repo: repo));
        expect(find.byType(TableScreen), findsOneWidget);
        expect(find.text('阿明 記分 · 你只可以睇'), findsOneWidget);
        expect(find.text('已打 1 鋪'), findsOneWidget);
        for (final w in seatWinds) {
          expect(find.byKey(ValueKey('seat-wind-$w')), findsOneWidget);
        }
        expect(find.byTooltip('刪除牌局'), findsNothing);
        expect(find.byKey(const Key('transfer-host')), findsNothing);
        // 記分掣收埋，淨係「預覽找數」（睇）
        expect(find.text('食糊'), findsNothing);
        expect(find.text('流局'), findsNothing);
        expect(find.text('預覽找數'), findsOneWidget);
        expect(await tester.runAsync(() => repo.loadSession('live9')), isNull,
            reason: '唔係枱主唔會寫入本機');
      }, () => server.client);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('轉咗俾我：自動匯入本機接手記分；我嘅帳號用返本機「我」', (tester) async {
      final api = await signedIn();
      await tester.runAsync(() async {
        await repo.upsertPlayer(const Player(id: 'local-me', name: '我'));
        await repo.linkAccount('local-me', 'u1');
      });
      server.session = json(hostGame(), ownerId: 'u1');
      await http.runWithClient(() async {
        await pumpAt(
            tester, LiveGameScreen(api: api, sessionId: 'live9', repo: repo));
        await settle(tester);
        expect(find.byType(TableScreen), findsOneWidget);
        expect(find.byKey(const Key('read-only-banner')), findsNothing);
        final eat = find.ancestor(
            of: find.text('食糊'),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
        expect(
            tester.widget<ButtonStyleButton>(eat.first).onPressed, isNotNull);
      }, () => server.client);
      final s = await tester.runAsync(() => repo.loadSession('live9'));
      expect(s, isNotNull);
      expect(s!.hands, hasLength(1));
      expect(s.players.map((p) => p.id), contains('local-me'));
      expect(s.players.map((p) => p.id), isNot(contains('h-me')));
      expect(s.players.first.name, '我', reason: '本機名唔會俾人改');
      final links = await tester.runAsync(() => repo.accountLinks());
      expect(links!['h-a'], 'u2');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('枱主轉讓：先上傳最新、伺服器轉、本機副本刪走、轉返唯讀睇', (tester) async {
      final api = await signedIn();
      late GameController game;
      await tester.runAsync(() async {
        final s = await repo.createSession(
            title: '週五局',
            players: const [
              Player(id: 'm', name: '大文'),
              Player(id: 'a', name: '阿明'),
              Player(id: 'b', name: '阿強'),
              Player(id: 'c', name: '阿美'),
            ],
            rules: const RuleSet());
        await repo.linkAccount('m', 'u1');
        await repo.linkAccount('a', 'u2');
        await repo.setMePlayerId('m');
        game = GameController(s, repo, api: api);
      });
      await http.runWithClient(() async {
        await pumpAt(
            tester,
            GameScope(
              controller: game,
              child: TableScreen(onExit: () {}),
            ));
        await tester.tap(find.byKey(const Key('table-more')));
        await settle(tester);
        await tester.tap(find.text('轉讓枱主'));
        await settle(tester);
        expect(find.byKey(const ValueKey('host-to-u1')), findsNothing,
            reason: '自己唔喺清單');
        expect(find.text('南'), findsWidgets);
        server.session = {
          ...json(hostGame(), ownerId: 'u2'),
          'id': game.session.id,
        };
        await tester.tap(find.byKey(const ValueKey('host-to-u2')));
        await settle(tester);
        await tester.tap(find.byKey(const Key('host-transfer-confirm')));
        await settle(tester);
        await settle(tester);
        expect(server.puts, isNotEmpty, reason: '轉之前上傳最新');
        expect(server.hostPosts.single['userId'], 'u2');
        expect(server.calls.last, isNot('PUT /sessions/${game.session.id}'));
        expect(find.byType(LiveGameScreen), findsOneWidget);
        expect(find.text('阿明 記分 · 你只可以睇'), findsOneWidget);
      }, () => server.client);
      expect(await tester.runAsync(() => repo.loadSession(game.session.id)),
          isNull);
      await tester.pumpWidget(const SizedBox());
    });

    test('同步：伺服器話唔係枱主（NOT_HOST）→ 進行中本機副本刪走，唔再上傳', () async {
      final api = await signedIn();
      final s = await repo.createSession(
          title: '週五局',
          players: const [
            Player(id: 'm', name: '大文'),
            Player(id: 'a', name: '阿明'),
            Player(id: 'b', name: '阿強'),
            Player(id: 'c', name: '阿美'),
          ],
          rules: const RuleSet());
      await repo.linkAccount('m', 'u1');
      server.putReply = http.Response(
          jsonEncode({'error': '只有枱主可以改呢場', 'code': 'NOT_HOST'}), 409,
          headers: {'content-type': 'application/json; charset=utf-8'});
      await http.runWithClient(
          () => SyncService(repo, api).sync(), () => server.client);
      expect(await repo.loadSession(s.id), isNull);
      expect(await repo.unsyncedIds(), isNot(contains(s.id)));
    });
  });
}
