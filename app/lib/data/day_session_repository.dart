import 'dart:convert';

import 'package:scoring/scoring.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_database.dart';
import 'game_repository.dart';

/// 獨立解耦的全日局資料庫存取層：以組合方式呼叫 [GameRepository]，
/// 避免令 `game_repository.dart` 繼續膨脹，並確保所有全日局子場完整寫入
/// 好友對帳、圈子帳本、個人戰績與全局技術分析。
class DaySessionRepository {
  DaySessionRepository(this._appDb, this._gameRepo);

  final AppDatabase _appDb;
  final GameRepository _gameRepo;
  static const _uuid = Uuid();
  static final _safeIdRe = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  Database get _db => _appDb.db;

  /// 嚴格校驗 groupId 格式（只接受安全識別字，阻斷異常字元／注入）。
  static String? sanitizeGroupId(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_safeIdRe.hasMatch(trimmed)) return null;
    return trimmed;
  }

  /// 建立新的全日局（預設啟用清章、跑馬仔、德州撲克三種模式，並支援綁定圈子）。
  Future<DaySession> create({
    required String title,
    required String date,
    required List<Player> players,
    String? groupId,
    RuleSet? hkRules,
    RuleSet? paomaRules,
    RuleSet? pokerRules,
    List<GameMode> enabledModes = const [
      GameMode.hongKong,
      GameMode.paoma,
      GameMode.poker,
    ],
  }) async {
    final cleanGroupId = sanitizeGroupId(groupId);
    final seenIds = <String>{};
    final seenNames = <String>{};
    final cleanPlayers = <Player>[];
    for (final p in players) {
      if (!seenIds.add(p.id)) {
        throw ArgumentError('全日局名單有重複玩家 id：${p.id}');
      }
      final cleanName = sanitizePlayerName(p.name);
      if (!seenNames.add(cleanName.toLowerCase())) {
        throw ArgumentError('全日局名單有重複玩家名稱：$cleanName');
      }
      final clean = Player(id: p.id, name: cleanName);
      cleanPlayers.add(clean);
      await _gameRepo.upsertPlayer(clean);
      if (cleanGroupId != null) {
        await _gameRepo.addMember(cleanGroupId, clean.id);
      }
    }
    final day = DaySession(
      id: _uuid.v4(),
      title: sanitizeTitle(title.isEmpty ? '今日全日局' : title),
      date: sanitizeSingleLine(date, maxLength: 16),
      players: cleanPlayers,
      groupId: cleanGroupId,
      hkRules: hkRules ?? RuleSet.hongKongFull,
      paomaRules: paomaRules ?? RuleSet.paomaDefault,
      pokerRules: pokerRules ?? RuleSet.pokerDefault,
      enabledModes: enabledModes,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert('day_sessions', {
      'id': day.id,
      'title': day.title,
      'date': day.date,
      'group_id': day.groupId,
      'status': day.status.name,
      'players_json': jsonEncode([
        for (final p in day.players) {'id': p.id, 'name': p.name},
      ]),
      'hk_rules_json': jsonEncode(day.hkRules.toJson()),
      'paoma_rules_json': jsonEncode(day.paomaRules.toJson()),
      'poker_rules_json': jsonEncode(day.pokerRules.toJson()),
      'enabled_modes_json': jsonEncode([
        for (final m in day.enabledModes) m.name,
      ]),
      'created_at': day.createdAt.millisecondsSinceEpoch,
      'settled_at': day.settledAt?.millisecondsSinceEpoch,
      'updated_at': now,
      'dirty': 1,
    });
    _gameRepo.notifyChanged();
    return day;
  }

  /// 列出所有全日局（最新優先），連同已載入的子場次。
  Future<List<DaySession>> listAll() async {
    final rows = await _db.query(
      'day_sessions',
      orderBy: 'created_at DESC',
    );
    final out = <DaySession>[];
    for (final r in rows) {
      final loaded = await _hydrate(r);
      out.add(loaded);
    }
    return out;
  }

  /// 查詢同日同圈子是否已存在全日局（防止補錄重複建局）。
  Future<DaySession?> findExistingDay({
    required String date,
    String? groupId,
  }) async {
    final cleanDate = sanitizeSingleLine(date, maxLength: 16);
    final cleanGroupId = sanitizeGroupId(groupId);
    if (cleanDate.isEmpty) return null;
    final rows = cleanGroupId == null
        ? await _db.query(
            'day_sessions',
            where: 'date = ? AND (group_id IS NULL OR group_id = ?)',
            whereArgs: [cleanDate, ''],
            orderBy: 'created_at DESC',
            limit: 1,
          )
        : await _db.query(
            'day_sessions',
            where: 'date = ? AND group_id = ?',
            whereArgs: [cleanDate, cleanGroupId],
            orderBy: 'created_at DESC',
            limit: 1,
          );
    if (rows.isEmpty) return null;
    return _hydrate(rows.first);
  }

  /// 讀取單一全日局（連所有子場次）。
  Future<DaySession?> load(String id) async {
    final rows = await _db.query(
      'day_sessions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _hydrate(rows.first);
  }

  /// 將 `YYYY-MM-DD` 轉為該日 [DateTime]（保留 [referenceTime] 時分秒，確保同日場次順序不變）。
  static DateTime parseDate(String raw, {DateTime? referenceTime}) {
    final ref = referenceTime ?? DateTime.now();
    final parts = raw.trim().split('-');
    if (parts.length == 3) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      final d = int.tryParse(parts[2]);
      if (y != null && m != null && d != null) {
        return DateTime(y, m, d, ref.hour, ref.minute, ref.second);
      }
    }
    return ref;
  }

  /// 修改全日局日期，並將全日局內所有子場日期一併同步更新（保留各場當日時分）。
  Future<DaySession?> updateDate(String daySessionId, String newDate) async {
    final cleanDate = sanitizeSingleLine(newDate, maxLength: 16);
    if (cleanDate.isEmpty) return load(daySessionId);
    final day = await load(daySessionId);
    if (day == null) return null;
    await _db.update(
      'day_sessions',
      {
        'date': cleanDate,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
    for (final g in day.games) {
      final targetDt = parseDate(cleanDate, referenceTime: g.startedAt);
      await _gameRepo.updateSessionDate(g.id, targetDt);
    }
    _gameRepo.notifyChanged();
    return load(daySessionId);
  }

  /// 在全日局內直接開一場指定模式的新場（清章／跑馬仔／德州撲克）並自動綁定，
  /// 同時繼承全日局所屬圈子（groupId）同全日局日期（date），確保計入好友對帳與圈子戰績。
  Future<GameSession> startGameInDay({
    required DaySession day,
    required GameMode mode,
    required List<Player> seatedPlayers,
    RuleSet? rulesOverride,
    String? titleOverride,
  }) async {
    final minPlayers = mode == GameMode.poker ? 2 : 4;
    if (seatedPlayers.length < minPlayers) {
      throw ArgumentError('開局人數不足（最少 $minPlayers 人）');
    }
    final uniqueIds = {for (final p in seatedPlayers) p.id};
    if (uniqueIds.length != seatedPlayers.length) {
      throw ArgumentError('同一位玩家唔可以坐兩個位');
    }
    final rules = rulesOverride ?? day.defaultRulesFor(mode);
    final modeName = switch (mode) {
      GameMode.hongKong => '清章',
      GameMode.paoma => '跑馬仔',
      GameMode.poker => '德州撲克',
    };
    final nextNum = day.games.length + 1;
    final title = sanitizeTitle(
      titleOverride ?? '${day.title} · 第$nextNum場（$modeName）',
    );
    final session = await _gameRepo.createSession(
      title: title,
      players: seatedPlayers,
      groupId: sanitizeGroupId(day.groupId),
      rules: rules,
      startedAt: parseDate(day.date),
    );
    await linkGame(day.id, session.id);
    return session;
  }

  /// 臨時加人至進行中嘅全日局名單（自動去重並同步圈子成員）。
  Future<DaySession?> addPlayerToDay(
    String daySessionId,
    Player player,
  ) async {
    final day = await load(daySessionId);
    if (day == null) return null;
    final clean = Player(id: player.id, name: sanitizePlayerName(player.name));
    if (day.players.any((p) => p.id == clean.id)) {
      return day;
    }
    final lower = clean.name.trim().toLowerCase();
    if (day.players.any((p) => p.name.trim().toLowerCase() == lower)) {
      throw ArgumentError('全日局名單已經有「${clean.name}」，唔可以重複加入');
    }
    await _gameRepo.upsertPlayer(clean);
    final cleanGroupId = sanitizeGroupId(day.groupId);
    if (cleanGroupId != null) {
      await _gameRepo.addMember(cleanGroupId, clean.id);
    }
    final nextPlayers = [...day.players, clean];
    await _db.update(
      'day_sessions',
      {
        'players_json': jsonEncode([
          for (final p in nextPlayers) {'id': p.id, 'name': p.name},
        ]),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
    _gameRepo.notifyChanged();
    return load(daySessionId);
  }

  /// 在全日局內直接補錄一場過往／快速結果（支援清章／跑馬仔／德州撲克），
  /// 自動繼承全日局圈子與日期，並關聯至全日局合計找數。
  Future<GameSession> recordDirectGameInDay({
    required DaySession day,
    required GameMode mode,
    required List<Player> players,
    required Map<String, int> nets,
    required DateTime date,
    String? titleOverride,
    RuleSet? rulesOverride,
  }) async {
    for (final p in players) {
      if (!day.players.any((x) => x.id == p.id)) {
        await addPlayerToDay(day.id, p);
      }
    }
    final modeName = switch (mode) {
      GameMode.hongKong => '清章',
      GameMode.paoma => '跑馬仔',
      GameMode.poker => '德州撲克',
    };
    final nextNum = day.games.length + 1;
    final title = sanitizeTitle(
      titleOverride ?? '${day.title} · 第$nextNum場（$modeName補錄）',
    );
    final session = await _gameRepo.createDirectSettledSession(
      title: title,
      players: players,
      nets: nets,
      mode: mode,
      date: date,
      groupId: sanitizeGroupId(day.groupId),
      rulesOverride: rulesOverride ?? day.defaultRulesFor(mode),
    );
    await linkGame(day.id, session.id);
    // 補錄子場本身已找數：若全日局內所有子場皆已結算，自動將全日局狀態標為「已結算」
    final refreshed = await load(day.id);
    if (refreshed != null &&
        refreshed.games.isNotEmpty &&
        refreshed.games.every((g) => g.isSettled) &&
        !refreshed.isSettled) {
      final now = DateTime.now().millisecondsSinceEpoch;
      await _db.update(
        'day_sessions',
        {
          'status': DaySessionStatus.settled.name,
          'settled_at': now,
          'updated_at': now,
          'dirty': 1,
        },
        where: 'id = ?',
        whereArgs: [day.id],
      );
      _gameRepo.notifyChanged();
    }
    return session;
  }

  /// 將已存在的牌局關聯至全日局。
  Future<void> linkGame(String daySessionId, String sessionId) async {
    final seqRows = await _db.rawQuery(
      'SELECT COALESCE(MAX(seq), 0) AS m FROM day_session_games WHERE day_session_id = ?',
      [daySessionId],
    );
    final nextSeq = ((seqRows.first['m'] as num?)?.toInt() ?? 0) + 1;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert(
      'day_session_games',
      {
        'day_session_id': daySessionId,
        'session_id': sessionId,
        'seq': nextSeq,
        'created_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    await _touchDay(daySessionId, now);
  }

  /// 更新全日局嘅各玩法預設規則（清章／跑馬仔／德州撲克）。
  Future<void> updateRules(
    String daySessionId, {
    RuleSet? hkRules,
    RuleSet? paomaRules,
    RuleSet? pokerRules,
  }) async {
    final values = <String, Object?>{};
    if (hkRules != null) {
      values['hk_rules_json'] = jsonEncode(hkRules.toJson());
    }
    if (paomaRules != null) {
      values['paoma_rules_json'] = jsonEncode(paomaRules.toJson());
    }
    if (pokerRules != null) {
      values['poker_rules_json'] = jsonEncode(pokerRules.toJson());
    }
    if (values.isEmpty) return;
    values['updated_at'] = DateTime.now().millisecondsSinceEpoch;
    values['dirty'] = 1;
    await _db.update(
      'day_sessions',
      values,
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
    _gameRepo.notifyChanged();
  }

  /// 結算整個全日局：
  /// 自動將所有尚未找數的子場呼叫 [GameRepository.settleSession]，
  /// 確保每一場全日局都正式寫入 `pair_balances`、`pair_game_balances`、
  /// 個人檔戰績、好友對帳、圈子戰績及雲端同步佇列（已找數場次唔會重複寫入）。
  Future<void> settleDay(String daySessionId) async {
    final day = await load(daySessionId);
    if (day != null) {
      final dayDt = parseDate(day.date);
      for (final g in day.games) {
        if (!g.isSettled) {
          await _gameRepo.settleSession(g, settledAt: dayDt);
        }
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.update(
      'day_sessions',
      {
        'status': DaySessionStatus.settled.name,
        'settled_at': now,
        'updated_at': now,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
    _gameRepo.notifyChanged();
  }

  /// 解除單場牌局與全日局的關聯（唔刪底層牌局）。
  Future<void> unlinkGame(String daySessionId, String sessionId) async {
    await _db.delete(
      'day_session_games',
      where: 'day_session_id = ? AND session_id = ?',
      whereArgs: [daySessionId, sessionId],
    );
    await _touchDay(daySessionId);
  }

  /// 刪除全日局內某一場子牌局：
  /// 同時經 [GameRepository.deleteSession] 還原對帳、寫入雲端 tombstone 並解除全日局關聯。
  Future<void> deleteGameFromDay(String daySessionId, String sessionId) async {
    await unlinkGame(daySessionId, sessionId);
    await _gameRepo.deleteSession(sessionId);
  }

  /// 刪除全日局：
  /// - `deleteChildGames = false`（預設）：只刪全日局外殼，保留底層子場紀錄與戰績。
  /// - `deleteChildGames = true`：連同當日所有子場一併刪除（還原對帳並寫入 tombstone 同步雲端）。
  Future<void> deleteDay(
    String daySessionId, {
    bool deleteChildGames = false,
    bool tombstone = true,
  }) async {
    if (deleteChildGames) {
      final linkRows = await _db.query(
        'day_session_games',
        columns: ['session_id'],
        where: 'day_session_id = ?',
        whereArgs: [daySessionId],
      );
      for (final row in linkRows) {
        final sid = row['session_id'] as String?;
        if (sid != null && sid.isNotEmpty) {
          await _gameRepo.deleteSession(sid);
        }
      }
    }
    await _db.delete(
      'day_session_games',
      where: 'day_session_id = ?',
      whereArgs: [daySessionId],
    );
    await _db.delete(
      'day_sessions',
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
    if (tombstone) {
      await _db.insert(
        'day_session_tombstones',
        {
          'day_session_id': daySessionId,
          'deleted_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      _gameRepo.notifyChanged();
    }
  }

  Future<void> _touchDay(String daySessionId, [int? nowMs]) async {
    await _db.update(
      'day_sessions',
      {
        'updated_at': nowMs ?? DateTime.now().millisecondsSinceEpoch,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
    _gameRepo.notifyChanged();
  }

  Future<DaySession> _hydrate(Map<String, Object?> r) async {
    final id = r['id'] as String;
    final playersRaw = jsonDecode(r['players_json'] as String) as List;
    final players = [
      for (final p in playersRaw.cast<Map<String, dynamic>>())
        Player(id: p['id'] as String, name: p['name'] as String),
    ];
    final modesRaw = jsonDecode(r['enabled_modes_json'] as String) as List;
    final enabledModes = [
      for (final m in modesRaw)
        GameMode.values.firstWhere(
          (e) => e.name == m.toString(),
          orElse: () => GameMode.hongKong,
        ),
    ];
    final linkRows = await _db.query(
      'day_session_games',
      where: 'day_session_id = ?',
      whereArgs: [id],
      orderBy: 'seq ASC',
    );
    final games = <GameSession>[];
    for (final link in linkRows) {
      final sid = link['session_id'] as String;
      final s = await _gameRepo.loadSession(sid);
      if (s != null) games.add(s);
    }
    final rawStatus = DaySessionStatus.values.firstWhere(
      (e) => e.name == r['status'],
      orElse: () => DaySessionStatus.active,
    );
    // 單一狀態來源：若所有子場均已找數但外層仍為進行中，自動同步為已結算
    final allGamesSettled =
        games.isNotEmpty && games.every((g) => g.isSettled);
    final effectiveStatus =
        allGamesSettled ? DaySessionStatus.settled : rawStatus;
    int? settledAtMs = r['settled_at'] as int?;
    if (allGamesSettled && rawStatus != DaySessionStatus.settled) {
      final now = DateTime.now().millisecondsSinceEpoch;
      settledAtMs ??= now;
      await _db.update(
        'day_sessions',
        {
          'status': DaySessionStatus.settled.name,
          'settled_at': settledAtMs,
          'updated_at': now,
          'dirty': 1,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    return DaySession(
      id: id,
      title: r['title'] as String,
      date: r['date'] as String,
      players: players,
      groupId: sanitizeGroupId(r['group_id'] as String?),
      status: effectiveStatus,
      hkRules: RuleSet.fromJson(
        jsonDecode(r['hk_rules_json'] as String) as Map<String, dynamic>,
      ),
      paomaRules: RuleSet.fromJson(
        jsonDecode(r['paoma_rules_json'] as String) as Map<String, dynamic>,
      ),
      pokerRules: RuleSet.fromJson(
        jsonDecode(r['poker_rules_json'] as String) as Map<String, dynamic>,
      ),
      enabledModes: enabledModes.isEmpty
          ? const [GameMode.hongKong, GameMode.paoma, GameMode.poker]
          : enabledModes,
      games: games,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      settledAt: settledAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(settledAtMs),
    );
  }

  /// 將本機時間轉為 `YYYY-MM-DD` 日期鍵。
  static String dateKeyOf(DateTime dt) {
    final d = dt.toLocal();
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  /// 找出所有可合併成全日局嘅「同日同圈子」獨立牌局組：
  /// - 條件：未屬於任何全日局、且有指定圈子（group_id 非空）
  /// - 合併後總場數必須 >= 2（同日同圈子有 2 場或以上獨立牌局，或併入已有 >=1 場嘅全日局）。
  Future<List<MergeableDayGroup>> findMergeableSameDayGroups() async {
    final groups = {for (final g in await _gameRepo.allGroups()) g.id: g.name};
    final linkedRows = await _db.query(
      'day_session_games',
      columns: ['day_session_id', 'session_id'],
    );
    final linkedIds = <String>{};
    final dayGameCount = <String, int>{};
    for (final r in linkedRows) {
      final sid = r['session_id'] as String;
      final did = r['day_session_id'] as String;
      linkedIds.add(sid);
      dayGameCount[did] = (dayGameCount[did] ?? 0) + 1;
    }

    final existingDayRows = await _db.query(
      'day_sessions',
      columns: ['id', 'title', 'date', 'group_id'],
      orderBy: 'created_at DESC',
    );
    final existingDayByKey = <String, ({String id, String title, int games})>{};
    for (final r in existingDayRows) {
      final gid = sanitizeGroupId(r['group_id'] as String?);
      final date = (r['date'] as String?)?.trim() ?? '';
      if (gid == null || date.isEmpty) continue;
      final did = r['id'] as String;
      existingDayByKey.putIfAbsent(
        '$date|$gid',
        () => (
          id: did,
          title: r['title'] as String,
          games: dayGameCount[did] ?? 0,
        ),
      );
    }

    final sessionRows = await _db.query(
      'sessions',
      columns: ['id', 'title', 'group_id', 'started_at'],
      orderBy: 'started_at ASC',
    );
    final buckets = <String, List<Map<String, Object?>>>{};
    for (final r in sessionRows) {
      final sid = r['id'] as String;
      if (linkedIds.contains(sid)) continue;
      final gid = sanitizeGroupId(r['group_id'] as String?);
      if (gid == null) continue;
      final startedAt = DateTime.fromMillisecondsSinceEpoch(
        r['started_at'] as int,
      );
      final date = dateKeyOf(startedAt);
      buckets.putIfAbsent('$date|$gid', () => []).add(r);
    }

    final out = <MergeableDayGroup>[];
    for (final e in buckets.entries) {
      final existing = existingDayByKey[e.key];
      final rows = e.value;
      if (rows.isEmpty) continue;
      // 合併後總場數至少要有 2 場，避免單一場獨立牌局（例如撞正空全日局）被列為可合併。
      final totalAfterMerge = (existing?.games ?? 0) + rows.length;
      if (totalAfterMerge < 2) continue;
      final parts = e.key.split('|');
      final date = parts[0];
      final gid = parts[1];
      out.add(
        MergeableDayGroup(
          date: date,
          groupId: gid,
          groupName: groups[gid] ?? '已刪除圈子',
          sessionIds: [for (final r in rows) r['id'] as String],
          sessionTitles: [for (final r in rows) r['title'] as String],
          existingDaySessionId: existing?.id,
          existingDaySessionTitle: existing?.title,
        ),
      );
    }
    out.sort((a, b) {
      final c = b.date.compareTo(a.date);
      if (c != 0) return c;
      return a.groupName.compareTo(b.groupName);
    });
    return out;
  }

  /// 將同一日同一個圈子嘅獨立牌局合併成一個全日局（或併入當日同圈子現有全日局）。
  /// 只整理全日局容器關聯，唔會重複結算或改動 `pair_balances`／雲端同步紀錄。
  Future<DaySession> mergeSameDayGroup({
    required String date,
    required String groupId,
    List<String>? sessionIds,
    String? titleOverride,
  }) async {
    final cleanDate = sanitizeSingleLine(date, maxLength: 16);
    final cleanGroupId = sanitizeGroupId(groupId);
    if (cleanDate.isEmpty || cleanGroupId == null) {
      throw ArgumentError('必須指定有效日期與圈子');
    }

    final linkedRows = await _db.query(
      'day_session_games',
      columns: ['session_id'],
    );
    final linkedIds = {for (final r in linkedRows) r['session_id'] as String};
    final filterSet = sessionIds?.toSet();

    final sessionRows = await _db.query(
      'sessions',
      columns: ['id', 'started_at'],
      where: 'group_id = ?',
      whereArgs: [cleanGroupId],
      orderBy: 'started_at ASC',
    );
    final targetIds = <String>[];
    for (final r in sessionRows) {
      final sid = r['id'] as String;
      if (linkedIds.contains(sid)) continue;
      if (filterSet != null && !filterSet.contains(sid)) continue;
      final startedAt = DateTime.fromMillisecondsSinceEpoch(
        r['started_at'] as int,
      );
      if (dateKeyOf(startedAt) != cleanDate) continue;
      targetIds.add(sid);
    }

    final existingRows = await _db.query(
      'day_sessions',
      columns: ['id'],
      where: 'date = ? AND group_id = ?',
      whereArgs: [cleanDate, cleanGroupId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    final existingDayId =
        existingRows.isEmpty ? null : existingRows.first['id'] as String;

    if (existingDayId == null && targetIds.length < 2) {
      throw ArgumentError('最少要有 2 場同日同圈子嘅牌局先可以合併做全日局');
    }
    if (targetIds.isEmpty) {
      throw ArgumentError('搵唔到可合併嘅同日同圈子牌局');
    }

    final loadedGames = <GameSession>[];
    for (final sid in targetIds) {
      final g = await _gameRepo.loadSession(sid);
      if (g != null) loadedGames.add(g);
    }
    if (existingDayId == null && loadedGames.length < 2) {
      throw ArgumentError('最少要有 2 場同日同圈子嘅牌局先可以合併做全日局');
    }

    final playersById = <String, Player>{};
    RuleSet? hkRules;
    RuleSet? paomaRules;
    RuleSet? pokerRules;
    var allSettled = true;
    DateTime? latestSettledAt;
    for (final g in loadedGames) {
      for (final p in g.participants) {
        playersById.putIfAbsent(p.id, () => p);
      }
      switch (g.rules.mode) {
        case GameMode.hongKong:
          hkRules ??= g.rules;
        case GameMode.paoma:
          paomaRules ??= g.rules;
        case GameMode.poker:
          pokerRules ??= g.rules;
      }
      if (!g.isSettled) {
        allSettled = false;
      } else if (g.settledAt != null &&
          (latestSettledAt == null || g.settledAt!.isAfter(latestSettledAt))) {
        latestSettledAt = g.settledAt;
      }
    }

    String dayId;
    if (existingDayId != null) {
      dayId = existingDayId;
      final existing = (await load(existingDayId))!;
      final mergedPlayers = <Player>[...existing.players];
      final seenIds = {for (final p in mergedPlayers) p.id};
      for (final p in playersById.values) {
        if (seenIds.add(p.id)) {
          mergedPlayers.add(p);
        }
      }
      await _db.update(
        'day_sessions',
        {
          'players_json': jsonEncode([
            for (final p in mergedPlayers) {'id': p.id, 'name': p.name},
          ]),
          if (!allSettled && existing.isSettled) ...{
            'status': DaySessionStatus.active.name,
            'settled_at': null,
          },
          'updated_at': DateTime.now().millisecondsSinceEpoch,
          'dirty': 1,
        },
        where: 'id = ?',
        whereArgs: [existingDayId],
      );
      for (final g in loadedGames) {
        await linkGame(existingDayId, g.id);
      }
    } else {
      dayId = _uuid.v4();
      final groups = {for (final g in await _gameRepo.allGroups()) g.id: g.name};
      final groupName = groups[cleanGroupId];
      final dt = parseDate(cleanDate);
      final defaultTitle = groupName == null || groupName.trim().isEmpty
          ? '${dt.month}/${dt.day} 全日局'
          : '${dt.month}/${dt.day} ${groupName.trim()} 全日局';
      final title = sanitizeTitle(
        (titleOverride != null && titleOverride.trim().isNotEmpty)
            ? titleOverride
            : defaultTitle,
      );
      final createdAtMs = loadedGames.first.startedAt.millisecondsSinceEpoch;
      await _db.insert('day_sessions', {
        'id': dayId,
        'title': title,
        'date': cleanDate,
        'group_id': cleanGroupId,
        'status': allSettled
            ? DaySessionStatus.settled.name
            : DaySessionStatus.active.name,
        'players_json': jsonEncode([
          for (final p in playersById.values) {'id': p.id, 'name': p.name},
        ]),
        'hk_rules_json': jsonEncode((hkRules ?? RuleSet.hongKongFull).toJson()),
        'paoma_rules_json':
            jsonEncode((paomaRules ?? RuleSet.paomaDefault).toJson()),
        'poker_rules_json':
            jsonEncode((pokerRules ?? RuleSet.pokerDefault).toJson()),
        'enabled_modes_json': jsonEncode([
          GameMode.hongKong.name,
          GameMode.paoma.name,
          GameMode.poker.name,
        ]),
        'created_at': createdAtMs,
        'settled_at': allSettled
            ? (latestSettledAt ?? DateTime.now()).millisecondsSinceEpoch
            : null,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        'dirty': 1,
      });
      for (final g in loadedGames) {
        await linkGame(dayId, g.id);
      }
    }

    _gameRepo.notifyChanged();
    return (await load(dayId))!;
  }

  /// 一鍵合併所有可合併嘅同日同圈子牌局組。
  Future<List<DaySession>> mergeAllSameDayGroups() async {
    final groups = await findMergeableSameDayGroups();
    final merged = <DaySession>[];
    for (final g in groups) {
      merged.add(
        await mergeSameDayGroup(
          date: g.date,
          groupId: g.groupId,
          sessionIds: g.sessionIds,
        ),
      );
    }
    return merged;
  }

  // ---------- 雲端同步輔助 ----------

  Future<List<Map<String, Object?>>> dirtyDaySessions() => _db.query(
        'day_sessions',
        where: 'dirty = 1',
      );

  Future<List<String>> gameIdsOfDay(String daySessionId) async {
    final rows = await _db.query(
      'day_session_games',
      columns: ['session_id'],
      where: 'day_session_id = ?',
      whereArgs: [daySessionId],
      orderBy: 'seq ASC',
    );
    return [for (final r in rows) r['session_id'] as String];
  }

  Future<List<String>> daySessionTombstones() async {
    final rows = await _db.query(
      'day_session_tombstones',
      columns: ['day_session_id'],
    );
    return [for (final r in rows) r['day_session_id'] as String];
  }

  Future<void> clearDaySessionTombstone(String daySessionId) => _db.delete(
        'day_session_tombstones',
        where: 'day_session_id = ?',
        whereArgs: [daySessionId],
      );

  Future<void> markDaySessionSynced(String daySessionId, {int? updatedAt}) =>
      _db.update(
        'day_sessions',
        {
          'dirty': 0,
          'synced_at': DateTime.now().millisecondsSinceEpoch,
          if (updatedAt != null) 'updated_at': updatedAt,
        },
        where: 'id = ?',
        whereArgs: [daySessionId],
      );

  Future<void> applyRemoteDaySession(Map<String, dynamic> remote) async {
    final id = remote['id'] as String?;
    if (id == null || id.isEmpty) return;
    final deletedAt = (remote['deletedAt'] as num?)?.toInt();
    if (deletedAt != null) {
      await deleteDay(id, deleteChildGames: false, tombstone: false);
      return;
    }
    final localRows = await _db.query(
      'day_sessions',
      columns: ['updated_at', 'dirty'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    final remoteUpdated = (remote['updatedAt'] as num?)?.toInt() ?? 0;
    if (localRows.isNotEmpty) {
      final localDirty = (localRows.first['dirty'] as int?) == 1;
      final localUpdated = (localRows.first['updated_at'] as int?) ?? 0;
      if (localDirty && localUpdated >= remoteUpdated) return;
    }

    final playersJson = remote['playersJson'] is String
        ? remote['playersJson'] as String
        : jsonEncode(remote['playersJson'] ?? const []);
    final hkRulesJson = remote['hkRulesJson'] is String
        ? remote['hkRulesJson'] as String
        : jsonEncode(remote['hkRulesJson'] ?? RuleSet.hongKongFull.toJson());
    final paomaRulesJson = remote['paomaRulesJson'] is String
        ? remote['paomaRulesJson'] as String
        : jsonEncode(remote['paomaRulesJson'] ?? RuleSet.paomaDefault.toJson());
    final pokerRulesJson = remote['pokerRulesJson'] is String
        ? remote['pokerRulesJson'] as String
        : jsonEncode(remote['pokerRulesJson'] ?? RuleSet.pokerDefault.toJson());
    final enabledModesJson = remote['enabledModesJson'] is String
        ? remote['enabledModesJson'] as String
        : jsonEncode(remote['enabledModesJson'] ??
            [GameMode.hongKong.name, GameMode.paoma.name, GameMode.poker.name]);

    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert(
      'day_sessions',
      {
        'id': id,
        'title': (remote['title'] as String?) ?? '全日局',
        'date': (remote['date'] as String?) ?? '',
        'group_id': sanitizeGroupId(remote['groupId'] as String?),
        'status': (remote['status'] as String?) ?? DaySessionStatus.active.name,
        'players_json': playersJson,
        'hk_rules_json': hkRulesJson,
        'paoma_rules_json': paomaRulesJson,
        'poker_rules_json': pokerRulesJson,
        'enabled_modes_json': enabledModesJson,
        'created_at': (remote['createdAt'] as num?)?.toInt() ?? now,
        'settled_at': (remote['settledAt'] as num?)?.toInt(),
        'updated_at': remoteUpdated > 0 ? remoteUpdated : now,
        'synced_at': now,
        'dirty': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    final gameIdsRaw = remote['gameIds'] ?? remote['gameIdsJson'];
    List<String> gameIds = const [];
    if (gameIdsRaw is List) {
      gameIds = [for (final x in gameIdsRaw) x.toString()];
    } else if (gameIdsRaw is String && gameIdsRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(gameIdsRaw) as List;
        gameIds = [for (final x in decoded) x.toString()];
      } catch (_) {}
    }
    await _db.delete(
      'day_session_games',
      where: 'day_session_id = ?',
      whereArgs: [id],
    );
    var seq = 1;
    for (final sid in gameIds) {
      if (sid.isEmpty) continue;
      await _db.insert(
        'day_session_games',
        {
          'day_session_id': id,
          'session_id': sid,
          'seq': seq++,
          'created_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    _gameRepo.notifyChanged();
  }
}

/// 一組可合併成全日局嘅同日同圈子獨立牌局。
class MergeableDayGroup {
  const MergeableDayGroup({
    required this.date,
    required this.groupId,
    required this.groupName,
    required this.sessionIds,
    required this.sessionTitles,
    this.existingDaySessionId,
    this.existingDaySessionTitle,
  });

  final String date;
  final String groupId;
  final String groupName;
  final List<String> sessionIds;
  final List<String> sessionTitles;
  final String? existingDaySessionId;
  final String? existingDaySessionTitle;
}
