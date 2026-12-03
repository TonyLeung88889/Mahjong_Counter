// 離線優先 + 自動同步（好似 Word 自動儲存）：
// 伺服器熄咗照記分、即刻存本機、標「未同步」；伺服器返嚟自動推，每場只推一次。
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/data/app_database.dart';
import 'package:mahjong_counter/data/game_repository.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/sync/sync_controller.dart';
import 'package:mahjong_counter/sync/sync_service.dart';
import 'package:mahjong_counter/widgets/sync_status.dart';
import 'package:scoring/scoring.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const user = {
  'id': 'u1',
  'username': 'ming',
  'displayName': '阿明',
  'emailVerified': true,
};
const me = Player(id: 'me', name: '阿明');
const a = Player(id: 'a', name: '阿強');
const b = Player(id: 'b', name: '阿珍');
const c = Player(id: 'c', name: '阿芬');

/// 假伺服器：可以熄／開；記住每個 PUT。
class FakeServer {
  bool down = true;
  Duration putDelay = Duration.zero;
  final puts = <String, List<Map<String, dynamic>>>{};
  final calls = <String>[];
  /// 模擬雲端圈子（GET 回傳後 syncGroups 會 upsertSyncedGroup→notifyChanged）。
  List<Map<String, dynamic>> remoteGroups = const [];

  int get putCount => puts.values.fold(0, (n, l) => n + l.length);

  MockClient get client => MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (down) throw http.ClientException('Connection refused');
        http.Response ok(Object body) => http.Response(jsonEncode(body), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
        final path = req.url.path;
        if (req.method == 'PUT' && path.startsWith('/sessions/')) {
          if (putDelay > Duration.zero) await Future<void>.delayed(putDelay);
          puts
              .putIfAbsent(path.substring('/sessions/'.length), () => [])
              .add(jsonDecode(req.body) as Map<String, dynamic>);
          return ok({'ok': true});
        }
        if (path == '/health') return ok({'ok': true});
        if (path == '/me') return ok(user);
        if (path == '/me/groups') return ok(remoteGroups);
        if (req.method == 'PUT' && path.startsWith('/me/groups/')) {
          return ok({
            'id': path.split('/').last,
            'iconVersion': null,
          });
        }
        if (path == '/me/rules-presets') return ok([]);
        if (path == '/me/sessions' || path == '/sessions') return ok([]);
        return http.Response('{}', 404);
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeServer server;
  late GameRepository repo;
  late ApiClient api;
  late SyncController sync;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  Future<T> net<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => server.client);

