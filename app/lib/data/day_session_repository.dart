import 'dart:convert';

import 'package:scoring/scoring.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'app_database.dart';
import 'game_repository.dart';

/// 獨立解耦的全日局資料庫存取層：以組合方式呼叫 [GameRepository]，
/// 避免令 `game_repository.dart` 繼續膨脹。
class DaySessionRepository {
  DaySessionRepository(this._appDb, this._gameRepo);

  final AppDatabase _appDb;
  final GameRepository _gameRepo;
  static const _uuid = Uuid();

  Database get _db => _appDb.db;

  /// 建立新的全日局（預設啟用清章、跑馬仔、德州撲克三種模式）。
  Future<DaySession> create({
    required String title,
    required String date,
    required List<Player> players,
    RuleSet? hkRules,
    RuleSet? paomaRules,
    RuleSet? pokerRules,
    List<GameMode> enabledModes = const [
      GameMode.hongKong,
      GameMode.paoma,
      GameMode.poker,
    ],
  }) async {
    final cleanPlayers = [
      for (final p in players)
        Player(id: p.id, name: sanitizePlayerName(p.name)),
    ];
    final day = DaySession(
      id: _uuid.v4(),
      title: sanitizeTitle(title.isEmpty ? '今日全日局' : title),
      date: sanitizeSingleLine(date, maxLength: 16),
      players: cleanPlayers,
      hkRules: hkRules ?? RuleSet.hongKongFull,
      paomaRules: paomaRules ?? RuleSet.paomaDefault,
      pokerRules: pokerRules ?? RuleSet.pokerDefault,
      enabledModes: enabledModes,
    );
    await _db.insert('day_sessions', {
      'id': day.id,
      'title': day.title,
      'date': day.date,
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

  /// 在全日局內直接開一場指定模式的新場（清章／跑馬仔／德州撲克）並自動綁定。
  Future<GameSession> startGameInDay({
    required DaySession day,
    required GameMode mode,
    required List<Player> seatedPlayers,
    RuleSet? rulesOverride,
    String? titleOverride,
  }) async {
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
      rules: rules,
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

  /// 結算整個全日局。
  Future<void> settleDay(String daySessionId) async {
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

  /// 刪除全日局容器（保留底層子場紀錄）。
  Future<void> deleteDay(String daySessionId) async {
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
