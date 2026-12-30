import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:scoring/scoring.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../roster/candidates.dart';
import '../stats/play_style.dart';
import '../stats/session_stats.dart';
import 'app_database.dart';
import 'models.dart';

class GameRepository {
  GameRepository(this._db);
  final AppDatabase _db;
  final _uuid = const Uuid();
  AppDatabase get appDb => _db;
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

  /// 按名稱搵現有玩家（精確比對）；搵唔到就建立並寫入新玩家。
  Future<Player> findOrCreatePlayer(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) {
      throw ArgumentError('玩家名稱唔可以空白');
    }
    final existing = await allPlayers();
    for (final p in existing) {
      if (p.name.trim() == clean) return p;
    }
    return upsertPlayer(Player(id: newId(), name: clean));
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

  /// 持久化德州枱狀態，並標牌局待上傳（live 參與者先睇到 Button／籌碼改動）。
  Future<void> savePokerState(String sessionId, String encoded) async {
    await setKv('poker_state:$sessionId', encoded);
    await _markPending(sessionId);
  }

  /// 持久化跑馬仔多人自動輪換狀態（候補隊列與莊位）。
  Future<void> savePaomaRotation(String sessionId, String? encoded) async {
    await setKv('paoma_rotation:$sessionId', encoded);
  }

  Future<String?> loadPaomaRotation(String sessionId) =>
      getKv('paoma_rotation:$sessionId');

  /// 持久化麻雀／跑馬仔場邊候補玩家名單（重入牌局保留）。
  Future<void> saveTableBench(String sessionId, String? encoded) async {
    await setKv('table_bench:$sessionId', encoded);
  }

  Future<String?> loadTableBench(String sessionId) =>
      getKv('table_bench:$sessionId');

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

  /// 確保登入帳號喺本機有對應嘅「我」玩家並已連結（新機／換帳號 wipeAll 後用）。
  Future<String> ensureMePlayer({
    required String accountId,
    required String displayName,
  }) async {
    var meId = await playerForAccount(accountId);
    meId ??= await mePlayerId();
    if (meId == null) {
      meId = newId();
      await upsertPlayer(
        Player(id: meId, name: displayName.trim().isEmpty ? '你' : displayName),
      );
    }
    await setMePlayerId(meId);
    await linkAccount(meId, accountId);
    return meId;
  }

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

  /// 讀圈子預設玩法（跟分類一齊上雲）；冇就退回本機上次注碼。
  Future<RuleSet?> defaultRulesFor(String? groupId) async {
    if (groupId != null) {
      final rows = await db.query(
        'groups',
        columns: ['rules_json'],
        where: 'id = ?',
        whereArgs: [groupId],
      );
      if (rows.isNotEmpty) {
        final raw = rows.first['rules_json'] as String?;
        if (raw != null && raw.isNotEmpty) {
          try {
            return RuleSet.fromJson(jsonDecode(raw) as Map<String, dynamic>);
          } on Object {
            // fall through
          }
        }
      }
    }
    return lastRulesFor(groupId);
  }

