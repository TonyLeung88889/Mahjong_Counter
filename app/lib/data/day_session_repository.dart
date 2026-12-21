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
    });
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

  /// 在全日局內直接開一場指定模式的新場（清章／跑馬仔／德州撲克）並自動綁定，
  /// 同時繼承全日局所屬圈子（groupId），確保計入好友對帳與圈子戰績。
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
      },
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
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
    return session;
  }

  /// 將已存在的牌局關聯至全日局。
  Future<void> linkGame(String daySessionId, String sessionId) async {
    final seqRows = await _db.rawQuery(
      'SELECT COALESCE(MAX(seq), 0) AS m FROM day_session_games WHERE day_session_id = ?',
      [daySessionId],
    );
    final nextSeq = ((seqRows.first['m'] as num?)?.toInt() ?? 0) + 1;
    await _db.insert(
      'day_session_games',
      {
        'day_session_id': daySessionId,
        'session_id': sessionId,
        'seq': nextSeq,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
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
    await _db.update(
      'day_sessions',
      values,
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
  }

  /// 結算整個全日局：
  /// 自動將所有尚未找數的子場呼叫 [GameRepository.settleSession]，
  /// 確保每一場全日局都正式寫入 `pair_balances`、`pair_game_balances`、
  /// 個人檔戰績、好友對帳、圈子戰績及雲端同步佇列（已找數場次唔會重複寫入）。
  Future<void> settleDay(String daySessionId) async {
    final day = await load(daySessionId);
    if (day != null) {
      for (final g in day.games) {
        if (!g.isSettled) {
          await _gameRepo.settleSession(g);
        }
      }
    }
    await _db.update(
      'day_sessions',
      {
        'status': DaySessionStatus.settled.name,
        'settled_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [daySessionId],
    );
  }

  /// 解除單場牌局與全日局的關聯（唔刪底層牌局）。
  Future<void> unlinkGame(String daySessionId, String sessionId) async {
    await _db.delete(
      'day_session_games',
      where: 'day_session_id = ? AND session_id = ?',
      whereArgs: [daySessionId, sessionId],
    );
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
    return DaySession(
      id: id,
      title: r['title'] as String,
      date: r['date'] as String,
      players: players,
      groupId: sanitizeGroupId(r['group_id'] as String?),
      status: DaySessionStatus.values.firstWhere(
        (e) => e.name == r['status'],
        orElse: () => DaySessionStatus.active,
      ),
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
      settledAt: r['settled_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(r['settled_at'] as int),
    );
  }
}
