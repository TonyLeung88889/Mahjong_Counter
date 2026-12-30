part of '../api.dart';

/// 好友分類／圈子雲端同步（guild：成員可互見；擁有者改設定；跨 App／網頁／多機）。
extension GroupRoutes on Api {
  Directory get _groupIconDir {
    final d = Directory('${avatarDir.path}/groups');
    d.createSync(recursive: true);
    return d;
  }

  File _groupIconFile(String groupId, String ext) =>
      File('${_groupIconDir.path}/$groupId.$ext');

  void _removeGroupIconFiles(String groupId) {
    for (final ext in ['jpg', 'png']) {
      final f = _groupIconFile(groupId, ext);
      if (f.existsSync()) f.deleteSync();
    }
  }

  bool _isGroupMember(String groupId, String uid, {String? ownerId}) {
    if (ownerId != null && ownerId == uid) return true;
    return db
        .select(
          'SELECT 1 FROM friend_group_members WHERE group_id = ? AND member_user_id = ?',
          [groupId, uid],
        )
        .isNotEmpty;
  }

  /// 圈子 JSON（viewer 必須係擁有者或成員）。含成員名單方便 guild 互見。
  Map<String, dynamic> _groupJson(String groupId, String viewerId) {
    final rows = db.select(
      'SELECT * FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (rows.isEmpty) return {};
    final r = rows.first;
    final ownerId = r['owner_id'] as String;
    if (!_isGroupMember(groupId, viewerId, ownerId: ownerId)) return {};
    final members = db.select(
      'SELECT m.member_user_id, u.username, u.display_name '
      'FROM friend_group_members m '
      'LEFT JOIN users u ON u.id = m.member_user_id '
      'WHERE m.group_id = ? ORDER BY u.username COLLATE NOCASE',
      [groupId],
    );
    final owner = db.select(
      'SELECT username, display_name FROM users WHERE id = ?',
      [ownerId],
    ).firstOrNull;
    return {
      'id': r['id'],
      'name': r['name'],
      'ownerId': ownerId,
      'owner': owner?['username'],
      'ownerDisplayName': owner?['display_name'],
      'iAmOwner': ownerId == viewerId,
      'iconVersion': r['icon_version'],
      'updatedAt': r['updated_at'],
      'deletedAt': r['deleted_at'],
      'memberIds': [for (final m in members) m['member_user_id']],
      'members': [
        for (final m in members)
          {
            'id': m['member_user_id'],
            'username': m['username'],
            'displayName': m['display_name'],
          },
      ],
      if (r['rules_json'] != null) 'rulesJson': r['rules_json'],
    };
  }

  /// 列出我擁有或加入嘅圈子（guild；包括 tombstone 方便跟刪）。
  Future<Response> _listGroups(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final rows = db.select(
      'SELECT DISTINCT g.id FROM friend_groups g '
      'LEFT JOIN friend_group_members m ON m.group_id = g.id '
      'WHERE g.owner_id = ?1 OR m.member_user_id = ?1 '
      'ORDER BY g.updated_at DESC',
      [uid],
    );
    return _json({
      'groups': [
        for (final r in rows) _groupJson(r['id'] as String, uid),
      ],
    });
  }

  /// 建立／更新分類（client 帶 UUID id；成員只存對方帳號 id）。
  Future<Response> _putGroup(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final (body, bodyErr) = await _readJsonBody(request);
    if (bodyErr != null) return bodyErr;
    final name = sanitizeSingleLine(body!['name'] as String? ?? '', maxLength: 40);
    if (name.isEmpty) {
      return _json({'error': '名稱要 1–40 字'}, status: 400);
    }
    final updatedAt = (body['updatedAt'] as num?)?.toInt() ??
        _clock().millisecondsSinceEpoch;
    final memberIds = <String>{uid}; // 開分類嘅人一定係成員
    for (final m in (body['memberIds'] as List? ?? const [])) {
      final id = m?.toString() ?? '';
      if (!Api._idPattern.hasMatch(id)) {
        return _json({'error': '成員 id 無效'}, status: 400);
      }
      memberIds.add(id);
    }
    if (memberIds.length > 200) {
      return _json({'error': '成員太多'}, status: 400);
    }

    final existing = db.select(
      'SELECT owner_id, deleted_at, updated_at, icon_version, rules_json '
      'FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['owner_id'] != uid) {
        return _json({'error': '唔係你嘅分類', 'code': 'NOT_OWNER'}, status: 403);
      }
      // 其他機較新就唔覆蓋（避免舊機覆寫）
      final remoteUpdated = row['updated_at'] as int;
      if (updatedAt < remoteUpdated && row['deleted_at'] == null) {
        return _json(_groupJson(groupId, uid));
      }
    }

    db.execute('BEGIN');
    try {
      final hasRules = body.containsKey('rulesJson');
      String? rulesStr;
      if (hasRules) {
        final rulesJson = body['rulesJson'];
        if (rulesJson == null) {
          rulesStr = null;
        } else if (rulesJson is String) {
          rulesStr = rulesJson;
        } else if (rulesJson is Map) {
          rulesStr = jsonEncode(rulesJson);
        } else {
          db.execute('ROLLBACK');
          return _json({'error': '預設玩法無效'}, status: 400);
        }
        if (rulesStr != null && rulesStr.length > 4000) {
          db.execute('ROLLBACK');
          return _json({'error': '預設玩法太大'}, status: 400);
        }
      } else if (existing.isNotEmpty) {
        rulesStr = existing.first['rules_json'] as String?;
      }
      db.execute(
        'INSERT INTO friend_groups (id, owner_id, name, icon_version, updated_at, deleted_at, rules_json) '
        'VALUES (?, ?, ?, ?, ?, NULL, ?) '
        'ON CONFLICT(id) DO UPDATE SET '
        'name = excluded.name, updated_at = excluded.updated_at, deleted_at = NULL, '
        'rules_json = excluded.rules_json',
        [
          groupId,
          uid,
          name,
          existing.isEmpty ? null : existing.first['icon_version'],
          updatedAt,
          rulesStr,
        ],
      );
      db.execute(
        'DELETE FROM friend_group_members WHERE group_id = ?',
        [groupId],
      );
      for (final mid in memberIds) {
        // 只接受存在嘅用戶（唔一定要係好友，方便舊資料；App 通常只傳好友）
        final ok = db.select('SELECT 1 FROM users WHERE id = ? AND deleted_at IS NULL', [mid]);
        if (ok.isEmpty) continue;
        db.execute(
          'INSERT OR IGNORE INTO friend_group_members (group_id, member_user_id) '
          'VALUES (?, ?)',
          [groupId, mid],
        );
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return _json(_groupJson(groupId, uid));
  }

  Future<Response> _deleteGroup(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (rows.isEmpty) return _json({'deleted': true});
    if (rows.first['owner_id'] != uid) {
      return _json({'error': '唔係你嘅分類', 'code': 'NOT_OWNER'}, status: 403);
    }
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      'UPDATE friend_groups SET deleted_at = ?, updated_at = ?, name = name '
      'WHERE id = ?',
      [now, now, groupId],
    );
    // 保留成員關係，等成員機經 list 收到 deletedAt tombstone。
    _removeGroupIconFiles(groupId);
    db.execute(
      'UPDATE friend_groups SET icon_version = NULL WHERE id = ?',
      [groupId],
    );
    return _json({'deleted': true, 'id': groupId, 'updatedAt': now});
  }

  Future<Response> _uploadGroupIcon(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id, deleted_at FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (rows.isEmpty || rows.first['deleted_at'] != null) {
      return _json({'error': '搵唔到分類'}, status: 404);
    }
    if (rows.first['owner_id'] != uid) {
      return _json({'error': '唔係你嘅分類', 'code': 'NOT_OWNER'}, status: 403);
    }
    final bytes = await _readLimited(request, maxAvatarBytes);
    if (bytes == null) {
      return _json({'error': '相太大，最多 512 KB'}, status: 413);
    }
    final ext = Api.imageType(bytes);
    if (ext == null) {
      return _json({'error': '只接受 JPEG 或 PNG'}, status: 415);
    }
    _removeGroupIconFiles(groupId);
    final tmp = File('${_groupIconDir.path}/.$groupId.tmp');
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(_groupIconFile(groupId, ext).path);
    final ver = _clock().millisecondsSinceEpoch;
    db.execute(
      'UPDATE friend_groups SET icon_version = ?, updated_at = ? WHERE id = ?',
      [ver, ver, groupId],
    );
    return _json(_groupJson(groupId, uid));
  }

  Future<Response> _deleteGroupIcon(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (rows.isEmpty) return _json({'error': '搵唔到分類'}, status: 404);
    if (rows.first['owner_id'] != uid) {
      return _json({'error': '唔係你嘅分類', 'code': 'NOT_OWNER'}, status: 403);
    }
    _removeGroupIconFiles(groupId);
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      'UPDATE friend_groups SET icon_version = NULL, updated_at = ? WHERE id = ?',
      [now, groupId],
    );
    return _json(_groupJson(groupId, uid));
  }