  setUp(() async {
    server = FakeServer();
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(user),
    });
    api = ApiClient(
      store: MemoryCredentialStore({
        'auth_token': 't1',
        'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
      }),
    );
    // 伺服器熄咗：照還原登入（用上次個人資料）
    await net(() => api.load());
    repo = GameRepository(await AppDatabase.openAt(inMemoryDatabasePath));
    for (final p in [me, a, b, c]) {
      await repo.upsertPlayer(p);
    }
    await repo.setMePlayerId(me.id);
    sync = SyncController(
      repo,
      api,
      debounce: const Duration(milliseconds: 50),
    );
  });

  tearDown(() => sync.dispose());

  Future<GameSession> playOneHand() async {
    final s = await repo.createSession(
      title: '今晚',
      players: const [me, a, b, c],
      rules: const RuleSet(),
    );
    await repo.insertHand(
      s.id,
      s.record(const HandDraft(
        type: HandType.discard,
        winnerIds: ['me'],
        discarderId: 'a',
        faan: 3,
      )),
    );
    return s;
  }

  test('伺服器熄咗：照登入、記鋪即存本機、標未同步；返嚟只推一次', () async {
    await net(() async {
      expect(api.me?.displayName, '阿明', reason: '伺服器熄咗都保持登入');
      expect(sync.enabled, isTrue);

      final s = await playOneHand();
      // 本機已經有呢鋪（重新讀返）
      final again = await repo.loadSession(s.id);
      expect(again?.hands, hasLength(1));
      expect(await repo.isPendingSync(s.id), isTrue);
      expect(await repo.pendingSyncCount(), 1);

      await sync.kick();
      expect(sync.state, SyncState.offline);
      expect(sync.pending, 1);
      expect(syncStatusLabel(sync.state, sync.pending).$2, '離線（本機）· 未同步 1');
      expect(server.putCount, 0);

      // 再試多次都唔會重複（伺服器仲熄）
      await sync.kick();
      expect(sync.failures, 2);

      server.down = false;
      await sync.kick();
      expect(sync.state, SyncState.idle);
      expect(sync.pending, 0);
      expect(server.puts[s.id], hasLength(1), reason: '只推一次');
      expect(server.putCount, 1);
      expect(await repo.isPendingSync(s.id), isFalse);
      expect(syncStatusLabel(sync.state, sync.pending).$2, '已同步 ✓');

      // 冇新改動：再同步唔會再 PUT
      await sync.kick();
      await sync.kick();
      expect(server.putCount, 1);
    });
  });

  test('自動儲存：一有改動，延遲一陣自動推（唔使撳同步）', () async {
    server.down = false;
    await net(() async {
      sync.start();
      await pumpEventQueue();
      final s = await playOneHand();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await pumpEventQueue();
      expect(server.puts[s.id], isNotNull, reason: '自動推咗');
      expect(server.puts[s.id]!.last['live'], isTrue, reason: '進行中嘅標 live');
      expect(await repo.isPendingSync(s.id), isFalse);
      expect(sync.state, SyncState.idle);

      // 再記一鋪 → 再自動推最新版本
      final before = server.puts[s.id]!.length;
      await repo.insertHand(
        s.id,
        s.record(const HandDraft(
          type: HandType.selfDraw,
          winnerIds: ['b'],
          faan: 4,
        )),
      );
      expect(sync.hasUnpushed, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await pumpEventQueue();
      expect(server.puts[s.id]!.length, before + 1);

      // 找數 → 推完場版本（冇 live）
      await repo.settleSession(s);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await pumpEventQueue();
      expect(server.puts[s.id]!.last.containsKey('live'), isFalse);
      expect(await repo.pendingSyncCount(), 0);
    });
  });

  test('連續改幾次：合埋一次推（debounce）', () async {
    server.down = false;
    await net(() async {
      sync.start();
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final s = await playOneHand(); // 開枱 + 一鋪 = 兩次改動
      await repo.insertHand(
        s.id,
        s.record(const HandDraft(type: HandType.draw, winnerIds: [])),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await pumpEventQueue();
      expect(server.puts[s.id], hasLength(1));
    });
  });

  test('App 轉去背景：即刻推，唔等延遲', () async {
    server.down = false;
    sync = SyncController(repo, api, debounce: const Duration(minutes: 5));
    await net(() async {
      sync.start();
      await pumpEventQueue();
      final s = await playOneHand();
      expect(sync.hasUnpushed, isTrue);
      sync.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await pumpEventQueue();
      expect(server.puts[s.id], hasLength(1));
      expect(sync.hasUnpushed, isFalse);
    });
  });

  test('上傳途中再改：唔會誤標已同步，下一輪推最新', () async {
    final s = await playOneHand();
    final gen = repo.changeGeneration(s.id);
    await repo.insertHand(
      s.id,
      s.record(const HandDraft(type: HandType.draw, winnerIds: [])),
    );
    await repo.markSynced(s.id, generation: gen); // 舊版本上傳完
    expect(await repo.isPendingSync(s.id), isTrue);
    await repo.markSynced(s.id, generation: repo.changeGeneration(s.id));
    expect(await repo.isPendingSync(s.id), isFalse);
  });

  test('離線改個人資料：存本機，返線自動上傳一次', () async {
    await net(() async {
      await repo.setKv(
        profilePendingKey,
        jsonEncode({'displayName': '明仔', 'payme': null, 'fps': null}),
      );
      await sync.kick();
      expect(sync.state, SyncState.offline);
      server.down = false;
      server.calls.clear();
      await sync.kick();
      expect(server.calls.where((c) => c == 'PATCH /me'), hasLength(1));
      expect(await repo.getKv(profilePendingKey), isNull);
      await sync.kick();
      expect(server.calls.where((c) => c == 'PATCH /me'), hasLength(1));
    });
  });

  test('退避時間：30 秒起，倍增，最多 5 分鐘', () {
    expect(
      [for (var i = 1; i <= 7; i++) SyncController.retryDelay(i).inSeconds],
      [30, 60, 120, 240, 300, 300, 300],
    );
  });

  test('本機模式：唔同步、唔顯示狀態', () async {
    await api.setBaseUrl('');
    await sync.kick();
    expect(sync.state, SyncState.disabled);
  });

  test('背景 kick 唔轉「同步中」；只有 syncNow 先轉圈', () async {
    server.down = false;
    server.putDelay = const Duration(milliseconds: 120);
    await net(() async {
      final s = await playOneHand();
      final quiet = sync.kick();
      // 背景：全程唔應該係 syncing
      expect(sync.state, isNot(SyncState.syncing),
          reason: '背景刷新／自動推唔好轉同步字樣');
      await quiet;
      expect(sync.state, SyncState.idle);
      expect(await repo.isPendingSync(s.id), isFalse);

      server.putDelay = const Duration(milliseconds: 200);
      await repo.insertHand(
        s.id,
        s.record(const HandDraft(type: HandType.draw, winnerIds: [])),
      );
      final visible = sync.syncNow();
      expect(sync.state, SyncState.syncing, reason: '手動同步先顯示同步中');
      await visible;
      expect(sync.state, SyncState.idle);
      expect(syncStatusLabel(sync.state, sync.pending).$2, '已同步 ✓');
    });
  });

  test('同步途中 notifyChanged（圈子 upsert）唔會令「同步中」死循環', () async {
    server.down = false;
    server.putDelay = const Duration(milliseconds: 150);
    // 至少一個雲端圈子：syncGroups → upsertSyncedGroup → notifyChanged
    server.remoteGroups = [
      {
        'id': 'g1',
        'name': '週末局',
        'updatedAt': 1,
        'memberIds': ['u1'],
        'members': [
          {'id': 'u1', 'displayName': '阿明'},
        ],
        'iAmOwner': true,
        'ownerId': 'u1',
      },
    ];
    await net(() async {
      sync.start();
      await pumpEventQueue();
      await playOneHand();
      // 等 debounce 開同步 + 途中再 spam notify（似 hydrate／多個圈子）
      await Future<void>.delayed(const Duration(milliseconds: 80));
      for (var i = 0; i < 25; i++) {
        repo.notifyChanged();
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await pumpEventQueue();
      expect(sync.state, SyncState.idle, reason: '同步完應 idle，唔好一直「同步中」');
      expect(server.putCount, greaterThanOrEqualTo(1));
      // 再等一陣：唔好因為 upsert 通知再踢入 syncing
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await pumpEventQueue();
      expect(sync.state, SyncState.idle);
      expect(syncStatusLabel(sync.state, sync.pending).$2, '已同步 ✓');
    });
  });
}
