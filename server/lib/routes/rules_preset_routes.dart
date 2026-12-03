part of '../api.dart';

/// 用戶自訂快捷玩法（私人，跟帳號同步）。
extension RulesPresetRoutes on Api {
  Map<String, dynamic> _rulesPresetJson(Row r) => {
        'id': r['id'],
        'name': r['name'],
        'rulesJson': r['rules_json'],
        'updatedAt': r['updated_at'],
        'deletedAt': r['deleted_at'],
      };

  Future<Response> _listRulesPresets(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final rows = db.select(
      'SELECT * FROM rules_presets WHERE owner_id = ? ORDER BY updated_at DESC',
      [uid],
    );
    return _json({
      'presets': [for (final r in rows) _rulesPresetJson(r)],
    });
  }

  Future<Response> _putRulesPreset(Request request, String id) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(id)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final name = (body['name'] as String?)?.trim() ?? '';
    if (name.isEmpty || name.length > 40) {
      return _json({'error': '名稱要 1–40 字'}, status: 400);
    }
    final rulesRaw = body['rulesJson'];
    String rulesStr;
    if (rulesRaw is String) {
      rulesStr = rulesRaw;
    } else if (rulesRaw is Map) {
      rulesStr = jsonEncode(rulesRaw);
    } else {
      return _json({'error': '玩法無效'}, status: 400);
    }
    if (rulesStr.isEmpty || rulesStr.length > 4000) {
      return _json({'error': '玩法太大'}, status: 400);
    }
    // 驗證係合法 JSON map
    try {
      final decoded = jsonDecode(rulesStr);
      if (decoded is! Map) {
        return _json({'error': '玩法無效'}, status: 400);
      }
    } catch (_) {
      return _json({'error': '玩法無效'}, status: 400);
    }
    final updatedAt = (body['updatedAt'] as num?)?.toInt() ??
        _clock().millisecondsSinceEpoch;

    final existing = db.select(
      'SELECT owner_id, updated_at, deleted_at FROM rules_presets WHERE id = ?',
      [id],
    );
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['owner_id'] != uid) {
        return _json({'error': '唔係你嘅玩法', 'code': 'NOT_OWNER'}, status: 403);
      }
      final remoteUpdated = row['updated_at'] as int;
      if (updatedAt < remoteUpdated && row['deleted_at'] == null) {
        return _json(_rulesPresetJson(
            db.select('SELECT * FROM rules_presets WHERE id = ?', [id]).first));
      }
    }

    db.execute(
      'INSERT INTO rules_presets (id, owner_id, name, rules_json, updated_at, deleted_at) '
      'VALUES (?, ?, ?, ?, ?, NULL) '
      'ON CONFLICT(id) DO UPDATE SET '
      'name = excluded.name, rules_json = excluded.rules_json, '
      'updated_at = excluded.updated_at, deleted_at = NULL',
      [id, uid, name, rulesStr, updatedAt],
    );
    return _json(_rulesPresetJson(
        db.select('SELECT * FROM rules_presets WHERE id = ?', [id]).first));
  }

  Future<Response> _deleteRulesPreset(Request request, String id) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(id)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id FROM rules_presets WHERE id = ?',
      [id],
    );
    if (rows.isEmpty) return _json({'deleted': true});
    if (rows.first['owner_id'] != uid) {
      return _json({'error': '唔係你嘅玩法', 'code': 'NOT_OWNER'}, status: 403);
    }
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      'UPDATE rules_presets SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
    return _json({'deleted': true, 'id': id, 'updatedAt': now});
  }

  void _purgeOwnedRulesPresets(String uid) {
    db.execute('DELETE FROM rules_presets WHERE owner_id = ?', [uid]);
  }
}
