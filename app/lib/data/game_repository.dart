import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:scoring/scoring.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../stats/session_stats.dart';
import 'app_database.dart';
import 'models.dart';

class GameRepository {
  GameRepository(this._db);
  final AppDatabase _db;
  final _uuid = const Uuid();
  Database get db => _db.db;

  String newId() => _uuid.v4();

  // ---------- 自動同步（好似 Word 自動儲存）----------

  final _changes = StreamController<void>.broadcast(sync: true);
  final _changeGen = <String, int>{};

  /// 每次本機有改動（要同步嘅嘢）就會響；同步器收到會延遲 ~1.5 秒自動上傳。
  Stream<void> get changes => _changes.stream;

  /// 清走本機所有資料（網頁版：同一個瀏覽器換咗另一個帳號登入，
  /// 唔可以見到上一個人嘅牌局）。資料表結構保留。
  Future<void> wipeAll() async {
    final tables =
        await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name NOT LIKE 'sqlite_%' AND name != 'android_metadata'");
    await db.transaction((t) async {
      for (final r in tables) {
        await t.delete('"${r['name']}"');
      }
    });
    notifyChanged();
  }

  void notifyChanged() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// 呢場牌局喺呢個 process 入面改過幾多次（上傳期間有改動就唔標已同步）。
  int changeGeneration(String sessionId) => _changeGen[sessionId] ?? 0;

  Future<List<Player>> allPlayers() async {
    final rows = await db.query('players', orderBy: 'created_at DESC');
    return [
      for (final r in rows)
        Player(
          id: r['id'] as String,
          name: r['name'] as String,
        ),
    ];
  }