  Future<Response> _getGroupIcon(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id, deleted_at FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (rows.isEmpty || rows.first['deleted_at'] != null) {
      return _json({'error': '冇圖示'}, status: 404);
    }
    final ownerId = rows.first['owner_id'] as String;
    if (!_isGroupMember(groupId, uid, ownerId: ownerId)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
    }
    for (final ext in ['jpg', 'png']) {
      final f = _groupIconFile(groupId, ext);
      if (f.existsSync()) {
        return Response.ok(
          f.readAsBytesSync(),
          headers: {
            'content-type': ext == 'jpg' ? 'image/jpeg' : 'image/png',
            'cache-control': 'private, max-age=300',
          },
        );
      }
    }
    return _json({'error': '冇圖示'}, status: 404);
  }


  // ---------- guild 聊天室 ----------

  Future<Response> _listGroupMessages(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final g = db.select(
      'SELECT owner_id, deleted_at FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (g.isEmpty || g.first['deleted_at'] != null) {
      return _json({'error': '搵唔到分類'}, status: 404);
    }
    if (!_isGroupMember(groupId, uid, ownerId: g.first['owner_id'] as String)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
    }
    final after = int.tryParse(request.url.queryParameters['after'] ?? '') ?? 0;
    final limitRaw = int.tryParse(request.url.queryParameters['limit'] ?? '50') ?? 50;
    final limit = limitRaw.clamp(1, 100);
    final blocked = _blockedEither(uid);
    final rows = db.select(
      'SELECT m.id, m.author_id, m.body, m.created_at, '
      'u.username, u.display_name '
      'FROM friend_group_messages m '
      'LEFT JOIN users u ON u.id = m.author_id '
      'WHERE m.group_id = ? AND m.created_at > ? '
      'ORDER BY m.created_at ASC LIMIT ?',
      [groupId, after, limit],
    );
    return _json({
      'messages': [
        for (final r in rows)
          if (!blocked.contains(r['author_id'] as String?))
            {
              'id': r['id'],
              'authorId': r['author_id'],
              'username': r['username'],
              'displayName': r['display_name'],
              'body': r['body'],
              'createdAt': r['created_at'],
            },
      ],
    });
  }

