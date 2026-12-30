part of '../api.dart';

/// 全日局（Day Session）雲端儲存與同步（私人，跟帳號同步）。
extension DaySessionRoutes on Api {
  Map<String, dynamic> _daySessionJson(Row r) {
    List<String> gameIds = const [];
    try {
      final decoded = jsonDecode(r['game_ids_json'] as String);
      if (decoded is List) {
        gameIds = [for (final x in decoded) x.toString()];
      }
    } catch (_) {}
    return {
      'id': r['id'],
      'title': r['title'],
      'date': r['date'],
      'groupId': r['group_id'],
      'status': r['status'],
      'playersJson': r['players_json'],
      'hkRulesJson': r['hk_rules_json'],
      'paomaRulesJson': r['paoma_rules_json'],
      'pokerRulesJson': r['poker_rules_json'],
      'enabledModesJson': r['enabled_modes_json'],
      'gameIds': gameIds,
      'createdAt': r['created_at'],
      'settledAt': r['settled_at'],
      'updatedAt': r['updated_at'],
      'deletedAt': r['deleted_at'],
    };
  }

  Future<Response> _listDaySessions(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final rows = db.select(
      'SELECT * FROM day_sessions WHERE owner_id = ? ORDER BY updated_at DESC',
      [uid],
    );
    return _json({
      'daySessions': [for (final r in rows) _daySessionJson(r)],
    });
  }

  Future<Response> _putDaySession(Request request, String id) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(id)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final (body, bodyErr) = await _readJsonBody(request);
    if (bodyErr != null) return bodyErr;
    final title = (body!['title'] as String?)?.trim() ?? '';
    if (title.isEmpty || title.length > 80) {
      return _json({'error': '標題要 1–80 字'}, status: 400);
    }
    final date = (body['date'] as String?)?.trim() ?? '';
    if (date.isEmpty || date.length > 16) {
      return _json({'error': '日期無效'}, status: 400);
    }
    final groupIdRaw = (body['groupId'] as String?)?.trim();
    final groupId = (groupIdRaw == null || groupIdRaw.isEmpty) ? null : groupIdRaw;
    if (groupId != null && !Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '圈子 id 無效'}, status: 400);
    }
    final status = (body['status'] as String?)?.trim() == 'settled'
        ? 'settled'
        : 'active';

    String? asJsonStr(Object? raw, {bool expectList = false}) {
      String s;
      if (raw is String) {
        s = raw;
      } else if (expectList && raw is List) {
        s = jsonEncode(raw);
      } else if (!expectList && raw is Map) {
        s = jsonEncode(raw);
      } else {
        return null;
      }
      if (s.isEmpty || s.length > 16000) return null;
      try {
        final decoded = jsonDecode(s);
        if (expectList && decoded is! List) return null;
        if (!expectList && decoded is! Map) return null;
      } catch (_) {
        return null;
      }
      return s;
    }

    final playersJson = asJsonStr(body['playersJson'], expectList: true);
    final hkRulesJson = asJsonStr(body['hkRulesJson']);
    final paomaRulesJson = asJsonStr(body['paomaRulesJson']);
    final pokerRulesJson = asJsonStr(body['pokerRulesJson']);
    final enabledModesJson =
        asJsonStr(body['enabledModesJson'], expectList: true);
    if (playersJson == null ||
        hkRulesJson == null ||
        paomaRulesJson == null ||
        pokerRulesJson == null ||
        enabledModesJson == null) {
      return _json({'error': '全日局資料格式無效'}, status: 400);
    }

    final rawGameIds = body['gameIds'] ?? body['gameIdsJson'];
    List<dynamic> decodedGameIds = const [];
    if (rawGameIds is List) {
      decodedGameIds = rawGameIds;
    } else if (rawGameIds is String && rawGameIds.trim().isNotEmpty) {
      try {
        final d = jsonDecode(rawGameIds);
        if (d is List) decodedGameIds = d;
      } catch (_) {}
    }
    final gameIds = <String>[];
    for (final x in decodedGameIds) {
      final sid = x.toString().trim();
      if (sid.isNotEmpty && Api._idPattern.hasMatch(sid) && !gameIds.contains(sid)) {
        gameIds.add(sid);
      }
    }
    if (gameIds.length > 200) {
      return _json({'error': '子場數目過多'}, status: 400);
    }

    final now = _clock().millisecondsSinceEpoch;
    final createdAt = (body['createdAt'] as num?)?.toInt() ?? now;
    final settledAt = (body['settledAt'] as num?)?.toInt();
    final updatedAt = (body['updatedAt'] as num?)?.toInt() ?? now;

    final existing = db.select(
      'SELECT owner_id, updated_at, deleted_at FROM day_sessions WHERE id = ?',
      [id],
    );
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['owner_id'] != uid) {
        return _json({'error': '唔係你嘅全日局', 'code': 'NOT_OWNER'}, status: 403);
      }
      final remoteUpdated = row['updated_at'] as int;
      if (updatedAt < remoteUpdated && row['deleted_at'] == null) {
        return _json(_daySessionJson(
            db.select('SELECT * FROM day_sessions WHERE id = ?', [id]).first));
      }
    }

    db.execute(
      'INSERT INTO day_sessions ('
      'id, owner_id, title, date, group_id, status, '
      'players_json, hk_rules_json, paoma_rules_json, poker_rules_json, '
      'enabled_modes_json, game_ids_json, created_at, settled_at, updated_at, deleted_at'
      ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) '
      'ON CONFLICT(id) DO UPDATE SET '
      'title = excluded.title, '
      'date = excluded.date, '
      'group_id = excluded.group_id, '
      'status = excluded.status, '
      'players_json = excluded.players_json, '
      'hk_rules_json = excluded.hk_rules_json, '
      'paoma_rules_json = excluded.paoma_rules_json, '
      'poker_rules_json = excluded.poker_rules_json, '
      'enabled_modes_json = excluded.enabled_modes_json, '
      'game_ids_json = excluded.game_ids_json, '
      'settled_at = excluded.settled_at, '
      'updated_at = excluded.updated_at, '
      'deleted_at = NULL',
      [
        id,
        uid,
        title,
        date,
        groupId,
        status,
        playersJson,
        hkRulesJson,
        paomaRulesJson,
        pokerRulesJson,
        enabledModesJson,
        jsonEncode(gameIds),
        createdAt,
        settledAt,
        updatedAt,
      ],
    );
    return _json(_daySessionJson(
        db.select('SELECT * FROM day_sessions WHERE id = ?', [id]).first));
  }

  Future<Response> _deleteDaySession(Request request, String id) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(id)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id FROM day_sessions WHERE id = ?',
      [id],
    );
    if (rows.isEmpty) return _json({'deleted': true});
    if (rows.first['owner_id'] != uid) {
      return _json({'error': '唔係你嘅全日局', 'code': 'NOT_OWNER'}, status: 403);
    }
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      'UPDATE day_sessions SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
    return _json({'deleted': true, 'id': id, 'updatedAt': now});
  }
}