  /// 新玩家就插入；舊玩家只更新名，唔會洗走頭像／帳號連結。
  Future<Player> upsertPlayer(Player player) async {
    final inserted = await db.insert(
        'players',
        {
          'id': player.id,
          'name': player.name,
          'created_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
    if (inserted == 0) {
      await db.update(
        'players',
        {'name': player.name},
        where: 'id = ?',
        whereArgs: [player.id],
      );
    }
    return player;
  }

  // ---------- 頭像 ----------

  Future<void> setAvatar(String playerId, Uint8List? bytes) async {
    await db.update(
      'players',
      {'avatar': bytes},
      where: 'id = ?',
      whereArgs: [playerId],
    );
  }

  Future<Uint8List?> avatarOf(String playerId) async {
    final rows = await db.query(
      'players',
      columns: ['avatar'],
      where: 'id = ?',
      whereArgs: [playerId],
    );
    if (rows.isEmpty) return null;
    return _blob(rows.first['avatar']);
  }

  /// 一次過攞幾個玩家嘅頭像；冇相嘅唔會出現喺 map。
  Future<Map<String, Uint8List>> avatarsFor(Iterable<String> ids) async {
    final list = ids.toSet().toList();
    if (list.isEmpty) return {};
    final marks = List.filled(list.length, '?').join(',');
    final rows = await db.rawQuery(
      'SELECT id, avatar FROM players WHERE avatar IS NOT NULL AND id IN ($marks)',
      list,
    );
    return {
      for (final r in rows)
        if (_blob(r['avatar']) case final b?) r['id'] as String: b,
    };
  }

  static Uint8List? _blob(Object? v) {
    if (v == null) return null;
    if (v is Uint8List) return v.isEmpty ? null : v;
    if (v is List<int>) return v.isEmpty ? null : Uint8List.fromList(v);
    return null;
  }

  // ---------- 本機身份同帳號連結 ----------

  Future<String?> getKv(String key) async {
    final rows = await db.query('kv', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setKv(String key, String? value) async {
    if (value == null) {
      await db.delete('kv', where: 'key = ?', whereArgs: [key]);
    } else {
      await db.insert(
          'kv',
          {
            'key': key,
            'value': value,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// 「我」係邊個本機玩家。未揀過就用最近一場第一個座位（開枱預設「你」）。
  Future<String?> mePlayerId() async {
    final saved = await getKv('me_player_id');
    if (saved != null) {
      final exists = await db.query(
        'players',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [saved],
      );
      if (exists.isNotEmpty) return saved;
    }
    final rows = await db.rawQuery('''
SELECT s.player_id FROM seats s
INNER JOIN sessions x ON x.id = s.session_id
WHERE s.seat_index = 0
ORDER BY x.started_at DESC
LIMIT 1
''');
    if (rows.isNotEmpty) return rows.first['player_id'] as String;
    final players = await allPlayers();
    return players.isEmpty ? null : players.first.id;
  }

  Future<void> setMePlayerId(String id) => setKv('me_player_id', id);

  /// 每個群組上次用開嘅規則（注碼）。冇群組嘅臨時局共用一個。
  static String lastRulesKey(String? groupId) =>
      'last_rules:${groupId ?? '_none'}';

  Future<RuleSet?> lastRulesFor(String? groupId) async {
    final raw = await getKv(lastRulesKey(groupId));
    if (raw == null) return null;
    try {
      return RuleSet.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on FormatException {
      return null;
    }
  }

  Future<void> saveLastRules(String? groupId, RuleSet rules) =>
      setKv(lastRulesKey(groupId), jsonEncode(rules.toJson()));

  Future<void> linkAccount(String playerId, String? accountId) async {
    if (accountId != null) {
      // 一個帳號只連一個本機玩家。
      await db.update(
        'players',
        {'account_id': null},
        where: 'account_id = ? AND id != ?',
        whereArgs: [accountId, playerId],
      );
    }
    await db.update(
      'players',
      {'account_id': accountId},
      where: 'id = ?',
      whereArgs: [playerId],
    );
  }

  Future<String?> accountOf(String playerId) async {
    final rows = await db.query(
      'players',
      columns: ['account_id'],
      where: 'id = ?',
      whereArgs: [playerId],
    );
    return rows.isEmpty ? null : rows.first['account_id'] as String?;
  }

  Future<String?> playerForAccount(String accountId) async {
    final rows = await db.query(
      'players',
      columns: ['id'],
      where: 'account_id = ?',
      whereArgs: [accountId],
    );
    return rows.isEmpty ? null : rows.first['id'] as String;
  }

  /// 一個帳號同一時間只可以喺一場未完嘅牌局：其他進行中牌局（[exceptSession]
  /// 除外）而家坐喺枱（換人之後計）、有連結帳號嘅帳號 id。冇帳號嘅客人唔計。
  Future<Set<String>> accountsInLiveGames({String? exceptSession}) async {
    final seats = await db.rawQuery(
      'SELECT s.session_id, s.seat_index, s.player_id FROM seats s '
      'JOIN sessions x ON x.id = s.session_id '
      'WHERE x.status = ? AND x.id != ?',
      [SessionStatus.playing.name, exceptSession ?? ''],
    );
    final swaps = await db.rawQuery(
      'SELECT w.session_id, w.seat_index, w.in_id FROM seat_swaps w '
      'JOIN sessions x ON x.id = w.session_id '
      'WHERE x.status = ? AND x.id != ? '
      'ORDER BY w.after_hand ASC, w.seq ASC',
      [SessionStatus.playing.name, exceptSession ?? ''],
    );
    final current = <String, Map<int, String>>{};
    for (final r in [...seats, ...swaps]) {
      final pid = (r['player_id'] ?? r['in_id']) as String;
      (current[r['session_id'] as String] ??= {})[r['seat_index'] as int] = pid;
    }
    final links = await accountLinks();
    return {
      for (final m in current.values)
        for (final pid in m.values)
          if (links[pid] != null) links[pid]!,
    };
  }

  /// 呢場有份嘅帳號 id（開枱座位 + 換入嘅人）。
  Future<Set<String>> accountsInSession(String sessionId) async {
    final rows = await db.rawQuery(
      'SELECT p.account_id FROM players p WHERE p.account_id IS NOT NULL AND '
      '(p.id IN (SELECT player_id FROM seats WHERE session_id = ?1) OR '
      'p.id IN (SELECT in_id FROM seat_swaps WHERE session_id = ?1))',
      [sessionId],
    );
    return {for (final r in rows) r['account_id'] as String};
  }

  /// 本機玩家 id → 伺服器帳號 id（只包有連結嘅）。
  Future<Map<String, String>> accountLinks() async {
    final rows = await db.query(
      'players',
      columns: ['id', 'account_id'],
      where: 'account_id IS NOT NULL',
    );
    return {for (final r in rows) r['id'] as String: r['account_id'] as String};
  }

  // ---------- 戰績 ----------

  /// 所有已找數牌局（以場為單位），俾 `session_stats.dart` 計。
  Future<List<SessionRecord>> settledRecords() => _records(const ['settled']);

  /// 上傳用：已找數 + 進行中嘅牌局。
  Future<List<SessionRecord>> syncRecords() =>
      _records(const ['settled', 'playing']);

  Future<List<SessionRecord>> _records(List<String> statuses) async {
    final marks = List.filled(statuses.length, '?').join(', ');
    final groups = {for (final g in await allGroups()) g.id: g.name};
    final sessions = await db.query(
      'sessions',
      where: 'status IN ($marks)',
      whereArgs: statuses,
      orderBy: 'started_at DESC',
    );
    if (sessions.isEmpty) return [];
    final seatRows = await db.rawQuery(
      '''
SELECT s.session_id, s.player_id, p.name FROM seats s
INNER JOIN players p ON p.id = s.player_id
INNER JOIN sessions x ON x.id = s.session_id
WHERE x.status IN ($marks)
''',
      statuses,
    );
    // 中途入替嘅人都係參與者。
    final swapRows = await db.rawQuery(
      '''
SELECT w.session_id, w.in_id AS player_id, p.name FROM seat_swaps w
INNER JOIN players p ON p.id = w.in_id
INNER JOIN sessions x ON x.id = w.session_id
WHERE x.status IN ($marks)
''',
      statuses,
    );
    final swapList = await db.rawQuery(
      '''
SELECT w.session_id, w.after_hand, w.seat_index, w.out_id, w.in_id
FROM seat_swaps w
INNER JOIN sessions x ON x.id = w.session_id
WHERE x.status IN ($marks)
ORDER BY w.id
''',
      statuses,
    );
    final swapsBySession = <String, List<SwapRecord>>{};
    for (final r in swapList) {
      swapsBySession.putIfAbsent(r['session_id'] as String, () => []).add(
            SwapRecord(
              afterHand: r['after_hand'] as int,
              seat: r['seat_index'] as int,
              outId: r['out_id'] as String,
              inId: r['in_id'] as String,
            ),
          );
    }
    final netRows = await db.rawQuery(
      '''
SELECT h.session_id, d.player_id, SUM(d.amount) AS net,
  SUM(d.hu) AS hu, SUM(d.zimo) AS zimo, SUM(d.chong) AS chong FROM hands h
INNER JOIN hand_deltas d ON d.hand_id = h.id
INNER JOIN sessions x ON x.id = h.session_id
WHERE x.status IN ($marks)
GROUP BY h.session_id, d.player_id
''',
      statuses,
    );
    final extraRows = await db.rawQuery(
      '''
SELECT e.* FROM extra_events e
INNER JOIN sessions x ON x.id = e.session_id
WHERE x.status IN ($marks)
ORDER BY e.session_id, e.seq
''',
      statuses,
    );

    final names = <String, Map<String, String>>{};
    final nets = <String, Map<String, int>>{};
    for (final r in [...seatRows, ...swapRows]) {
      final sid = r['session_id'] as String;
      final pid = r['player_id'] as String;
      names.putIfAbsent(sid, () => {})[pid] = r['name'] as String;
      nets.putIfAbsent(sid, () => {})[pid] = 0;
    }
    final counts = <String, Map<String, PlayerCounts>>{};
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    for (final r in netRows) {
      final sid = r['session_id'] as String;
      final pid = r['player_id'] as String;
      nets.putIfAbsent(sid, () => {})[pid] = n(r['net']);
      counts.putIfAbsent(sid, () => {})[pid] = PlayerCounts(
        hu: n(r['hu']),
        zimo: n(r['zimo']),
        chong: n(r['chong']),
      );
    }
    // 槓／追豬計入淨額。
    for (final r in extraRows) {
      final sid = r['session_id'] as String;
      final e = _extraFromRow(r);
      final m = nets.putIfAbsent(sid, () => {});
      for (final d in e.deltas) {
        m[d.playerId] = (m[d.playerId] ?? 0) + d.amount;
      }
    }
    // 兩兩流向：一場淨額比例分拆（唔再逐鋪）。
    final transfers = {
      for (final e in nets.entries) e.key: pairFlowsFromNets(e.value),
    };
    return [
      for (final s in sessions)
        SessionRecord(
          id: s['id'] as String,
          title: s['title'] as String,
          groupName: groups[s['group_id']],
          startedAt: DateTime.fromMillisecondsSinceEpoch(
            s['started_at'] as int,
          ),
          settledAt: s['settled_at'] == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(s['settled_at'] as int),
          nets: nets[s['id']] ?? const {},
          names: names[s['id']] ?? const {},
          transfers: transfers[s['id']] ?? const [],
          swaps: swapsBySession[s['id']] ?? const [],
          mode: _modeOf(s['rules_json']),
          counts: counts[s['id']] ?? const {},
          live: s['status'] == SessionStatus.playing.name,
        ),
    ];
  }

  /// 已找數但未上傳伺服器嘅牌局 id。
  Future<List<String>> unsyncedSettledIds() async {
    final rows = await db.query(
      'sessions',
      columns: ['id'],
      where: 'status = ? AND synced_at IS NULL',
      whereArgs: [SessionStatus.settled.name],
    );
    return [for (final r in rows) r['id'] as String];
  }

  /// 牌局有改動 = 要重新上傳（伺服器 PUT 係按 id 覆蓋，重試唔會重複）。
  Future<void> _markPending(String sessionId) async {
    _changeGen[sessionId] = changeGeneration(sessionId) + 1;
    await db.update(
      'sessions',
      {'synced_at': null},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    notifyChanged();
  }

  static GameMode? _modeOf(Object? rulesJson) {
    if (rulesJson is! String) return null;
    try {
      return RuleSet.fromJson(jsonDecode(rulesJson) as Map<String, dynamic>)
          .mode;
    } on Object {
      return null;
    }
  }

  /// 所有未上傳嘅牌局 id（進行中 + 已找數）。
  Future<List<String>> unsyncedIds() async {
    final rows = await db.query(
      'sessions',
      columns: ['id'],
      where: 'synced_at IS NULL',
    );
    return [for (final r in rows) r['id'] as String];
  }

  /// 進行中嘅牌局 id（上傳時標 `live`，伺服器唔會當完場）。
  Future<Set<String>> liveSessionIds() async {
    final rows = await db.query(
      'sessions',
      columns: ['id'],
      where: 'status = ?',
      whereArgs: [SessionStatus.playing.name],
    );
    return {for (final r in rows) r['id'] as String};
  }

  /// 等緊上傳嘅牌局數目（「未同步 N」）。
  Future<int> pendingSyncCount() async =>
      (await unsyncedIds()).length + (await tombstonedIds()).length;

  /// 未通知伺服器嘅已刪牌局。
  Future<Set<String>> tombstonedIds() async {
    final rows = await db.query('session_tombstones', columns: ['session_id']);
    return {for (final r in rows) r['session_id'] as String};
  }

  /// 伺服器確認刪咗。
  Future<void> clearTombstone(String id) => db.delete(
        'session_tombstones',
        where: 'session_id = ?',
        whereArgs: [id],
      );

  /// 呢場係咪未上傳（改動後到上傳成功之前都係）。
  Future<bool> isPendingSync(String sessionId) async {
    final rows = await db.query(
      'sessions',
      columns: ['synced_at'],
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    return rows.isNotEmpty && rows.first['synced_at'] == null;
  }

  /// [generation]：開始上傳嗰陣嘅 [changeGeneration]；之後再有改動就唔標，
  /// 等下一輪再上傳最新版本。
  Future<void> markSynced(String sessionId, {int? generation}) async {
    if (generation != null && generation != changeGeneration(sessionId)) {
      return;
    }
    await db.update(
      'sessions',
      {'synced_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<List<SavedGroup>> allGroups() async {
    final rows = await db.query('groups', orderBy: 'created_at DESC');
    return [
      for (final r in rows)
        SavedGroup(id: r['id'] as String, name: r['name'] as String),
    ];
  }

  Future<SavedGroup> createGroup(String name) async {
    final group = SavedGroup(id: newId(), name: name);
    await db.insert('groups', {
      'id': group.id,
      'name': group.name,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    return group;
  }

  Future<void> addMember(String groupId, String playerId) async {
    await db.insert(
        'group_members',
        {
          'group_id': groupId,
          'player_id': playerId,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> removeMember(String groupId, String playerId) async {
    await db.delete(
      'group_members',
      where: 'group_id = ? AND player_id = ?',
      whereArgs: [groupId, playerId],
    );
  }

  Future<void> renameGroup(String groupId, String name) async {
    await db.update(
      'groups',
      {'name': name},
      where: 'id = ?',
      whereArgs: [groupId],
    );
    // 上傳資料有圈子名：用呢個圈子嘅牌局要重新上傳。
    final rows = await db.query(
      'sessions',
      columns: ['id'],
      where: 'group_id = ?',
      whereArgs: [groupId],
    );
    for (final r in rows) {
      await _markPending(r['id'] as String);
    }
  }

  /// 刪除分類／圈子：只刪分類同成員關係。舊牌局同對帳保留
  /// （顯示做「已刪除圈子」）。
  Future<void> deleteGroup(String groupId) async {
    await db.transaction((txn) async {
      await txn.delete(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
      await txn.delete('groups', where: 'id = ?', whereArgs: [groupId]);
    });
  }

  /// 本機玩家 id → 所屬分類 id。
  Future<Map<String, Set<String>>> groupMembership() async {
    final rows = await db.query('group_members');
    final out = <String, Set<String>>{};
    for (final r in rows) {
      out
          .putIfAbsent(r['player_id'] as String, () => {})
          .add(r['group_id'] as String);
    }
    return out;
  }

  /// 一次過設定某玩家屬於邊幾個分類。
  Future<void> setPlayerGroups(String playerId, Set<String> groupIds) async {
    await db.transaction((txn) async {
      await txn.delete(
        'group_members',
        where: 'player_id = ?',
        whereArgs: [playerId],
      );
      for (final g in groupIds) {
        await txn.insert(
            'group_members',
            {
              'group_id': g,
              'player_id': playerId,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
  }

  Future<List<Player>> groupMembers(String groupId) async {
    final rows = await db.rawQuery(
      '''
SELECT p.* FROM players p
INNER JOIN group_members m ON m.player_id = p.id
WHERE m.group_id = ?
ORDER BY p.name
''',
      [groupId],
    );
    return [
      for (final r in rows)
        Player(id: r['id'] as String, name: r['name'] as String),
    ];
  }

  Future<GameSession> createSession({
    required String title,
    required List<Player> players,
    required RuleSet rules,
    String? groupId,
  }) async {
    for (final p in players) {
      await upsertPlayer(p);
      if (groupId != null) await addMember(groupId, p.id);
    }
    final session = GameSession(
      id: newId(),
      title: title,
      players: players,
      rules: rules,
      groupId: groupId,
    );
    await db.insert('sessions', {
      'id': session.id,
      'title': session.title,
      'group_id': groupId,
      'status': session.status.name,
      'rules_json': jsonEncode(rules.toJson()),
      'started_at': session.startedAt.millisecondsSinceEpoch,
    });
    for (var i = 0; i < players.length; i++) {
      await db.insert('seats', {
        'session_id': session.id,
        'player_id': players[i].id,
        'seat_index': i,
      });
    }
    _changeGen[session.id] = 1;
    notifyChanged();
    return session;
  }

  /// 匯入一場由第二部機記嘅牌局（例如接手做枱主）：座位、逐鋪、換人、槓／豬
  /// 照抄，id 唔變。本機已經有嘅玩家唔會改名。之後標記「要上傳」。

  /// 雲端摘要（冇逐鋪）：只寫 session + seats + 玩家，主頁睇到舊局。
  Future<void> importCloudStub(Map<String, dynamic> raw) async {
    final id = raw['id'] as String?;
    if (id == null) return;
    if ((await db.query('sessions', where: 'id = ?', whereArgs: [id]))
        .isNotEmpty) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final title = (raw['title'] as String?)?.trim();
    final startedAt = (raw['startedAt'] as num?)?.toInt() ?? now;
    final settledAt = (raw['settledAt'] as num?)?.toInt();
    final live = raw['live'] == true && settledAt == null;
    final players =
        (raw['players'] as List? ?? const []).cast<Map<String, dynamic>>();
    for (final pl in players) {
      final key = pl['key'] as String?;
      final name = (pl['name'] as String?) ?? '玩家';
      if (key == null) continue;
      await db.insert(
        'players',
        {'id': key, 'name': name, 'created_at': now},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      final uid = pl['userId'] as String?;
      if (uid != null) await linkAccount(key, uid);
    }
    await db.insert('sessions', {
      'id': id,
      'title': (title == null || title.isEmpty) ? '牌局' : title,
      'group_id': null,
      'status': live ? SessionStatus.playing.name : SessionStatus.settled.name,
      'rules_json': '{}',
      'started_at': startedAt,
      if (settledAt != null) 'settled_at': settledAt,
    });
    var i = 0;
    for (final pl in players) {
      if (i >= 4) break;
      final key = pl['key'] as String?;
      if (key == null) continue;
      await db.insert('seats', {
        'session_id': id,
        'player_id': key,
        'seat_index': i,
      });
      i++;
    }
  }

  Future<void> importSession(GameSession s) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final p in s.participants) {
      await db.insert(
        'players',
        {'id': p.id, 'name': p.name, 'created_at': now},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await db.insert('sessions', {
      'id': s.id,
      'title': s.title,
      'group_id': null,
      'status': s.status.name,
      'rules_json': jsonEncode(s.rules.toJson()),
      'started_at': s.startedAt.millisecondsSinceEpoch,
    });
    for (var i = 0; i < s.initialPlayers.length; i++) {
      await db.insert('seats', {
        'session_id': s.id,
        'player_id': s.initialPlayers[i].id,
        'seat_index': i,
      });
    }
    for (final h in s.hands) {
      await insertHand(s.id, h);
    }
    for (final w in s.swaps) {
      await db.insert('seat_swaps', {
        'session_id': s.id,
        'after_hand': w.afterHand,
        'seq': w.seq,
        'seat_index': w.seat,
        'out_id': w.outgoing.id,
        'in_id': w.incoming.id,
        'created_at': now,
      });
    }
    for (final e in s.extras) {
      await insertExtra(s.id, e);
    }
    await _markPending(s.id);
  }

  Future<void> insertHand(String sessionId, HandResult hand) async {
    await _markPending(sessionId);
    final handId = await db.insert('hands', {
      'session_id': sessionId,
      'hand_index': hand.index,
      'type': hand.type.name,
      'winner_ids': jsonEncode(hand.winnerIds),
      'discarder_id': hand.discarderId,
      'faan': hand.faan,
      'bao_player_id': hand.baoPlayerId,
      'note': hand.note,
      'horses': hand.horses,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    for (final d in hand.deltas) {
      await db.insert('hand_deltas', {
        'hand_id': handId,
        'player_id': d.playerId,
        'amount': d.amount,
        'hu': d.hu,
        'chong': d.chong,
        'zimo': d.zimo,
      });
    }
  }

  Future<void> deleteLastHand(String sessionId) async {
    await _markPending(sessionId);
    final rows = await db.query(
      'hands',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'hand_index DESC',
      limit: 1,
    );
    if (rows.isEmpty) return;
    final id = rows.first['id'] as int;
    await db.delete('hand_deltas', where: 'hand_id = ?', whereArgs: [id]);
    await db.delete('hands', where: 'id = ?', whereArgs: [id]);
  }

  Future<GameSession?> loadSession(String sessionId) async {
    final sessionRows = await db.query(
      'sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    if (sessionRows.isEmpty) return null;
    final s = sessionRows.first;
    final seatRows = await db.query(
      'seats',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'seat_index ASC',
    );
    final players = <Player>[];
    for (final seat in seatRows) {
      final p = await db.query(
        'players',
        where: 'id = ?',
        whereArgs: [seat['player_id']],
      );
      if (p.isEmpty) continue;
      players.add(
        Player(id: p.first['id'] as String, name: p.first['name'] as String),
      );
    }
    final session = GameSession(
      id: sessionId,
      title: s['title'] as String,
      players: players,
      rules: RuleSet.fromJson(
        jsonDecode(s['rules_json'] as String) as Map<String, dynamic>,
      ),
      groupId: s['group_id'] as String?,
      status: SessionStatus.values.firstWhere(
        (e) => e.name == s['status'],
        orElse: () => SessionStatus.playing,
      ),
      startedAt: DateTime.fromMillisecondsSinceEpoch(s['started_at'] as int),
      settledAt: s['settled_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(s['settled_at'] as int),
    );
    final handRows = await db.query(
      'hands',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'hand_index ASC',
    );
    final restored = <HandResult>[];
    for (final h in handRows) {
      final deltas = await db.query(
        'hand_deltas',
        where: 'hand_id = ?',
        whereArgs: [h['id']],
      );
      restored.add(
        HandResult(
          index: h['hand_index'] as int,
          type: HandType.values.firstWhere((e) => e.name == h['type']),
          winnerIds: (jsonDecode(h['winner_ids'] as String) as List)
              .map((e) => e as String)
              .toList(),
          discarderId: h['discarder_id'] as String?,
          faan: h['faan'] as int,
          baoPlayerId: h['bao_player_id'] as String?,
          note: h['note'] as String?,
          horses: (h['horses'] as int?) ?? 0,
          deltas: [
            for (final d in deltas)
              PlayerDelta(
                playerId: d['player_id'] as String,
                amount: d['amount'] as int,
                hu: d['hu'] as int,
                chong: d['chong'] as int,
                zimo: d['zimo'] as int,
              ),
          ],
        ),
      );
    }
    session.restore(
      hands: restored,
      swaps: await _loadSwaps(sessionId),
      extras: await _loadExtras(sessionId),
    );
    return session;
  }

  Future<List<SeatSwap>> _loadSwaps(String sessionId) async {
    final rows = await db.rawQuery(
      '''
SELECT w.after_hand, w.seq, w.seat_index, w.out_id, w.in_id,
       po.name AS out_name, pi.name AS in_name
FROM seat_swaps w
LEFT JOIN players po ON po.id = w.out_id
LEFT JOIN players pi ON pi.id = w.in_id
WHERE w.session_id = ?
ORDER BY w.id ASC
''',
      [sessionId],
    );
    return [
      for (final r in rows)
        SeatSwap(
          afterHand: r['after_hand'] as int,
          seq: (r['seq'] as int?) ?? 0,
          seat: r['seat_index'] as int,
          outgoing: Player(
            id: r['out_id'] as String,
            name: (r['out_name'] as String?) ?? '?',
          ),
          incoming: Player(
            id: r['in_id'] as String,
            name: (r['in_name'] as String?) ?? '?',
          ),
        ),
    ];
  }

  /// 記低一次換人（新玩家會先寫入 players）。
  Future<void> insertSwap(String sessionId, SeatSwap swap) async {
    await _markPending(sessionId);
    await upsertPlayer(swap.incoming);
    await db.insert('seat_swaps', {
      'session_id': sessionId,
      'after_hand': swap.afterHand,
      'seq': swap.seq,
      'seat_index': swap.seat,
      'out_id': swap.outgoing.id,
      'in_id': swap.incoming.id,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<List<ExtraPayment>> _loadExtras(String sessionId) async {
    final rows = await db.query(
      'extra_events',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'seq ASC',
    );
    return [for (final r in rows) _extraFromRow(r)];
  }

  ExtraPayment _extraFromRow(Map<String, Object?> r) => ExtraPayment(
        afterHand: r['after_hand'] as int,
        seq: r['seq'] as int,
        kind: ExtraKind.values.firstWhere((k) => k.name == r['kind']),
        actorId: r['actor_id'] as String,
        fromId: r['from_id'] as String?,
        deltas: [
          for (final d in (jsonDecode(
            r['deltas_json'] as String,
          ) as List)
              .cast<Map<String, dynamic>>())
            PlayerDelta(
              playerId: d['playerId'] as String,
              amount: d['amount'] as int,
            ),
        ],
      );

  /// 記低一次槓／追豬。
  Future<void> insertExtra(String sessionId, ExtraPayment e) async {
    await _markPending(sessionId);
    await db.insert('extra_events', {
      'session_id': sessionId,
      'after_hand': e.afterHand,
      'seq': e.seq,
      'kind': e.kind.name,
      'actor_id': e.actorId,
      'from_id': e.fromId,
      'deltas_json': jsonEncode(e.toJson()['deltas']),
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> deleteExtra(String sessionId, int seq) async {
    await _markPending(sessionId);
    await db.delete(
      'extra_events',
      where: 'session_id = ? AND seq = ?',
      whereArgs: [sessionId, seq],
    );
  }

  /// 刪除最後一次換人（Undo 用）。
  Future<void> deleteLastSwap(String sessionId) async {
    await _markPending(sessionId);
    await db.rawDelete(
      '''
DELETE FROM seat_swaps WHERE id = (
  SELECT MAX(id) FROM seat_swaps WHERE session_id = ?
)''',
      [sessionId],
    );
  }

  Future<List<SessionSummary>> listSessions() async {
    final rows = await db.query('sessions', orderBy: 'started_at DESC');
    final groups = {for (final g in await allGroups()) g.id: g.name};
    final out = <SessionSummary>[];
    for (final r in rows) {
      final seats = await db.rawQuery(
        '''
SELECT p.name FROM seats s
INNER JOIN players p ON p.id = s.player_id
WHERE s.session_id = ?
UNION ALL
SELECT p.name FROM seat_swaps w
INNER JOIN players p ON p.id = w.in_id
WHERE w.session_id = ?
''',
        [r['id'], r['id']],
      );
      out.add(
        SessionSummary(
          id: r['id'] as String,
          title: r['title'] as String,
          status: r['status'] as String,
          startedAt: DateTime.fromMillisecondsSinceEpoch(
            r['started_at'] as int,
          ),
          settledAt: r['settled_at'] == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(r['settled_at'] as int),
          groupName: groups[r['group_id']],
          playerNames: [for (final s in seats) s['name'] as String],
        ),
      );
    }
    return out;
  }

  Future<void> settleSession(GameSession session) async {
    final transfers = session.settlement();
    await db.delete(
      'transfers',
      where: 'session_id = ?',
      whereArgs: [session.id],
    );
    for (final t in transfers) {
      await db.insert('transfers', {
        'session_id': session.id,
        'from_id': t.fromId,
        'to_id': t.toId,
        'amount': t.amount,
      });
    }
    final now = DateTime.now();
    await db.update(
      'sessions',
      {
        'status': SessionStatus.settled.name,
        'settled_at': now.millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [session.id],
    );
    await _markPending(session.id);
    session
      ..status = SessionStatus.settled
      ..settledAt = now;

    final standings = session.standings();
    final nets = {for (final e in standings.entries) e.key: e.value.net};
    final pairTransfers = pairFlowsFromNets(nets);
    final seen = <String>{};
    for (final t in pairTransfers) {
      final key = ([t.fromId, t.toId]..sort()).join('|');
      final first = seen.add(key);
      await _applyPair(
        fromId: t.fromId,
        toId: t.toId,
        amount: t.amount,
        groupId: session.groupId,
        standings: standings,
        incrementGames: first,
      );
    }
  }

  Future<void> _applyPair({
    required String fromId,
    required String toId,
    required num amount,
    required String? groupId,
    required Map<String, PlayerStanding> standings,
    required bool incrementGames,
  }) async {
    // from paid to, so `to` won `amount` from `from`.
    await _bumpPair(
      winnerId: toId,
      loserId: fromId,
      amount: amount,
      groupId: '',
      standing: standings[toId],
      loserStanding: standings[fromId],
      incrementGames: incrementGames,
    );
    if (groupId != null && groupId.isNotEmpty) {
      await _bumpPair(
        winnerId: toId,
        loserId: fromId,
        amount: amount,
        groupId: groupId,
        standing: standings[toId],
        loserStanding: standings[fromId],
        incrementGames: incrementGames,
      );
    }
  }

  Future<void> _bumpPair({
    required String winnerId,
    required String loserId,
    required num amount,
    required String groupId,
    PlayerStanding? standing,
    PlayerStanding? loserStanding,
    required bool incrementGames,
  }) async {
    final a = winnerId.compareTo(loserId) < 0 ? winnerId : loserId;
    final b = winnerId.compareTo(loserId) < 0 ? loserId : winnerId;
    final signed = winnerId == a ? amount : -amount;
    final existing = await db.query(
      'pair_balances',
      where: 'player_a = ? AND player_b = ? AND group_id = ?',
      whereArgs: [a, b, groupId],
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    if (existing.isEmpty) {
      await db.insert('pair_balances', {
        'player_a': a,
        'player_b': b,
        'group_id': groupId,
        'net_amount': signed,
        'games_count': 1,
        'hu_count': standing?.hu ?? 0,
        'chong_count': loserStanding?.chong ?? 0,
        'zimo_count': standing?.zimo ?? 0,
        'updated_at': now,
      });
    } else {
      await db.update(
        'pair_balances',
        {
          'net_amount': (existing.first['net_amount'] as num) + signed,
          'games_count':
              (existing.first['games_count'] as int) + (incrementGames ? 1 : 0),
          'updated_at': now,
        },
        where: 'player_a = ? AND player_b = ? AND group_id = ?',
        whereArgs: [a, b, groupId],
      );
    }
  }

  Future<List<LedgerRow>> ledgerFor(String myId) async {
    final players = {for (final p in await allPlayers()) p.id: p.name};
    final groups = {for (final g in await allGroups()) g.id: g.name};
    final rows = await db.query('pair_balances');
    final out = <LedgerRow>[];
    for (final r in rows) {
      final a = r['player_a'] as String;
      final b = r['player_b'] as String;
      if (a != myId && b != myId) continue;
      final other = a == myId ? b : a;
      final netStored = (r['net_amount'] as num).toDouble();
      final netFromMyView = a == myId ? netStored : -netStored;
      final gid = r['group_id'] as String;
      out.add(
        LedgerRow(
          otherId: other,
          otherName: players[other] ?? other,
          groupId: gid,
          groupLabel: gid.isEmpty ? '全部圈子合計' : (groups[gid] ?? '已刪除圈子'),
          netFromMyView: netFromMyView,
          gamesCount: r['games_count'] as int,
          hu: r['hu_count'] as int,
          chong: r['chong_count'] as int,
          zimo: r['zimo_count'] as int,
        ),
      );
    }
    out.sort((x, y) => y.netFromMyView.abs().compareTo(x.netFromMyView.abs()));
    return out;
  }

  /// 刪除牌局：本機即刻刪（還原對帳），同時寫 tombstone 排隊通知伺服器
  /// （離線都得；連返先上傳）。[tombstone] = false：伺服器已經刪咗（410）。
  Future<void> deleteSession(String id, {bool tombstone = true}) async {
    await db.transaction((txn) async {
      if (tombstone) {
        await txn.insert(
          'session_tombstones',
          {
            'session_id': id,
            'deleted_at': DateTime.now().millisecondsSinceEpoch
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      final sessions = await txn.query(
        'sessions',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (sessions.isEmpty) return;
      final session = sessions.first;
      final groupId = session['group_id'] as String?;
      final settled = session['status'] == SessionStatus.settled.name;
      if (settled) {
        // 還原對帳：用一場淨額比例分拆（同 settle 時寫入 pair_balances 嘅方法）
        final nets = <String, int>{};
        final deltaRows = await txn.rawQuery(
          'SELECT d.player_id, SUM(d.amount) AS net FROM hand_deltas d '
          'INNER JOIN hands h ON h.id = d.hand_id '
          'WHERE h.session_id = ? GROUP BY d.player_id',
          [id],
        );
        for (final r in deltaRows) {
          nets[r['player_id'] as String] = (r['net'] as num).toInt();
        }
        final extraRows = await txn.query(
          'extra_events',
          where: 'session_id = ?',
          whereArgs: [id],
        );
        for (final r in extraRows) {
          final e = _extraFromRow(r);
          for (final d in e.deltas) {
            nets[d.playerId] = (nets[d.playerId] ?? 0) + d.amount;
          }
        }
        final pairTransfers = pairFlowsFromNets(nets);
        final seen = <String>{};
        for (final t in pairTransfers) {
          final key = ([t.fromId, t.toId]..sort()).join('|');
          final first = seen.add(key);
          await _bumpPairTxn(
            txn,
            winnerId: t.fromId,
            loserId: t.toId,
            amount: t.amount,
            groupId: '',
            incrementGames: first,
            reverseGames: true,
          );
          if (groupId != null && groupId.isNotEmpty) {
            await _bumpPairTxn(
              txn,
              winnerId: t.fromId,
              loserId: t.toId,
              amount: t.amount,
              groupId: groupId,
              incrementGames: first,
              reverseGames: true,
            );
          }
        }
      }

      final hands = await txn.query(
        'hands',
        where: 'session_id = ?',
        whereArgs: [id],
      );
      for (final h in hands) {
        await txn.delete(
          'hand_deltas',
          where: 'hand_id = ?',
          whereArgs: [h['id']],
        );
      }
      await txn.delete('hands', where: 'session_id = ?', whereArgs: [id]);
      await txn.delete('seats', where: 'session_id = ?', whereArgs: [id]);
      await txn.delete('seat_swaps', where: 'session_id = ?', whereArgs: [id]);
      await txn.delete(
        'extra_events',
        where: 'session_id = ?',
        whereArgs: [id],
      );
      await txn.delete('transfers', where: 'session_id = ?', whereArgs: [id]);
      await txn.delete('sessions', where: 'id = ?', whereArgs: [id]);
    });
    notifyChanged();
  }

  Future<void> _bumpPairTxn(
    Transaction txn, {
    required String winnerId,
    required String loserId,
    required num amount,
    required String groupId,
    required bool incrementGames,
    bool reverseGames = false,
  }) async {
    final a = winnerId.compareTo(loserId) < 0 ? winnerId : loserId;
    final b = winnerId.compareTo(loserId) < 0 ? loserId : winnerId;
    final signed = winnerId == a ? amount : -amount;
    final existing = await txn.query(
      'pair_balances',
      where: 'player_a = ? AND player_b = ? AND group_id = ?',
      whereArgs: [a, b, groupId],
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    final gamesDelta = incrementGames ? (reverseGames ? -1 : 1) : 0;
    if (existing.isEmpty) {
      if (reverseGames) return;
      await txn.insert('pair_balances', {
        'player_a': a,
        'player_b': b,
        'group_id': groupId,
        'net_amount': signed,
        'games_count': gamesDelta < 0 ? 0 : gamesDelta,
        'hu_count': 0,
        'chong_count': 0,
        'zimo_count': 0,
        'updated_at': now,
      });
      return;
    }
    final nextNet = (existing.first['net_amount'] as num) + signed;
    final nextGames = (existing.first['games_count'] as int) + gamesDelta;
    if (reverseGames && nextGames <= 0) {
      // 冇剩任何一場：成行對帳拎走，唔留「0 場 \$0」。
      await txn.delete(
        'pair_balances',
        where: 'player_a = ? AND player_b = ? AND group_id = ?',
        whereArgs: [a, b, groupId],
      );
      return;
    }
    await txn.update(
      'pair_balances',
      {
        'net_amount': nextNet,
        'games_count': nextGames < 0 ? 0 : nextGames,
        'updated_at': now,
      },
      where: 'player_a = ? AND player_b = ? AND group_id = ?',
      whereArgs: [a, b, groupId],
    );
  }
}