  Future<Response> _postGroupMessage(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final g = db.select(
      'SELECT owner_id, deleted_at FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (g.isEmpty || g.first['deleted_at'] != null) {
      return _json({'error': '搵唔到分類'}, status: 404);
    }
    if (!_isGroupMember(groupId, uid, ownerId: g.first['owner_id'] as String)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
    }
    final (body, bodyErr) = await _readJsonBody(request);
    if (bodyErr != null) return bodyErr;
    final text = sanitizeMultiline(body!['body'] as String? ?? '', maxLength: 500);
    if (text.isEmpty) {
      return _json({'error': '訊息要 1–500 字'}, status: 400);
    }
    final id = (body['id'] as String?)?.trim();
    final msgId = (id != null && Api._idPattern.hasMatch(id))
        ? id
        : '${_clock().microsecondsSinceEpoch}-$uid';
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      'INSERT OR IGNORE INTO friend_group_messages '
      '(id, group_id, author_id, body, created_at) VALUES (?, ?, ?, ?, ?)',
      [msgId, groupId, uid, text, now],
    );
    final row = db.select(
      'SELECT m.id, m.author_id, m.body, m.created_at, '
      'u.username, u.display_name '
      'FROM friend_group_messages m '
      'LEFT JOIN users u ON u.id = m.author_id '
      'WHERE m.id = ?',
      [msgId],
    ).first;
    return _json({
      'id': row['id'],
      'authorId': row['author_id'],
      'username': row['username'],
      'displayName': row['display_name'],
      'body': row['body'],
      'createdAt': row['created_at'],
    });
  }

  Future<Response> _deleteGroupMessage(
      Request request, String groupId, String msgId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId) ||
        msgId.isEmpty ||
        msgId.length > 100) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final g = db.select(
      'SELECT owner_id, deleted_at FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (g.isEmpty || g.first['deleted_at'] != null) {
      return _json({'error': '搵唔到分類'}, status: 404);
    }
    final ownerId = g.first['owner_id'] as String;
    if (!_isGroupMember(groupId, uid, ownerId: ownerId)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
    }
    final rows = db.select(
      'SELECT author_id FROM friend_group_messages WHERE id = ? AND group_id = ?',
      [msgId, groupId],
    );
    if (rows.isEmpty) {
      return _json({'error': '搵唔到訊息'}, status: 404);
    }
    final authorId = rows.first['author_id'] as String?;
    if (authorId != uid && ownerId != uid) {
      return _json(
        {'error': '只有發送者或圈主可以刪除訊息', 'code': 'FORBIDDEN'},
        status: 403,
      );
    }
    db.execute(
      'DELETE FROM friend_group_messages WHERE id = ? AND group_id = ?',
      [msgId, groupId],
    );
    return _json({'deleted': true, 'id': msgId});
  }

  // ---------- guild 共享快捷玩法 ----------

  Map<String, dynamic> _groupPresetJson(Row r) => {
        'id': r['id'],
        'groupId': r['group_id'],
        'name': r['name'],
        'rulesJson': r['rules_json'],
        'updatedAt': r['updated_at'],
        'deletedAt': r['deleted_at'],
        'createdBy': r['created_by'],
      };

  Future<Response> _listGroupPresets(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final g = db.select(
      'SELECT owner_id, deleted_at FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (g.isEmpty || g.first['deleted_at'] != null) {
      return _json({'error': '搵唔到分類'}, status: 404);
    }
    if (!_isGroupMember(groupId, uid, ownerId: g.first['owner_id'] as String)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
    }
    final rows = db.select(
      'SELECT * FROM friend_group_presets WHERE group_id = ? '
      'ORDER BY updated_at DESC',
      [groupId],
    );
    return _json({
      'presets': [for (final r in rows) _groupPresetJson(r)],
    });
  }

  Future<Response> _putGroupPreset(
      Request request, String groupId, String presetId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId) ||
        !Api._idPattern.hasMatch(presetId)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final g = db.select(
      'SELECT owner_id, deleted_at FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (g.isEmpty || g.first['deleted_at'] != null) {
      return _json({'error': '搵唔到分類'}, status: 404);
    }
    if (!_isGroupMember(groupId, uid, ownerId: g.first['owner_id'] as String)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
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
    try {
      if (jsonDecode(rulesStr) is! Map) {
        return _json({'error': '玩法無效'}, status: 400);
      }
    } catch (_) {
      return _json({'error': '玩法無效'}, status: 400);
    }
    final updatedAt = (body['updatedAt'] as num?)?.toInt() ??
        _clock().millisecondsSinceEpoch;
    final existing = db.select(
      'SELECT group_id, updated_at, deleted_at FROM friend_group_presets WHERE id = ?',
      [presetId],
    );
    if (existing.isNotEmpty) {
      if (existing.first['group_id'] != groupId) {
        return _json({'error': '唔係呢個圈子嘅玩法', 'code': 'NOT_OWNER'},
            status: 403);
      }
      final remoteUpdated = existing.first['updated_at'] as int;
      if (updatedAt < remoteUpdated && existing.first['deleted_at'] == null) {
        return _json(_groupPresetJson(db
            .select('SELECT * FROM friend_group_presets WHERE id = ?',
                [presetId]).first));
      }
    }
    final count = db.select(
      'SELECT COUNT(*) AS n FROM friend_group_presets '
      'WHERE group_id = ? AND deleted_at IS NULL AND id != ?',
      [groupId, presetId],
    ).first['n'] as int;
    if (count >= 30) {
      return _json({'error': '共享快捷太多'}, status: 400);
    }
    db.execute(
      'INSERT INTO friend_group_presets '
      '(id, group_id, name, rules_json, updated_at, deleted_at, created_by) '
      'VALUES (?, ?, ?, ?, ?, NULL, ?) '
      'ON CONFLICT(id) DO UPDATE SET '
      'name = excluded.name, rules_json = excluded.rules_json, '
      'updated_at = excluded.updated_at, deleted_at = NULL',
      [presetId, groupId, name, rulesStr, updatedAt, uid],
    );
    return _json(_groupPresetJson(db
        .select('SELECT * FROM friend_group_presets WHERE id = ?', [presetId])
        .first));
  }

  Future<Response> _deleteGroupPreset(
      Request request, String groupId, String presetId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId) ||
        !Api._idPattern.hasMatch(presetId)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final g = db.select(
      'SELECT owner_id FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (g.isEmpty) return _json({'deleted': true});
    if (!_isGroupMember(groupId, uid, ownerId: g.first['owner_id'] as String)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
    }
    final rows = db.select(
      'SELECT group_id FROM friend_group_presets WHERE id = ?',
      [presetId],
    );
    if (rows.isEmpty) return _json({'deleted': true});
    if (rows.first['group_id'] != groupId) {
      return _json({'error': '唔係呢個圈子嘅玩法'}, status: 403);
    }
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      'UPDATE friend_group_presets SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, presetId],
    );
    return _json({'deleted': true, 'id': presetId, 'updatedAt': now});
  }

  // ---------- guild 統計（總場數 + 成員輸贏；含按年／按月分組）----------

  Future<Response> _groupStats(Request request, String groupId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(groupId)) {
      return _json({'error': '分類 id 無效'}, status: 400);
    }
    final g = db.select(
      'SELECT owner_id, deleted_at, name FROM friend_groups WHERE id = ?',
      [groupId],
    );
    if (g.isEmpty || g.first['deleted_at'] != null) {
      return _json({'error': '搵唔到分類'}, status: 404);
    }
    final ownerId = g.first['owner_id'] as String;
    if (!_isGroupMember(groupId, uid, ownerId: ownerId)) {
      return _json({'error': '唔係成員', 'code': 'NOT_MEMBER'}, status: 403);
    }
    final name = g.first['name'] as String;
    // 預設香港時區（UTC+8 = 480 分鐘），可由客戶端傳 tzOffset（分鐘）覆寫。
    final tzOffsetRaw =
        int.tryParse(request.url.queryParameters['tzOffset'] ?? '') ?? 480;
    final tzOffset = tzOffsetRaw.clamp(-720, 840);
    // 戰績金額 = 每場 players[].net（場淨額）加總，同對帳一樣用場單位，
    // 唔係單鋪流水、亦唔係只計一場。優先 group_id；舊資料退回 group_name。
    final sessions = db.select(
      'SELECT started_at, settled_at, payload FROM game_sessions '
      'WHERE settled_at IS NOT NULL '
      'AND (group_id = ?1 OR (group_id IS NULL AND group_name = ?2))',
      [groupId, name],
    );
    final nets = <String, int>{};
    final games = <String, int>{};
    final localNames = <String, String>{};
    final yearGames = <int, int>{};
    final yearNets = <int, Map<String, int>>{};
    final yearPlayerGames = <int, Map<String, int>>{};
    final monthGames = <String, int>{};
    final monthNets = <String, Map<String, int>>{};
    final monthPlayerGames = <String, Map<String, int>>{};
    final monthMeta = <String, ({int year, int month})>{};
    var total = 0;

    for (final s in sessions) {
      Map<String, dynamic> payload;
      try {
        payload = jsonDecode(s['payload'] as String) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      final players = payload['players'];
      if (players is! List) continue;
      total += 1;

      final ts = (s['started_at'] as num?)?.toInt() ??
          (s['settled_at'] as num?)?.toInt() ??
          (payload['startedAt'] as num?)?.toInt() ??
          (payload['settledAt'] as num?)?.toInt();
      int? year;
      String? monthKey;
      if (ts != null) {
        final dt = DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true)
            .add(Duration(minutes: tzOffset));
        year = dt.year;
        final month = dt.month;
        monthKey =
            '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';
        yearGames[year] = (yearGames[year] ?? 0) + 1;
        yearNets.putIfAbsent(year, () => <String, int>{});
        yearPlayerGames.putIfAbsent(year, () => <String, int>{});
        monthGames[monthKey] = (monthGames[monthKey] ?? 0) + 1;
        monthNets.putIfAbsent(monthKey, () => <String, int>{});
        monthPlayerGames.putIfAbsent(monthKey, () => <String, int>{});
        monthMeta[monthKey] = (year: year, month: month);
      }

      for (final p in players) {
        if (p is! Map) continue;
        // 場淨額（settle 後每人淨輸贏），跨本圈子全部已找數局加總。
        // 同時計入未連結帳號嘅本機／訪客玩家，確保圈子總戰績與年／月榜維持零和。
        final net = p['net'];
        if (net is! num) continue;
        final rawUserId = (p['userId'] as String?)?.trim();
        final String memberKey;
        if (rawUserId != null && rawUserId.isNotEmpty) {
          memberKey = rawUserId;
        } else {
          final rawName = (p['name'] as String?)?.trim() ?? '';
          final rawKey = (p['key'] as String?)?.trim() ?? '';
          final display = rawName.isNotEmpty
              ? rawName
              : (rawKey.isNotEmpty ? rawKey : '本機玩家');
          memberKey =
              'local:${(rawName.isNotEmpty ? rawName : rawKey).toLowerCase()}';
          localNames.putIfAbsent(memberKey, () => display);
        }
        final delta = net.toInt();
        nets[memberKey] = (nets[memberKey] ?? 0) + delta;
        games[memberKey] = (games[memberKey] ?? 0) + 1;
        if (year != null) {
          final yn = yearNets[year]!;
          final yg = yearPlayerGames[year]!;
          yn[memberKey] = (yn[memberKey] ?? 0) + delta;
          yg[memberKey] = (yg[memberKey] ?? 0) + 1;
        }
        if (monthKey != null) {
          final mn = monthNets[monthKey]!;
          final mg = monthPlayerGames[monthKey]!;
          mn[memberKey] = (mn[memberKey] ?? 0) + delta;
          mg[memberKey] = (mg[memberKey] ?? 0) + 1;
        }
      }
    }
    final members = db.select(
      'SELECT m.member_user_id, u.username, u.display_name '
      'FROM friend_group_members m '
      'LEFT JOIN users u ON u.id = m.member_user_id '
      'WHERE m.group_id = ? ORDER BY u.username COLLATE NOCASE',
      [groupId],
    );
    final memberIds = {for (final m in members) m['member_user_id'] as String};
    // 亦顯示打過但唔喺而家成員名單嘅人（含本機／訪客玩家，確保零和）
    for (final id in nets.keys) {
      memberIds.add(id);
    }
    final byId = <String, Map<String, Object?>>{
      for (final m in members)
        m['member_user_id'] as String: {
          'member_user_id': m['member_user_id'],
          'username': m['username'],
          'display_name': m['display_name'],
        },
    };
    for (final id in [...memberIds]) {
      if (!byId.containsKey(id)) {
        if (localNames.containsKey(id)) {
          byId[id] = {
            'member_user_id': id,
            'username': null,
            'display_name': localNames[id],
          };
        } else {
          final u = db.select(
            'SELECT username, display_name FROM users WHERE id = ?',
            [id],
          ).firstOrNull;
          byId[id] = {
            'member_user_id': id,
            'username': u?['username'],
            'display_name': u?['display_name'],
          };
        }
      }
    }

    List<Map<String, dynamic>> buildStandings(
      Iterable<String> ids,
      Map<String, int> netMap,
      Map<String, int> gameMap,
    ) {
      return [
        for (final id in ids)
          {
            'id': id,
            'username': byId[id]?['username'],
            'displayName': byId[id]?['display_name'],
            'net': netMap[id] ?? 0,
            'games': gameMap[id] ?? 0,
            if (localNames.containsKey(id)) 'isLocal': true,
          },
      ]..sort((a, b) {
          final n = (b['net'] as int).compareTo(a['net'] as int);
          if (n != 0) return n;
          final gc = (b['games'] as int).compareTo(a['games'] as int);
          if (gc != 0) return gc;
          final na = ((a['displayName'] as String?)?.isNotEmpty == true
                  ? a['displayName'] as String
                  : (a['username'] as String? ?? ''))
              .toLowerCase();
          final nb = ((b['displayName'] as String?)?.isNotEmpty == true
                  ? b['displayName'] as String
                  : (b['username'] as String? ?? ''))
              .toLowerCase();
          return na.compareTo(nb);
        });
    }

    final standings = buildStandings(memberIds, nets, games);
    final sortedYears = yearGames.keys.toList()..sort((a, b) => b.compareTo(a));
    final byYear = [
      for (final y in sortedYears)
        {
          'year': y,
          'games': yearGames[y] ?? 0,
          'members': buildStandings(
            yearPlayerGames[y]!.keys,
            yearNets[y]!,
            yearPlayerGames[y]!,
          ),
        },
    ];
    final sortedMonths = monthGames.keys.toList()
      ..sort((a, b) => b.compareTo(a));
    final byMonth = [
      for (final k in sortedMonths)
        {
          'key': k,
          'year': monthMeta[k]!.year,
          'month': monthMeta[k]!.month,
          'games': monthGames[k] ?? 0,
          'members': buildStandings(
            monthPlayerGames[k]!.keys,
            monthNets[k]!,
            monthPlayerGames[k]!,
          ),
        },
    ];
    return _json({
      'groupId': groupId,
      'games': total,
      'members': standings,
      'byYear': byYear,
      'byMonth': byMonth,
    });
  }

  /// 刪帳號時清走分類同圖示。
  void _purgeOwnedGroups(String uid) {
    final rows = db.select(
      'SELECT id FROM friend_groups WHERE owner_id = ?',
      [uid],
    );
    for (final r in rows) {
      final id = r['id'] as String;
      db.execute('DELETE FROM friend_group_members WHERE group_id = ?', [id]);
      db.execute('DELETE FROM friend_group_messages WHERE group_id = ?', [id]);
      db.execute('DELETE FROM friend_group_presets WHERE group_id = ?', [id]);
      _removeGroupIconFiles(id);
    }
    db.execute('DELETE FROM friend_groups WHERE owner_id = ?', [uid]);
    db.execute('DELETE FROM friend_group_messages WHERE author_id = ?', [uid]);
  }
}