  /// 設定／清除圈子預設玩法（標 dirty 等同步）。
  Future<void> setGroupDefaultRules(String groupId, RuleSet? rules) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'groups',
      {
        'rules_json': rules == null ? null : jsonEncode(rules.toJson()),
        'updated_at': now,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [groupId],
    );
    if (rules != null) await saveLastRules(groupId, rules);
    notifyChanged();
  }

  // ---------- 自訂快捷玩法 ----------

  Future<List<SavedRulesPreset>> listRulesPresets() async {
    final rows = await db.query(
      'rules_presets',
      where: 'deleted_at IS NULL',
      orderBy: 'updated_at DESC',
    );
    final out = <SavedRulesPreset>[];
    for (final r in rows) {
      try {
        out.add(SavedRulesPreset(
          id: r['id'] as String,
          name: r['name'] as String,
          rules: RuleSet.fromJson(
              jsonDecode(r['rules_json'] as String) as Map<String, dynamic>),
          updatedAt: r['updated_at'] as int,
        ));
      } on Object {
        // skip bad row
      }
    }
    return out;
  }

  Future<SavedRulesPreset> saveRulesPreset({
    String? id,
    required String name,
    required RuleSet rules,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 40) {
      throw ArgumentError('名稱要 1–40 字');
    }
    final pid = id ?? newId();
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert(
      'rules_presets',
      {
        'id': pid,
        'name': trimmed,
        'rules_json': jsonEncode(rules.toJson()),
        'updated_at': now,
        'deleted_at': null,
        'dirty': 1,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    notifyChanged();
    return SavedRulesPreset(
        id: pid, name: trimmed, rules: rules, updatedAt: now);
  }

  Future<void> deleteRulesPreset(String id) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'rules_presets',
      {'deleted_at': now, 'updated_at': now, 'dirty': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
    await db.insert(
      'rules_preset_tombstones',
      {'preset_id': id, 'deleted_at': now},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    notifyChanged();
  }

  Future<List<Map<String, Object?>>> dirtyRulesPresets() => db.query(
        'rules_presets',
        where: 'dirty = 1',
      );

  Future<List<String>> rulesPresetTombstones() async {
    final rows = await db.query('rules_preset_tombstones');
    return [for (final r in rows) r['preset_id'] as String];
  }

  Future<void> clearRulesPresetTombstone(String id) async {
    await db.delete('rules_preset_tombstones',
        where: 'preset_id = ?', whereArgs: [id]);
  }

  Future<void> markRulesPresetSynced(String id, {int? updatedAt}) async {
    await db.update(
      'rules_presets',
      {
        'dirty': 0,
        'synced_at': DateTime.now().millisecondsSinceEpoch,
        if (updatedAt != null) 'updated_at': updatedAt,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> applyRemoteRulesPreset({
    required String id,
    required String name,
    required String rulesJson,
    required int updatedAt,
    int? deletedAt,
  }) async {
    if (deletedAt != null) {
      await db.delete('rules_presets', where: 'id = ?', whereArgs: [id]);
      await clearRulesPresetTombstone(id);
      notifyChanged();
      return;
    }
    final local =
        await db.query('rules_presets', where: 'id = ?', whereArgs: [id]);
    if (local.isNotEmpty) {
      final dirty = (local.first['dirty'] as int?) == 1;
      final localUpdated = (local.first['updated_at'] as int?) ?? 0;
      if (dirty && localUpdated > updatedAt) return;
    }
    await db.insert(
      'rules_presets',
      {
        'id': id,
        'name': name,
        'rules_json': rulesJson,
        'updated_at': updatedAt,
        'deleted_at': null,
        'dirty': 0,
        'synced_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    notifyChanged();
  }

  static String joinCodeKey(String sessionId) => 'join_code_$sessionId';

  Future<String?> joinCodeOf(String sessionId) => getKv(joinCodeKey(sessionId));

  Future<void> saveJoinCode(String sessionId, String? code) async {
    if (code == null || code.isEmpty) {
      await db
          .delete('kv', where: 'key = ?', whereArgs: [joinCodeKey(sessionId)]);
    } else {
      await setKv(joinCodeKey(sessionId), code);
    }
  }

  Future<void> linkAccount(
    String playerId,
    String? accountId, {
    bool markSessionsPending = true,
    bool mergeExisting = true,
    String? displayName,
  }) async {
    final prev = await accountOf(playerId);
    if (accountId != null) {
      final existing = await playerForAccount(accountId);
      if (mergeExisting && existing != null && existing != playerId) {
        if (!await _playersShareAnySession(playerId, existing)) {
          await _mergePlayerInto(
            fromId: playerId,
            intoId: existing,
            markSessionsPending: markSessionsPending,
            displayName: displayName,
          );
          return;
        }
      }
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
    // 剛將本機玩家連結到帳號：將佢有份嘅舊牌局同自己擁有嘅圈子標為待同步，
    // 等伺服器補齊 userId，對方帳號就會收到未註冊前嘅紀錄。
    if (markSessionsPending && accountId != null && prev != accountId) {
      final sessionRows = await db.rawQuery(
        'SELECT DISTINCT session_id FROM ('
        'SELECT session_id FROM seats WHERE player_id = ?1 '
        'UNION SELECT session_id FROM seat_swaps WHERE in_id = ?1 OR out_id = ?1'
        ')',
        [playerId],
      );
      for (final r in sessionRows) {
        await _markPending(r['session_id'] as String);
      }
      final groupRows = await db.rawQuery(
        'SELECT m.group_id FROM group_members m '
        'INNER JOIN groups g ON g.id = m.group_id '
        'WHERE m.player_id = ? AND IFNULL(g.i_am_owner, 1) = 1',
        [playerId],
      );
      for (final r in groupRows) {
        await _touchGroup(r['group_id'] as String);
      }
    }
  }

  Future<bool> _playersShareAnySession(String a, String b) async {
    final rows = await db.rawQuery(
      'SELECT session_id FROM ('
      'SELECT session_id FROM seats WHERE player_id = ?1 '
      'UNION SELECT session_id FROM seat_swaps WHERE in_id = ?1 OR out_id = ?1'
      ') INTERSECT '
      'SELECT session_id FROM ('
      'SELECT session_id FROM seats WHERE player_id = ?2 '
      'UNION SELECT session_id FROM seat_swaps WHERE in_id = ?2 OR out_id = ?2'
      ') LIMIT 1',
      [a, b],
    );
    return rows.isNotEmpty;
  }

  /// 將未連結本機玩家 [fromId] 嘅所有牌局、對帳、圈子紀錄合併去已連結玩家 [intoId]，
  /// 避免同一個好友出現兩個同名本機玩家、對帳重複行同戰績漏計。
  Future<void> _mergePlayerInto({
    required String fromId,
    required String intoId,
    required bool markSessionsPending,
    String? displayName,
  }) async {
    if (fromId == intoId) return;
    final affectedSessions = [
      for (final r in await db.rawQuery(
        'SELECT DISTINCT session_id FROM ('
        'SELECT session_id FROM seats WHERE player_id = ?1 '
        'UNION SELECT session_id FROM seat_swaps WHERE in_id = ?1 OR out_id = ?1'
        ')',
        [fromId],
      ))
        r['session_id'] as String,
    ];
    final affectedOwnedGroups = [
      for (final r in await db.rawQuery(
        'SELECT m.group_id FROM group_members m '
        'INNER JOIN groups g ON g.id = m.group_id '
        'WHERE m.player_id = ? AND IFNULL(g.i_am_owner, 1) = 1',
        [fromId],
      ))
        r['group_id'] as String,
    ];

    await db.transaction((txn) async {
      await txn.update(
        'seats',
        {'player_id': intoId},
        where: 'player_id = ?',
        whereArgs: [fromId],
      );
      await txn.update(
        'seat_swaps',
        {'in_id': intoId},
        where: 'in_id = ?',
        whereArgs: [fromId],
      );
      await txn.update(
        'seat_swaps',
        {'out_id': intoId},
        where: 'out_id = ?',
        whereArgs: [fromId],
      );
      await txn.update(
        'hands',
        {'discarder_id': intoId},
        where: 'discarder_id = ?',
        whereArgs: [fromId],
      );
      await txn.update(
        'hands',
        {'bao_player_id': intoId},
        where: 'bao_player_id = ?',
        whereArgs: [fromId],
      );
      final handRows = await txn.query(
        'hands',
        columns: ['id', 'winner_ids'],
        where: 'winner_ids LIKE ?',
        whereArgs: ['%$fromId%'],
      );
      for (final h in handRows) {
        try {
          final list = (jsonDecode(h['winner_ids'] as String) as List)
              .map((e) => e == fromId ? intoId : e.toString())
              .toList();
          await txn.update(
            'hands',
            {'winner_ids': jsonEncode(list)},
            where: 'id = ?',
            whereArgs: [h['id']],
          );
        } catch (_) {}
      }
      final deltaRows = await txn.query(
        'hand_deltas',
        where: 'player_id = ?',
        whereArgs: [fromId],
      );
      for (final d in deltaRows) {
        final hid = d['hand_id'] as int;
        final existingDelta = await txn.query(
          'hand_deltas',
          where: 'hand_id = ? AND player_id = ?',
          whereArgs: [hid, intoId],
        );
        if (existingDelta.isEmpty) {
          await txn.update(
            'hand_deltas',
            {'player_id': intoId},
            where: 'hand_id = ? AND player_id = ?',
            whereArgs: [hid, fromId],
          );
        } else {
          final e = existingDelta.first;
          await txn.update(
            'hand_deltas',
            {
              'amount': (e['amount'] as int) + (d['amount'] as int),
              'hu': (e['hu'] as int) + (d['hu'] as int),
              'chong': (e['chong'] as int) + (d['chong'] as int),
              'zimo': (e['zimo'] as int) + (d['zimo'] as int),
            },
            where: 'hand_id = ? AND player_id = ?',
            whereArgs: [hid, intoId],
          );
          await txn.delete(
            'hand_deltas',
            where: 'hand_id = ? AND player_id = ?',
            whereArgs: [hid, fromId],
          );
        }
      }
      await txn.update(
        'extra_events',
        {'actor_id': intoId},
        where: 'actor_id = ?',
        whereArgs: [fromId],
      );
      await txn.update(
        'extra_events',
        {'from_id': intoId},
        where: 'from_id = ?',
        whereArgs: [fromId],
      );
      final extraRows = await txn.query(
        'extra_events',
        columns: ['id', 'deltas_json'],
        where: 'deltas_json LIKE ?',
        whereArgs: ['%$fromId%'],
      );
      for (final r in extraRows) {
        try {
          final list = (jsonDecode(r['deltas_json'] as String) as List)
              .map((item) {
                if (item is Map && item['playerId'] == fromId) {
                  return {...Map<String, dynamic>.from(item), 'playerId': intoId};
                }
                return item;
              })
              .toList();
          await txn.update(
            'extra_events',
            {'deltas_json': jsonEncode(list)},
            where: 'id = ?',
            whereArgs: [r['id']],
          );
        } catch (_) {}
      }
      await txn.update(
        'transfers',
        {'from_id': intoId},
        where: 'from_id = ?',
        whereArgs: [fromId],
      );
      await txn.update(
        'transfers',
        {'to_id': intoId},
        where: 'to_id = ?',
        whereArgs: [fromId],
      );
      final gmRows = await txn.query(
        'group_members',
        columns: ['group_id'],
        where: 'player_id = ?',
        whereArgs: [fromId],
      );
      for (final gm in gmRows) {
        await txn.insert(
          'group_members',
          {'group_id': gm['group_id'], 'player_id': intoId},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await txn.delete(
        'group_members',
        where: 'player_id = ?',
        whereArgs: [fromId],
      );
      final dayRows = await txn.query(
        'day_sessions',
        columns: ['id', 'players_json'],
        where: 'players_json LIKE ?',
        whereArgs: ['%$fromId%'],
      );
      for (final dr in dayRows) {
        try {
          final decoded = jsonDecode(dr['players_json'] as String);
          if (decoded is List) {
            final seen = <String>{};
            final next = <Object?>[];
            for (final item in decoded) {
              if (item is Map && item['id'] == fromId) {
                if (seen.add(intoId)) {
                  next.add({...Map<String, dynamic>.from(item), 'id': intoId});
                }
              } else if (item is Map && item['id'] is String) {
                if (seen.add(item['id'] as String)) next.add(item);
              } else {
                next.add(item);
              }
            }
            await txn.update(
              'day_sessions',
              {'players_json': jsonEncode(next)},
              where: 'id = ?',
              whereArgs: [dr['id']],
            );
          }
        } catch (_) {}
      }
      await txn.update(
        'poker_action_outbox',
        {'player_id': intoId},
        where: 'player_id = ?',
        whereArgs: [fromId],
      );

      // 同步替換 kv 入面德州枱狀態（poker_state:<sid>）同跑馬仔輪換狀態嘅玩家 id，
      // 避免已結算德州局連結／合併好友後 payload.game.poker 仲殘留舊 local id。
      for (final sid in affectedSessions) {
        for (final key in ['poker_state:$sid', 'paoma_rotation:$sid']) {
          final kvRows = await txn.query(
            'kv',
            columns: ['value'],
            where: 'key = ?',
            whereArgs: [key],
          );
          if (kvRows.isEmpty) continue;
          final raw = kvRows.first['value'] as String?;
          if (raw == null || !raw.contains(fromId)) continue;
          try {
            final decoded = jsonDecode(raw);
            final remapped = _remapJsonPlayerId(decoded, fromId, intoId);
            await txn.update(
              'kv',
              {'value': jsonEncode(remapped)},
              where: 'key = ?',
              whereArgs: [key],
            );
          } catch (_) {}
        }
      }

      // 合併 pair_balances
      final pbRows = await txn.query(
        'pair_balances',
        where: 'player_a = ? OR player_b = ?',
        whereArgs: [fromId, fromId],
      );
      for (final r in pbRows) {
        final a = r['player_a'] as String;
        final b = r['player_b'] as String;
        final gid = r['group_id'] as String;
        await txn.delete(
          'pair_balances',
          where: 'player_a = ? AND player_b = ? AND group_id = ?',
          whereArgs: [a, b, gid],
        );
        final other = a == fromId ? b : a;
        if (other == intoId) continue;
        final netStored = (r['net_amount'] as num).toDouble();
        final netFromInto = a == fromId ? netStored : -netStored;
        final na = intoId.compareTo(other) < 0 ? intoId : other;
        final nb = intoId.compareTo(other) < 0 ? other : intoId;
        final signed = na == intoId ? netFromInto : -netFromInto;
        final existingPb = await txn.query(
          'pair_balances',
          where: 'player_a = ? AND player_b = ? AND group_id = ?',
          whereArgs: [na, nb, gid],
        );
        final now = DateTime.now().millisecondsSinceEpoch;
        if (existingPb.isEmpty) {
          await txn.insert('pair_balances', {
            'player_a': na,
            'player_b': nb,
            'group_id': gid,
            'net_amount': signed,
            'games_count': r['games_count'],
            'hu_count': r['hu_count'],
            'chong_count': r['chong_count'],
            'zimo_count': r['zimo_count'],
            'updated_at': now,
          });
        } else {
          final e = existingPb.first;
          await txn.update(
            'pair_balances',
            {
              'net_amount': (e['net_amount'] as num).toDouble() + signed,
              'games_count':
                  (e['games_count'] as int) + (r['games_count'] as int),
              'hu_count': (e['hu_count'] as int) + (r['hu_count'] as int),
              'chong_count':
                  (e['chong_count'] as int) + (r['chong_count'] as int),
              'zimo_count': (e['zimo_count'] as int) + (r['zimo_count'] as int),
              'updated_at': now,
            },
            where: 'player_a = ? AND player_b = ? AND group_id = ?',
            whereArgs: [na, nb, gid],
          );
        }
      }

      // 合併 pair_game_balances
      final pgbRows = await txn.query(
        'pair_game_balances',
        where: 'player_a = ? OR player_b = ?',
        whereArgs: [fromId, fromId],
      );
      for (final r in pgbRows) {
        final a = r['player_a'] as String;
        final b = r['player_b'] as String;
        final gid = r['group_id'] as String;
        final gtype = r['game_type'] as String;
        await txn.delete(
          'pair_game_balances',
          where:
              'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
          whereArgs: [a, b, gid, gtype],
        );
        final other = a == fromId ? b : a;
        if (other == intoId) continue;
        final netStored = (r['net_amount'] as num).toDouble();
        final netFromInto = a == fromId ? netStored : -netStored;
        final na = intoId.compareTo(other) <= 0 ? intoId : other;
        final nb = intoId.compareTo(other) <= 0 ? other : intoId;
        final signed = na == intoId ? netFromInto : -netFromInto;
        final existingPgb = await txn.query(
          'pair_game_balances',
          where:
              'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
          whereArgs: [na, nb, gid, gtype],
        );
        final now = DateTime.now().millisecondsSinceEpoch;
        if (existingPgb.isEmpty) {
          await txn.insert('pair_game_balances', {
            'player_a': na,
            'player_b': nb,
            'group_id': gid,
            'game_type': gtype,
            'net_amount': signed,
            'games_count': r['games_count'],
            'updated_at': now,
          });
        } else {
          final e = existingPgb.first;
          await txn.update(
            'pair_game_balances',
            {
              'net_amount': (e['net_amount'] as num).toDouble() + signed,
              'games_count':
                  (e['games_count'] as int) + (r['games_count'] as int),
              'updated_at': now,
            },
            where:
                'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
            whereArgs: [na, nb, gid, gtype],
          );
        }
      }

      // 保留頭像（如果 intoId 未有頭像）並刪除多餘嘅 fromId 玩家列
      final fromP = await txn.query(
        'players',
        columns: ['avatar'],
        where: 'id = ?',
        whereArgs: [fromId],
      );
      final intoP = await txn.query(
        'players',
        columns: ['avatar'],
        where: 'id = ?',
        whereArgs: [intoId],
      );
      if (fromP.isNotEmpty &&
          intoP.isNotEmpty &&
          intoP.first['avatar'] == null &&
          fromP.first['avatar'] != null) {
        await txn.update(
          'players',
          {'avatar': fromP.first['avatar']},
          where: 'id = ?',
          whereArgs: [intoId],
        );
      }
      final trimmedName = displayName?.trim();
      if (trimmedName != null && trimmedName.isNotEmpty) {
        await txn.update(
          'players',
          {'name': trimmedName},
          where: 'id = ?',
          whereArgs: [intoId],
        );
      }
      await txn.delete('players', where: 'id = ?', whereArgs: [fromId]);
      final meKv = await txn.query(
        'kv',
        where: 'key = ? AND value = ?',
        whereArgs: ['me_player_id', fromId],
      );
      if (meKv.isNotEmpty) {
        await txn.update(
          'kv',
          {'value': intoId},
          where: 'key = ?',
          whereArgs: ['me_player_id'],
        );
      }
    });

    if (markSessionsPending) {
      for (final sid in affectedSessions) {
        await _markPending(sid);
      }
      for (final gid in affectedOwnedGroups) {
        await _touchGroup(gid);
      }
    }
    notifyChanged();
  }

  Object? _remapJsonPlayerId(Object? v, String fromId, String intoId) {
    if (v is String) return v == fromId ? intoId : v;
    if (v is List) {
      return [for (final x in v) _remapJsonPlayerId(x, fromId, intoId)];
    }
    if (v is Map) {
      final out = <String, dynamic>{};
      for (final e in v.entries) {
        final rawKey = e.key.toString();
        final nextKey = rawKey == fromId ? intoId : rawKey;
        final nextVal = _remapJsonPlayerId(e.value, fromId, intoId);
        if (out.containsKey(nextKey) && out[nextKey] is num && nextVal is num) {
          out[nextKey] = (out[nextKey] as num) + nextVal;
        } else {
          out[nextKey] = nextVal;
        }
      }
      return out;
    }
    return v;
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
SELECT s.session_id, s.seat_index, s.player_id, p.name FROM seats s
INNER JOIN players p ON p.id = s.player_id
INNER JOIN sessions x ON x.id = s.session_id
WHERE x.status IN ($marks)
ORDER BY s.session_id, s.seat_index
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

    // 開枱座位（東＝0）＋逐鋪贏家 → 連莊統計；順便計鋪數。
    final seatsBySession = <String, List<String>>{};
    for (final r in seatRows) {
      final sid = r['session_id'] as String;
      final idx = r['seat_index'] as int;
      final list = seatsBySession.putIfAbsent(sid, () => ['', '', '', '']);
      if (idx >= 0 && idx < 4) list[idx] = r['player_id'] as String;
    }
    final handRows = await db.rawQuery(
      '''
SELECT h.session_id, h.hand_index, h.winner_ids FROM hands h
INNER JOIN sessions x ON x.id = h.session_id
WHERE x.status IN ($marks)
ORDER BY h.session_id, h.hand_index
''',
      statuses,
    );
    final handsBySession = <String, List<List<String>>>{};
    final handCountBySession = <String, int>{};
    for (final r in handRows) {
      final sid = r['session_id'] as String;
      handCountBySession[sid] = (handCountBySession[sid] ?? 0) + 1;
      List<String> winners = const [];
      try {
        final raw = jsonDecode(r['winner_ids'] as String);
        if (raw is List) {
          winners = [for (final w in raw) w.toString()];
        }
      } catch (_) {}
      handsBySession.putIfAbsent(sid, () => []).add(winners);
    }
    for (final e in handsBySession.entries) {
      final seats = seatsBySession[e.key];
      if (seats == null || seats.any((id) => id.isEmpty)) continue;
      final swapRecs = swapsBySession[e.key] ?? const <SwapRecord>[];
      final rebuilt = reconstructDealerStats(
        seatIds: seats,
        hands: e.value,
        swaps: [
          for (final w in swapRecs)
            (
              afterHand: w.afterHand,
              seat: w.seat,
              outId: w.outId,
              inId: w.inId,
            ),
        ],
      );
      final m = counts.putIfAbsent(e.key, () => {});
      final ids = <String>{
        ...rebuilt.dealerHands.keys,
        ...rebuilt.dealerWins.keys,
        ...m.keys,
      };
      for (final pid in ids) {
        final prev = m[pid] ?? const PlayerCounts();
        m[pid] = PlayerCounts(
          hu: prev.hu,
          zimo: prev.zimo,
          chong: prev.chong,
          dealerHands: rebuilt.dealerHands[pid] ?? 0,
          dealerWins: rebuilt.dealerWins[pid] ?? 0,
        );
      }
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
          groupId: s['group_id'] as String?,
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
          handCount: handCountBySession[s['id'] as String] ?? 0,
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
    final counts = await groupMemberIds();
    return [
      for (final r in rows)
        SavedGroup(
          id: r['id'] as String,
          name: r['name'] as String,
          iconVersion: r['icon_version'] as int?,
          updatedAt:
              (r['updated_at'] as int?) ?? (r['created_at'] as int? ?? 0),
          hasIcon: r['icon'] != null || r['icon_version'] != null,
          rulesJson: r['rules_json'] as String?,
          ownerId: r['owner_id'] as String?,
          iAmOwner: (r['i_am_owner'] as int?) != 0,
          memberCount: counts[r['id'] as String]?.length ?? 0,
        ),
    ];
  }

  Future<Uint8List?> groupIconOf(String groupId) async {
    final rows = await db.query(
      'groups',
      columns: ['icon'],
      where: 'id = ?',
      whereArgs: [groupId],
    );
    if (rows.isEmpty) return null;
    // Web sqflite 常回 List<int> 而非 Uint8List——同 avatar 用 _blob。
    return _blob(rows.first['icon']);
  }

  Future<Map<String, Uint8List>> groupIconsFor(Iterable<String> ids) async {
    final out = <String, Uint8List>{};
    for (final id in ids) {
      final b = await groupIconOf(id);
      if (b != null) out[id] = b;
    }
    return out;
  }

  /// 開分類：若已有同名分類（不分大小寫）就直接重用，避免產生重複圈子；
  /// 新建時建立者（本機「我」）自動入成員。
  Future<SavedGroup> createGroup(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('圈子名稱唔可以空白');
    }
    final existing = await allGroups();
    final key = trimmed.toLowerCase();
    for (final g in existing) {
      if (g.name.trim().toLowerCase() == key) {
        return g;
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final group = SavedGroup(id: newId(), name: trimmed, updatedAt: now);
    await db.insert('groups', {
      'id': group.id,
      'name': group.name,
      'created_at': now,
      'updated_at': now,
      'dirty': 1,
      'icon_pending': 0,
      'i_am_owner': 1,
    });
    var me = await mePlayerId();
    if (me == null) {
      me = newId();
      await upsertPlayer(Player(id: me, name: '你'));
      await setMePlayerId(me);
    }
    await addMember(group.id, me);
    notifyChanged();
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
    await _touchGroup(groupId);
  }

  Future<void> removeMember(String groupId, String playerId) async {
    await db.delete(
      'group_members',
      where: 'group_id = ? AND player_id = ?',
      whereArgs: [groupId, playerId],
    );
    await _touchGroup(groupId);
  }

  Future<void> renameGroup(String groupId, String name) async {
    await db.update(
      'groups',
      {
        'name': name,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'dirty': 1,
      },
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
    notifyChanged();
  }

  /// 設定／清除圈子圖示（本機）；標記待上傳。
  Future<void> setGroupIcon(String groupId, Uint8List? bytes) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'groups',
      {
        'icon': bytes,
        'icon_version': bytes == null ? null : now,
        'updated_at': now,
        'dirty': 1,
        'icon_pending': 1,
      },
      where: 'id = ?',
      whereArgs: [groupId],
    );
    notifyChanged();
  }

  /// 刪除分類／圈子：只刪分類同成員關係。舊牌局同對帳保留
  /// （顯示做「已刪除圈子」）。會留 tombstone 方便通知伺服器。
  Future<void> deleteGroup(String groupId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.delete(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
      await txn.delete('groups', where: 'id = ?', whereArgs: [groupId]);
      await txn.insert(
        'group_tombstones',
        {'group_id': groupId, 'deleted_at': now},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    notifyChanged();
  }

  /// 將本機／匯入圈子 [fromGroupId] 遷移並合併至現有圈子 [intoGroupId]：
  /// - 所有牌局（sessions）與全日局（day_sessions）改掛 [intoGroupId] 並標記待同步
  /// - 成員（group_members）併入 [intoGroupId]
  /// - 對帳（pair_balances、pair_game_balances）累加併入 [intoGroupId]
  /// - 刪除原圈子 [fromGroupId]（留 tombstone 通知伺服器清理）
  /// 回傳遷移嘅牌局場數。
  Future<int> mergeGroupInto({
    required String fromGroupId,
    required String intoGroupId,
  }) async {
    if (fromGroupId == intoGroupId) return 0;
    final targetRows = await db.query(
      'groups',
      columns: ['id', 'i_am_owner'],
      where: 'id = ?',
      whereArgs: [intoGroupId],
      limit: 1,
    );
    if (targetRows.isEmpty) {
      throw ArgumentError('目標圈子唔存在');
    }
    final targetOwned = (targetRows.first['i_am_owner'] as int?) != 0;

    final movedSessionRows = await db.query(
      'sessions',
      columns: ['id'],
      where: 'group_id = ?',
      whereArgs: [fromGroupId],
    );
    final movedSessionIds = [
      for (final r in movedSessionRows) r['id'] as String,
    ];
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((txn) async {
      // 1. 牌局與全日局改掛目標圈子
      await txn.update(
        'sessions',
        {'group_id': intoGroupId},
        where: 'group_id = ?',
        whereArgs: [fromGroupId],
      );
      await txn.update(
        'day_sessions',
        {'group_id': intoGroupId},
        where: 'group_id = ?',
        whereArgs: [fromGroupId],
      );

      // 2. 成員併入目標圈子
      final memberRows = await txn.query(
        'group_members',
        columns: ['player_id'],
        where: 'group_id = ?',
        whereArgs: [fromGroupId],
      );
      for (final m in memberRows) {
        await txn.insert(
          'group_members',
          {'group_id': intoGroupId, 'player_id': m['player_id']},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await txn.delete(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [fromGroupId],
      );

      // 3. 合併 pair_balances
      final pbRows = await txn.query(
        'pair_balances',
        where: 'group_id = ?',
        whereArgs: [fromGroupId],
      );
      for (final r in pbRows) {
        final a = r['player_a'] as String;
        final b = r['player_b'] as String;
        await txn.delete(
          'pair_balances',
          where: 'player_a = ? AND player_b = ? AND group_id = ?',
          whereArgs: [a, b, fromGroupId],
        );
        final existing = await txn.query(
          'pair_balances',
          where: 'player_a = ? AND player_b = ? AND group_id = ?',
          whereArgs: [a, b, intoGroupId],
        );
        if (existing.isEmpty) {
          await txn.insert('pair_balances', {
            'player_a': a,
            'player_b': b,
            'group_id': intoGroupId,
            'net_amount': r['net_amount'],
            'games_count': r['games_count'],
            'hu_count': r['hu_count'],
            'chong_count': r['chong_count'],
            'zimo_count': r['zimo_count'],
            'updated_at': now,
          });
        } else {
          final e = existing.first;
          await txn.update(
            'pair_balances',
            {
              'net_amount': (e['net_amount'] as num).toDouble() +
                  (r['net_amount'] as num).toDouble(),
              'games_count':
                  (e['games_count'] as int) + (r['games_count'] as int),
              'hu_count': (e['hu_count'] as int) + (r['hu_count'] as int),
              'chong_count':
                  (e['chong_count'] as int) + (r['chong_count'] as int),
              'zimo_count': (e['zimo_count'] as int) + (r['zimo_count'] as int),
              'updated_at': now,
            },
            where: 'player_a = ? AND player_b = ? AND group_id = ?',
            whereArgs: [a, b, intoGroupId],
          );
        }
      }

      // 4. 合併 pair_game_balances
      final pgbRows = await txn.query(
        'pair_game_balances',
        where: 'group_id = ?',
        whereArgs: [fromGroupId],
      );
      for (final r in pgbRows) {
        final a = r['player_a'] as String;
        final b = r['player_b'] as String;
        final gtype = r['game_type'] as String;
        await txn.delete(
          'pair_game_balances',
          where:
              'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
          whereArgs: [a, b, fromGroupId, gtype],
        );
        final existing = await txn.query(
          'pair_game_balances',
          where:
              'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
          whereArgs: [a, b, intoGroupId, gtype],
        );
        if (existing.isEmpty) {
          await txn.insert('pair_game_balances', {
            'player_a': a,
            'player_b': b,
            'group_id': intoGroupId,
            'game_type': gtype,
            'net_amount': r['net_amount'],
            'games_count': r['games_count'],
            'updated_at': now,
          });
        } else {
          final e = existing.first;
          await txn.update(
            'pair_game_balances',
            {
              'net_amount': (e['net_amount'] as num).toDouble() +
                  (r['net_amount'] as num).toDouble(),
              'games_count':
                  (e['games_count'] as int) + (r['games_count'] as int),
              'updated_at': now,
            },
            where:
                'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
            whereArgs: [a, b, intoGroupId, gtype],
          );
        }
      }

      // 5. 刪除原圈子並寫入 tombstone
      await txn.delete('groups', where: 'id = ?', whereArgs: [fromGroupId]);
      await txn.insert(
        'group_tombstones',
        {'group_id': fromGroupId, 'deleted_at': now},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });

    if (targetOwned) {
      await _touchGroup(intoGroupId);
    }
    for (final sid in movedSessionIds) {
      await _markPending(sid);
    }
    notifyChanged();
    return movedSessionIds.length;
  }

  /// 自動合併同名重複圈子（忽略前後空白與大小寫）：
  /// 保留優先序：已同步雲端（synced_at != null）> 場數較多 > 成員較多 > 建立較早。
  /// 回傳被合併移除嘅重複圈子數量。
  Future<int> deduplicateGroupsByName() async {
    final rows = await db.query(
      'groups',
      columns: ['id', 'name', 'synced_at', 'created_at', 'i_am_owner'],
      orderBy: 'created_at ASC',
    );
    if (rows.length < 2) return 0;

    final buckets = <String, List<Map<String, Object?>>>{};
    for (final r in rows) {
      final key = (r['name'] as String? ?? '').trim().toLowerCase();
      if (key.isEmpty) continue;
      buckets.putIfAbsent(key, () => []).add(r);
    }
    final duplicateBuckets = [
      for (final b in buckets.values)
        if (b.length > 1) b,
    ];
    if (duplicateBuckets.isEmpty) return 0;

    final sessionCounts = <String, int>{};
    for (final r in await db.rawQuery(
      'SELECT group_id, COUNT(*) AS n FROM sessions '
      'WHERE group_id IS NOT NULL GROUP BY group_id',
    )) {
      sessionCounts[r['group_id'] as String] = (r['n'] as num).toInt();
    }
    final memberCounts = <String, int>{};
    for (final r in await db.rawQuery(
      'SELECT group_id, COUNT(*) AS n FROM group_members GROUP BY group_id',
    )) {
      memberCounts[r['group_id'] as String] = (r['n'] as num).toInt();
    }

    var mergedCount = 0;
    for (final bucket in duplicateBuckets) {
      final sorted = [...bucket]..sort((a, b) {
          final aSynced = a['synced_at'] != null ? 1 : 0;
          final bSynced = b['synced_at'] != null ? 1 : 0;
          if (aSynced != bSynced) return bSynced.compareTo(aSynced);
          final aSessions = sessionCounts[a['id'] as String] ?? 0;
          final bSessions = sessionCounts[b['id'] as String] ?? 0;
          if (aSessions != bSessions) return bSessions.compareTo(aSessions);
          final aMembers = memberCounts[a['id'] as String] ?? 0;
          final bMembers = memberCounts[b['id'] as String] ?? 0;
          if (aMembers != bMembers) return bMembers.compareTo(aMembers);
          final aCreated = (a['created_at'] as int?) ?? 0;
          final bCreated = (b['created_at'] as int?) ?? 0;
          return aCreated.compareTo(bCreated);
        });
      final canonicalId = sorted.first['id'] as String;
      for (var i = 1; i < sorted.length; i++) {
        final dupId = sorted[i]['id'] as String;
        await mergeGroupInto(fromGroupId: dupId, intoGroupId: canonicalId);
        mergedCount += 1;
      }
    }
    return mergedCount;
  }

  Future<List<String>> groupTombstones() async {
    final rows = await db.query('group_tombstones');
    return [for (final r in rows) r['group_id'] as String];
  }

  Future<void> clearGroupTombstone(String groupId) async {
    await db.delete(
      'group_tombstones',
      where: 'group_id = ?',
      whereArgs: [groupId],
    );
  }

  Future<void> _touchGroup(String groupId) async {
    await db.update(
      'groups',
      {
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [groupId],
    );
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

  /// 分類 id → 成員本機玩家 id。
  Future<void> setGroupOwnershipFlags(
    String groupId, {
    String? ownerId,
    required bool iAmOwner,
  }) async {
    await db.update(
      'groups',
      {
        'i_am_owner': iAmOwner ? 1 : 0,
        if (ownerId != null) 'owner_id': ownerId,
      },
      where: 'id = ?',
      whereArgs: [groupId],
    );
  }

  /// 只改成員表（唔清 dirty／icon_pending），畀 guild 名單補齊用。
  Future<void> replaceGroupMembers(
    String groupId,
    Set<String> memberPlayerIds,
  ) async {
    await db.transaction((txn) async {
      await txn.delete(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
      for (final pid in memberPlayerIds) {
        await txn.insert(
          'group_members',
          {'group_id': groupId, 'player_id': pid},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
    notifyChanged();
  }

  Future<Map<String, Set<String>>> groupMemberIds() async {
    final rows = await db.query('group_members');
    final out = <String, Set<String>>{};
    for (final r in rows) {
      out
          .putIfAbsent(r['group_id'] as String, () => {})
          .add(r['player_id'] as String);
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> dirtyGroups() async {
    return db.query('groups', where: 'dirty = 1 AND IFNULL(i_am_owner, 1) = 1');
  }

  /// 本機有未上傳改動嘅圈子 id（含非擁有者機唔應 push 嘅 dirty 標記）。
  Future<Set<String>> dirtyGroupIds() async {
    final rows = await db.query(
      'groups',
      columns: ['id'],
      where: 'dirty = 1',
    );
    return {for (final r in rows) r['id'] as String};
  }

  Future<void> markGroupSynced(
    String groupId, {
    int? iconVersion,
    bool clearIconPending = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'groups',
      {
        'dirty': 0,
        'synced_at': now,
        if (iconVersion != null) 'icon_version': iconVersion,
        if (clearIconPending) 'icon_pending': 0,
      },
      where: 'id = ?',
      whereArgs: [groupId],
    );
  }

  /// 由伺服器寫入／更新本機分類（唔標 dirty）。
  Future<void> upsertSyncedGroup({
    required String id,
    required String name,
    required int updatedAt,
    int? iconVersion,
    Uint8List? icon,
    String? rulesJson,
    required Set<String> memberPlayerIds,
    String? ownerId,
    bool iAmOwner = true,
  }) async {
    final existing = await db.query(
      'groups',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (existing.isNotEmpty) {
      final dirty = (existing.first['dirty'] as int?) == 1;
      final localUpdated = (existing.first['updated_at'] as int?) ?? 0;
      if (dirty && localUpdated > updatedAt) return; // 本機較新，等 push
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final prevIcon = existing.isEmpty ? null : existing.first['icon'];
    final keepIcon = icon ?? _blob(prevIcon);
    final keepIconVer = iconVersion ??
        (existing.isEmpty ? null : existing.first['icon_version'] as int?);
    final createdAt = existing.isEmpty
        ? updatedAt
        : (existing.first['created_at'] as int? ?? updatedAt);
    await db.transaction((txn) async {
      await txn.insert(
        'groups',
        {
          'id': id,
          'name': name,
          'created_at': createdAt,
          'updated_at': updatedAt,
          'icon': keepIcon,
          'icon_version': keepIconVer,
          'rules_json': rulesJson ??
              (existing.isEmpty ? null : existing.first['rules_json']),
          'synced_at': now,
          'dirty': 0,
          'icon_pending': 0,
          'owner_id': ownerId,
          'i_am_owner': iAmOwner ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [id],
      );
      for (final pid in memberPlayerIds) {
        await txn.insert(
          'group_members',
          {'group_id': id, 'player_id': pid},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
    notifyChanged();
  }

  /// 伺服器話刪咗：本機跟刪（唔再 tombstone 上傳）。
  Future<void> applyRemoteGroupDeleted(String groupId) async {
    await db.transaction((txn) async {
      await txn.delete(
        'group_members',
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
      await txn.delete('groups', where: 'id = ?', whereArgs: [groupId]);
      await txn.delete(
        'group_tombstones',
        where: 'group_id = ?',
        whereArgs: [groupId],
      );
    });
    notifyChanged();
  }

  /// 一次過設定某玩家屬於邊幾個分類。
  Future<void> setPlayerGroups(String playerId, Set<String> groupIds) async {
    final before = await db.query(
      'group_members',
      columns: ['group_id'],
      where: 'player_id = ?',
      whereArgs: [playerId],
    );
    final old = {for (final r in before) r['group_id'] as String};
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
    for (final g in {...old, ...groupIds}) {
      await _touchGroup(g);
    }
    notifyChanged();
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
    DateTime? startedAt,
  }) async {
    for (final p in players) {
      await upsertPlayer(p);
      if (groupId != null && !isAutoPlaceholderPlayerName(p.name)) {
        await addMember(groupId, p.id);
      }
    }
    final session = GameSession(
      id: newId(),
      title: title,
      players: players,
      rules: rules,
      groupId: groupId,
      startedAt: startedAt,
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

  /// 德州撲克牌局中途實時加人：補寫玩家與新座位，並標牌局待同步。
  Future<void> addSeat(
    String sessionId,
    int seatIndex,
    Player player, {
    String? groupId,
  }) async {
    await upsertPlayer(player);
    if (groupId != null && !isAutoPlaceholderPlayerName(player.name)) {
      await addMember(groupId, player.id);
    }
    await db.insert(
      'seats',
      {
        'session_id': sessionId,
        'player_id': player.id,
        'seat_index': seatIndex,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _markPending(sessionId);
  }

  /// 直接補錄已結算對局結果（支援清章／跑馬仔／德州撲克，可自訂過往日期），
  /// 寫入零和結算調整並走標準 settleSession，自動匯入對帳、戰績與雲端同步。
  Future<GameSession> createDirectSettledSession({
    required String title,
    required List<Player> players,
    required Map<String, int> nets,
    required GameMode mode,
    required DateTime date,
    String? groupId,
    RuleSet? rulesOverride,
  }) async {
    if (players.length < 2) {
      throw ArgumentError('最少要有 2 位玩家');
    }
    var sum = 0;
    for (final p in players) {
      sum += nets[p.id] ?? 0;
    }
    if (sum != 0) {
      throw ArgumentError('所有玩家盈虧總和必須等於 0（現時差 $sum）');
    }
    final rules = rulesOverride ??
        switch (mode) {
          GameMode.hongKong => RuleSet.hongKongFull,
          GameMode.paoma => RuleSet.paomaDefault,
          GameMode.poker => RuleSet.pokerDefault,
        };
    final session = await createSession(
      title: title.trim().isEmpty ? '直接補錄牌局' : title.trim(),
      players: players,
      rules: rules,
      groupId: groupId,
      startedAt: date,
    );
    final nonZero = {
      for (final p in players)
        if ((nets[p.id] ?? 0) != 0) p.id: nets[p.id]!,
    };
    if (nonZero.isNotEmpty) {
      final extra = session.recordSettleAdjust(nonZero);
      await insertExtra(session.id, extra);
    }
    await settleSession(session, settledAt: date);
    return session;
  }

  /// 改牌局名（本機更新並標待同步，雲端 PUT 會跟住覆寫 title）。
  Future<void> renameSession(String sessionId, String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    await db.update(
      'sessions',
      {'title': trimmed},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    await _markPending(sessionId);
  }

  /// 修改牌局日期（即使已結算仍可只改日期，唔會改動任何分數、鋪數或對帳金額），並標待同步。
  Future<void> updateSessionDate(String sessionId, DateTime date) async {
    final rows = await db.query(
      'sessions',
      columns: ['settled_at'],
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final ms = date.millisecondsSinceEpoch;
    final hasSettled = rows.first['settled_at'] != null;
    await db.update(
      'sessions',
      {
        'started_at': ms,
        if (hasSettled) 'settled_at': ms,
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    await _markPending(sessionId);
  }

  /// G-P1-03：開場後唔准改 Jackpot（或其他 rules_json）。
  /// 若 attempted 改咗 jackpot* → 寫入被拒，回傳 false。
  Future<bool> tryReplaceSessionRules(
      String sessionId, RuleSet attempted) async {
    final rows = await db.query(
      'sessions',
      columns: ['rules_json'],
      where: 'id = ?',
      whereArgs: [sessionId],
    );
    if (rows.isEmpty) return false;
    final prior = RuleSet.fromJson(
      jsonDecode(rows.first['rules_json'] as String) as Map<String, dynamic>,
    );
    if (!prior.sameJackpotLock(attempted)) {
      return false;
    }
    // 連非 Jackpot 規則本輪都鎖（開枱後唔改 rules）
    return false;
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
    final byAccount = {
      for (final e in (await accountLinks()).entries) e.value: e.key,
    };
    final keys =
        {for (final pl in players) pl['key'] as String?}.whereType<String>();
    final idMap = <String, String>{};
    for (final pl in players) {
      final key = pl['key'] as String?;
      final name = (pl['name'] as String?) ?? '玩家';
      if (key == null) continue;
      final uid = pl['userId'] as String?;
      final existingLocal = uid == null ? null : byAccount[uid];
      final targetId = (existingLocal != null &&
              existingLocal != key &&
              !keys.contains(existingLocal))
          ? existingLocal
          : key;
      idMap[key] = targetId;
      await db.insert(
        'players',
        {'id': targetId, 'name': name, 'created_at': now},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      if (uid != null && existingLocal != targetId) {
        await linkAccount(targetId, uid, markSessionsPending: false);
        byAccount[uid] = targetId;
      }
    }
    final groupId = (raw['groupId'] as String?)?.trim();
    await db.insert('sessions', {
      'id': id,
      'title': (title == null || title.isEmpty) ? '牌局' : title,
      'group_id': (groupId == null || groupId.isEmpty) ? null : groupId,
      'status': live ? SessionStatus.playing.name : SessionStatus.settled.name,
      'rules_json': '{}',
      'started_at': startedAt,
      if (settledAt != null) 'settled_at': settledAt,
      'synced_at': now,
    });
    var i = 0;
    for (final pl in players) {
      if (i >= 12) break;
      final key = pl['key'] as String?;
      if (key == null) continue;
      await db.insert('seats', {
        'session_id': id,
        'player_id': idMap[key] ?? key,
        'seat_index': i,
      });
      i++;
    }
    notifyChanged();
  }

  /// 幫之前由雲端同步落嚟、漏咗 group_id 嘅舊場補回圈子 id（唔標待上傳）。
  Future<void> backfillSessionGroupId(String sessionId, String groupId) async {
    final trimmed = groupId.trim();
    if (trimmed.isEmpty) return;
    final updated = await db.update(
      'sessions',
      {'group_id': trimmed},
      where: "id = ? AND (group_id IS NULL OR group_id = '')",
      whereArgs: [sessionId],
    );
    if (updated > 0) notifyChanged();
  }

  Future<void> importSession(
    GameSession s, {
    bool markSynced = false,
    String? groupId,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final p in s.participants) {
      await db.insert(
        'players',
        {'id': p.id, 'name': p.name, 'created_at': now},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    final resolvedGroupId =
        (groupId != null && groupId.trim().isNotEmpty) ? groupId.trim() : s.groupId;
    if (resolvedGroupId != null && resolvedGroupId.isNotEmpty) {
      for (final p in s.participants) {
        if (!isAutoPlaceholderPlayerName(p.name)) {
          await addMember(resolvedGroupId, p.id);
        }
      }
    }
    await db.insert('sessions', {
      'id': s.id,
      'title': s.title,
      'group_id': resolvedGroupId,
      'status': s.status.name,
      'rules_json': jsonEncode(s.rules.toJson()),
      'started_at': s.startedAt.millisecondsSinceEpoch,
      if (s.settledAt != null)
        'settled_at': s.settledAt!.millisecondsSinceEpoch,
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
    if (markSynced) {
      await this.markSynced(s.id);
      notifyChanged();
    } else {
      await _markPending(s.id);
    }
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
      'jackpot_inject': hand.jackpotInject,
      'jackpot_award': hand.jackpotAward,
      'jackpot_pool_after': hand.jackpotPoolAfter,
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

  /// 原地更新已修改嘅鋪數（含 Jackpot 連鎖重算影響嘅後續鋪數）。
  Future<void> replaceHands(String sessionId, List<HandResult> hands) async {
    if (hands.isEmpty) return;
    await db.transaction((txn) async {
      for (final hand in hands) {
        final rows = await txn.query(
          'hands',
          columns: ['id'],
          where: 'session_id = ? AND hand_index = ?',
          whereArgs: [sessionId, hand.index],
          limit: 1,
        );
        final int handId;
        if (rows.isEmpty) {
          handId = await txn.insert('hands', {
            'session_id': sessionId,
            'hand_index': hand.index,
            'type': hand.type.name,
            'winner_ids': jsonEncode(hand.winnerIds),
            'discarder_id': hand.discarderId,
            'faan': hand.faan,
            'bao_player_id': hand.baoPlayerId,
            'note': hand.note,
            'horses': hand.horses,
            'jackpot_inject': hand.jackpotInject,
            'jackpot_award': hand.jackpotAward,
            'jackpot_pool_after': hand.jackpotPoolAfter,
            'created_at': DateTime.now().millisecondsSinceEpoch,
          });
        } else {
          handId = rows.first['id'] as int;
          await txn.update(
            'hands',
            {
              'type': hand.type.name,
              'winner_ids': jsonEncode(hand.winnerIds),
              'discarder_id': hand.discarderId,
              'faan': hand.faan,
              'bao_player_id': hand.baoPlayerId,
              'note': hand.note,
              'horses': hand.horses,
              'jackpot_inject': hand.jackpotInject,
              'jackpot_award': hand.jackpotAward,
              'jackpot_pool_after': hand.jackpotPoolAfter,
            },
            where: 'id = ?',
            whereArgs: [handId],
          );
          await txn.delete(
            'hand_deltas',
            where: 'hand_id = ?',
            whereArgs: [handId],
          );
        }
        for (final d in hand.deltas) {
          await txn.insert('hand_deltas', {
            'hand_id': handId,
            'player_id': d.playerId,
            'amount': d.amount,
            'hu': d.hu,
            'chong': d.chong,
            'zimo': d.zimo,
          });
        }
      }
    });
    await _markPending(sessionId);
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
          jackpotInject: (h['jackpot_inject'] as int?) ?? 0,
          jackpotAward: (h['jackpot_award'] as int?) ?? 0,
          jackpotPoolAfter: (h['jackpot_pool_after'] as int?) ?? 0,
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

  /// 記低一次換人（新玩家會先寫入 players；如牌局屬圈子，同步加入圈子成員）。
  Future<void> insertSwap(String sessionId, SeatSwap swap) async {
    await _markPending(sessionId);
    await upsertPlayer(swap.incoming);
    if (!isAutoPlaceholderPlayerName(swap.incoming.name)) {
      final rows = await db.query(
        'sessions',
        columns: ['group_id'],
        where: 'id = ?',
        whereArgs: [sessionId],
        limit: 1,
      );
      final gid = rows.isEmpty ? null : (rows.first['group_id'] as String?);
      if (gid != null && gid.isNotEmpty) {
        await addMember(gid, swap.incoming.id);
      }
    }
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
    if (rows.isEmpty) return [];
    final groups = {for (final g in await allGroups()) g.id: g.name};
    final seatRows = await db.rawQuery('''
SELECT s.session_id, s.player_id AS id, p.name
FROM seats s
INNER JOIN players p ON p.id = s.player_id
ORDER BY s.session_id, s.seat_index ASC
''');
    final swapRows = await db.rawQuery('''
SELECT w.session_id, w.in_id AS id, p.name
FROM seat_swaps w
INNER JOIN players p ON p.id = w.in_id
UNION ALL
SELECT w.session_id, w.out_id AS id, p.name
FROM seat_swaps w
INNER JOIN players p ON p.id = w.out_id
''');
    final benchKvRows = await db.rawQuery('''
SELECT key, value FROM kv WHERE key LIKE 'table_bench:%'
''');
    final seenBySession = <String, Set<String>>{};
    final namesBySession = <String, List<String>>{};
    for (final s in [...seatRows, ...swapRows]) {
      final sid = s['session_id'] as String;
      final pid = s['id'] as String;
      final seen = seenBySession.putIfAbsent(sid, () => <String>{});
      if (seen.add(pid)) {
        namesBySession.putIfAbsent(sid, () => <String>[]).add(
              s['name'] as String,
            );
      }
    }
    for (final row in benchKvRows) {
      final key = row['key'] as String? ?? '';
      if (!key.startsWith('table_bench:')) continue;
      final sid = key.substring('table_bench:'.length);
      final raw = row['value'] as String?;
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final pid = item['id'] as String?;
              final pname = (item['name'] as String?)?.trim();
              if (pid != null &&
                  pid.isNotEmpty &&
                  pname != null &&
                  pname.isNotEmpty) {
                final seen = seenBySession.putIfAbsent(sid, () => <String>{});
                if (seen.add(pid)) {
                  namesBySession.putIfAbsent(sid, () => <String>[]).add(pname);
                }
              }
            }
          }
        }
      } catch (_) {}
    }
    final meId = await mePlayerId();
    final myNetBySession = <String, int>{};
    if (meId != null) {
      final handNetRows = await db.rawQuery('''
SELECT h.session_id, SUM(d.amount) AS total
FROM hand_deltas d
INNER JOIN hands h ON h.id = d.hand_id
WHERE d.player_id = ?
GROUP BY h.session_id
''', [meId]);
      for (final hr in handNetRows) {
        final sid = hr['session_id'] as String;
        final total = (hr['total'] as num?)?.toInt() ?? 0;
        myNetBySession[sid] = (myNetBySession[sid] ?? 0) + total;
      }
      final extraRows = await db.query(
        'extra_events',
        columns: ['session_id', 'deltas_json'],
      );
      for (final er in extraRows) {
        final sid = er['session_id'] as String;
        final raw = er['deltas_json'] as String?;
        if (raw == null || raw.isEmpty) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map && item['playerId'] == meId) {
                final amt = (item['amount'] as num?)?.toInt() ?? 0;
                myNetBySession[sid] = (myNetBySession[sid] ?? 0) + amt;
              }
            }
          }
        } catch (_) {}
      }
    }
    return [
      for (final r in rows)
        () {
          final sid = r['id'] as String;
          final seen = seenBySession[sid] ?? const <String>{};
          final hasMe = meId != null &&
              (seen.contains(meId) || myNetBySession.containsKey(sid));
          return SessionSummary(
            id: sid,
            title: r['title'] as String,
            status: r['status'] as String,
            startedAt: DateTime.fromMillisecondsSinceEpoch(
              r['started_at'] as int,
            ),
            settledAt: r['settled_at'] == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(r['settled_at'] as int),
            mode: _modeOf(r['rules_json']),
            groupId: r['group_id'] as String?,
            groupName: groups[r['group_id']],
            playerNames: namesBySession[sid] ?? const [],
            playerIds: seen.toList(),
            myNet: hasMe ? (myNetBySession[sid] ?? 0) : null,
          );
        }(),
    ];
  }

  Future<void> settleSession(GameSession session, {DateTime? settledAt}) async {
    // 冪等保護：若資料庫已標記 settled，直接返回，杜絕 pair_balances／pair_game_balances 重複計帳。
    final existing = await db.query(
      'sessions',
      columns: ['status', 'settled_at'],
      where: 'id = ?',
      whereArgs: [session.id],
      limit: 1,
    );
    if (existing.isNotEmpty &&
        existing.first['status'] == SessionStatus.settled.name) {
      session.status = SessionStatus.settled;
      final ts = existing.first['settled_at'] as int?;
      if (ts != null) {
        session.settledAt = DateTime.fromMillisecondsSinceEpoch(ts);
      }
      return;
    }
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
    final now = settledAt ?? DateTime.now();
    await db.update(
      'sessions',
      {
        'status': SessionStatus.settled.name,
        'settled_at': now.millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [session.id],
    );
    final gidForMembers = session.groupId;
    if (gidForMembers != null && gidForMembers.isNotEmpty) {
      for (final p in session.participants) {
        if (!isAutoPlaceholderPlayerName(p.name)) {
          await addMember(gidForMembers, p.id);
        }
      }
    }
    await saveJoinCode(session.id, null);
    await _markPending(session.id);
    session
      ..status = SessionStatus.settled
      ..settledAt = now;

    final standings = session.standings();
    final nets = {for (final e in standings.entries) e.key: e.value.net};
    final pairTransfers = pairFlowsFromNets(nets);
    final seen = <String>{};
    final gameType = session.rules.mode.name;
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
      await _bumpPairGame(
        winnerId: t.toId,
        loserId: t.fromId,
        amount: t.amount,
        groupId: '',
        gameType: gameType,
        incrementGames: first,
      );
      final gid = session.groupId;
      if (gid != null && gid.isNotEmpty) {
        await _bumpPairGame(
          winnerId: t.toId,
          loserId: t.fromId,
          amount: t.amount,
          groupId: gid,
          gameType: gameType,
          incrementGames: first,
        );
      }
    }
  }

  Future<void> _bumpPairGame({
    required String winnerId,
    required String loserId,
    required num amount,
    required String groupId,
    required String gameType,
    required bool incrementGames,
  }) async {
    final a = winnerId.compareTo(loserId) <= 0 ? winnerId : loserId;
    final b = winnerId.compareTo(loserId) <= 0 ? loserId : winnerId;
    final signed = a == winnerId ? amount : -amount;
    final rows = await db.query(
      'pair_game_balances',
      where: 'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
      whereArgs: [a, b, groupId, gameType],
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    if (rows.isEmpty) {
      await db.insert('pair_game_balances', {
        'player_a': a,
        'player_b': b,
        'group_id': groupId,
        'game_type': gameType,
        'net_amount': signed,
        'games_count': incrementGames ? 1 : 0,
        'updated_at': now,
      });
    } else {
      final row = rows.first;
      await db.update(
        'pair_game_balances',
        {
          'net_amount': (row['net_amount'] as num) + signed,
          'games_count': (row['games_count'] as int) + (incrementGames ? 1 : 0),
          'updated_at': now,
        },
        where:
            'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
        whereArgs: [a, b, groupId, gameType],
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
    final settled = await settledRecords();
    final sharedCounts = <String, int>{};
    final latestTitles = <String, String>{};
    final latestDates = <String, DateTime>{};
    for (final rec in settled) {
      if (rec.live || !rec.nets.containsKey(myId)) continue;
      final gid = rec.groupId ?? '';
      for (final other in rec.nets.keys) {
        if (other == myId) continue;
        final allKey = '$other|';
        sharedCounts[allKey] = (sharedCounts[allKey] ?? 0) + 1;
        if (gid.isNotEmpty) {
          final gKey = '$other|$gid';
          sharedCounts[gKey] = (sharedCounts[gKey] ?? 0) + 1;
        }
        final prev = latestDates[other];
        if (prev == null || rec.startedAt.isAfter(prev)) {
          latestDates[other] = rec.startedAt;
          latestTitles[other] = rec.title;
        }
      }
    }
    final rows = await db.query('pair_balances');
    final nameOthers = <String, Set<String>>{};
    for (final r in rows) {
      final a = r['player_a'] as String;
      final b = r['player_b'] as String;
      if (a != myId && b != myId) continue;
      final other = a == myId ? b : a;
      final name = players[other] ?? other;
      nameOthers.putIfAbsent(name, () => <String>{}).add(other);
    }
    final out = <LedgerRow>[];
    for (final r in rows) {
      final a = r['player_a'] as String;
      final b = r['player_b'] as String;
      if (a != myId && b != myId) continue;
      final other = a == myId ? b : a;
      final netStored = (r['net_amount'] as num).toDouble();
      final netFromMyView = a == myId ? netStored : -netStored;
      final gid = r['group_id'] as String;
      final baseName = players[other] ?? other;
      final dup = (nameOthers[baseName]?.length ?? 0) > 1;
      final title = latestTitles[other];
      final displayName = dup
          ? (title != null && title.isNotEmpty
              ? '$baseName（$title）'
              : '$baseName（${other.length > 6 ? other.substring(0, 6) : other}）')
          : baseName;
      final storedGames = r['games_count'] as int;
      final actualGames = sharedCounts['$other|$gid'] ?? storedGames;
      out.add(
        LedgerRow(
          otherId: other,
          otherName: displayName,
          groupId: gid,
          groupLabel: gid.isEmpty ? '全部圈子合計' : (groups[gid] ?? '已刪除圈子'),
          netFromMyView: netFromMyView,
          gamesCount: actualGames > storedGames ? actualGames : storedGames,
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
        String gameType = 'hongKong';
        try {
          final raw = session['rules_json'] as String?;
          if (raw != null && raw.isNotEmpty) {
            gameType = RuleSet.fromJson(
              jsonDecode(raw) as Map<String, dynamic>,
            ).mode.name;
          }
        } catch (_) {}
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
          await _bumpPairGameTxn(
            txn,
            winnerId: t.fromId,
            loserId: t.toId,
            amount: t.amount,
            groupId: '',
            gameType: gameType,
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
            await _bumpPairGameTxn(
              txn,
              winnerId: t.fromId,
              loserId: t.toId,
              amount: t.amount,
              groupId: groupId,
              gameType: gameType,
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
      await txn.delete(
        'day_session_games',
        where: 'session_id = ?',
        whereArgs: [id],
      );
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

  Future<void> _bumpPairGameTxn(
    Transaction txn, {
    required String winnerId,
    required String loserId,
    required num amount,
    required String groupId,
    required String gameType,
    required bool incrementGames,
    bool reverseGames = false,
  }) async {
    final a = winnerId.compareTo(loserId) <= 0 ? winnerId : loserId;
    final b = winnerId.compareTo(loserId) <= 0 ? loserId : winnerId;
    final signed = a == winnerId ? amount : -amount;
    final existing = await txn.query(
      'pair_game_balances',
      where: 'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
      whereArgs: [a, b, groupId, gameType],
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    final gamesDelta = incrementGames ? (reverseGames ? -1 : 1) : 0;
    if (existing.isEmpty) {
      if (reverseGames) return;
      await txn.insert('pair_game_balances', {
        'player_a': a,
        'player_b': b,
        'group_id': groupId,
        'game_type': gameType,
        'net_amount': signed,
        'games_count': gamesDelta < 0 ? 0 : gamesDelta,
        'updated_at': now,
      });
      return;
    }
    final nextNet = (existing.first['net_amount'] as num) + signed;
    final nextGames = (existing.first['games_count'] as int) + gamesDelta;
    if (reverseGames && nextGames <= 0) {
      await txn.delete(
        'pair_game_balances',
        where:
            'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
        whereArgs: [a, b, groupId, gameType],
      );
      return;
    }
    await txn.update(
      'pair_game_balances',
      {
        'net_amount': nextNet,
        'games_count': nextGames < 0 ? 0 : nextGames,
        'updated_at': now,
      },
      where: 'player_a = ? AND player_b = ? AND group_id = ? AND game_type = ?',
      whereArgs: [a, b, groupId, gameType],
    );
  }

  /// §33 audit：before/after JSON。
  Future<void> appendSessionAudit({
    required String sessionId,
    required String action,
    String? actorId,
    Object? before,
    Object? after,
  }) async {
    await db.insert('session_audit', {
      'session_id': sessionId,
      'action': action,
      'actor_id': actorId,
      'before_json': before == null ? null : jsonEncode(before),
      'after_json': after == null ? null : jsonEncode(after),
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<List<Map<String, Object?>>> sessionAudit(String sessionId) => db.query(
        'session_audit',
        where: 'session_id = ?',
        whereArgs: [sessionId],
        orderBy: 'id ASC',
      );

  /// Poker action outbox：同 client_id 唔重複入。
  Future<bool> enqueuePokerAction({
    required String sessionId,
    required String clientId,
    required int seq,
    required String playerId,
    required Map<String, dynamic> action,
  }) async {
    try {
      await db.insert('poker_action_outbox', {
        'session_id': sessionId,
        'client_id': clientId,
        'seq': seq,
        'player_id': playerId,
        'action_json': jsonEncode(action),
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
      return true;
    } catch (_) {
      // UNIQUE(session_id, client_id) → 去重
      return false;
    }
  }

  Future<List<Map<String, Object?>>> pendingPokerActions([String? sessionId]) {
    if (sessionId == null) {
      return db.query('poker_action_outbox', orderBy: 'seq ASC, id ASC');
    }
    return db.query(
      'poker_action_outbox',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'seq ASC, id ASC',
    );
  }

  Future<void> clearPokerAction(String sessionId, String clientId) => db.delete(
        'poker_action_outbox',
        where: 'session_id = ? AND client_id = ?',
        whereArgs: [sessionId, clientId],
      );

  /// PairGameBalance 查詢（AC-PK-21）。
  Future<List<Map<String, Object?>>> pairGameBalances({
    String? groupId,
    String? gameType,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (groupId != null) {
      where.add('group_id = ?');
      args.add(groupId);
    }
    if (gameType != null) {
      where.add('game_type = ?');
      args.add(gameType);
    }
    return db.query(
      'pair_game_balances',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
    );
  }
}
