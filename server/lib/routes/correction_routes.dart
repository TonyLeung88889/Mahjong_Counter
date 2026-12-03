part of '../api.dart';

/// G-P1-02：已找數更正申請／帳本 audit。
///
/// 圈子「owner／admin」= [friend_groups.owner_id]（成員表無 role 欄）。
/// 群組對帳淨額由 settled sessions 嘅 players[].net 即時加總，approve 更新
/// payload 後自動反映，唔使另寫 balance 表。
extension CorrectionRoutes on Api {
  bool _isSessionMember(String sessionId, String uid) => db
      .select(
        'SELECT 1 FROM session_members WHERE session_id = ? AND user_id = ?',
        [sessionId, uid],
      )
      .isNotEmpty;

  /// 場內成員，或該場所屬圈子嘅 owner（PM：owner／admin）。
  bool _canViewSessionLedger(String sessionId, String uid,
      {String? groupId}) {
    if (_isSessionMember(sessionId, uid)) return true;
    final gid = groupId;
    if (gid == null || gid.isEmpty) return false;
    final g = db.select(
      'SELECT owner_id FROM friend_groups WHERE id = ? AND deleted_at IS NULL',
      [gid],
    );
    return g.isNotEmpty && g.first['owner_id'] == uid;
  }

  /// decide：其他參與者，或圈子 owner；唔可以自己批自己。
  bool _canDecideCorrection({
    required String sessionId,
    required String uid,
    required String requesterId,
    String? groupId,
  }) {
    if (uid == requesterId) return false;
    if (_isSessionMember(sessionId, uid)) return true;
    final gid = groupId;
    if (gid == null || gid.isEmpty) return false;
    final g = db.select(
      'SELECT owner_id FROM friend_groups WHERE id = ? AND deleted_at IS NULL',
      [gid],
    );
    return g.isNotEmpty && g.first['owner_id'] == uid;
  }

  void _writeSessionAudit({
    required String sessionId,
    required String who,
    required String action,
    Object? before,
    Object? after,
  }) {
    db.execute(
      'INSERT INTO session_audit (session_id, who, action, before_json, '
      'after_json, at) VALUES (?, ?, ?, ?, ?, ?)',
      [
        sessionId,
        who,
        action,
        before == null ? null : jsonEncode(before),
        after == null ? null : jsonEncode(after),
        _clock().millisecondsSinceEpoch,
      ],
    );
  }

  Map<String, dynamic> _correctionJson(Row r) {
    final proposed = jsonDecode(r['proposed_payload'] as String);
    return {
      'id': r['id'],
      'sessionId': r['session_id'],
      'requesterId': r['requester_id'],
      'status': r['status'],
      'reason': r['reason'],
      'proposed': proposed,
      'decidedBy': r['decided_by'],
      'decidedAt': r['decided_at'],
      'note': r['decide_note'],
      'createdAt': r['created_at'],
      'updatedAt': r['updated_at'],
    };
  }

  /// 已找數場：players／transfers／game／swaps／settledAt 有變 → 鎖定。
  bool _settledLedgerChanged(
    Map<String, dynamic> oldPayload,
    SessionUpload parsed,
  ) {
    Object canon(Object? v) => jsonEncode(v);
    if (canon(oldPayload['players']) != canon(parsed.payload['players'])) {
      return true;
    }
    if (canon(oldPayload['transfers'] ?? const []) !=
        canon(parsed.payload['transfers'] ?? const [])) {
      return true;
    }
    if (canon(oldPayload['game']) != canon(parsed.payload['game'])) {
      return true;
    }
    if (canon(oldPayload['swaps'] ?? const []) !=
        canon(parsed.payload['swaps'] ?? const [])) {
      return true;
    }
    if (oldPayload['settledAt'] != parsed.settledAt) return true;
    return false;
  }

  /// 提案 players 按 key 合併現有欄（保留 userId／hu 等，除非提案有覆寫）。
  List<Map<String, dynamic>> _mergeProposedPlayers(
    Map<String, dynamic> proposed,
    Map<String, dynamic> basePayload,
  ) {
    final basePlayers = (basePayload['players'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final byKey = {for (final p in basePlayers) p['key'] as String: p};
    final raw = proposed['players'];
    if (raw is! List) return basePlayers;
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final key = m['key'];
      if (key is! String) continue;
      final base = byKey[key];
      if (base != null) {
        out.add({
          ...base,
          ...m,
          // 提案冇帶 userId 就保留原本
          if (!m.containsKey('userId') && base['userId'] != null)
            'userId': base['userId'],
        });
      } else {
        out.add(m);
      }
    }
    return out;
  }

  Map<String, dynamic> _proposedUploadBody(
    Map<String, dynamic> proposed,
    Map<String, dynamic> basePayload, {
    required int startedAt,
    required int settledAt,
    String? title,
    String? groupName,
    String? groupId,
  }) {
    return {
      'title': title ?? basePayload['title'] ?? '牌局',
      if (groupName != null || basePayload['groupName'] != null)
        'groupName': groupName ?? basePayload['groupName'],
      if (groupId != null || basePayload['groupId'] != null)
        'groupId': groupId ?? basePayload['groupId'],
      'startedAt': startedAt,
      'settledAt': settledAt,
      if (basePayload['mode'] != null) 'mode': basePayload['mode'],
      'players': _mergeProposedPlayers(proposed, basePayload),
      'transfers': proposed['transfers'] ?? basePayload['transfers'] ?? const [],
      if (proposed.containsKey('swaps') || basePayload['swaps'] != null)
        'swaps': proposed['swaps'] ?? basePayload['swaps'],
      if (proposed.containsKey('game') || basePayload['game'] != null)
        'game': proposed.containsKey('game')
            ? proposed['game']
            : basePayload['game'],
    };
  }

  /// 驗證 proposed；失敗回 error Response。
  Response? _validateProposed(
    Map<String, dynamic> proposed,
    Map<String, dynamic> basePayload, {
    required int startedAt,
    required int settledAt,
    String? title,
    String? groupName,
    String? groupId,
  }) {
    final body = _proposedUploadBody(
      proposed,
      basePayload,
      startedAt: startedAt,
      settledAt: settledAt,
      title: title,
      groupName: groupName,
      groupId: groupId,
    );
    final parsed = parseSessionUpload(body);
    if (parsed.error != null) {
      final err = parsed.error!;
      if (err.contains('淨額加埋') && err.contains('等於 0')) {
        return _json(
          {'error': err, 'code': 'NET_NOT_ZERO'},
          status: 400,
        );
      }
      return _json({'error': err}, status: 400);
    }
    return null;
  }

  Map<String, dynamic> _cleanProposed(
    Map<String, dynamic> proposed,
    Map<String, dynamic> basePayload, {
    required int startedAt,
    required int settledAt,
    String? title,
    String? groupName,
    String? groupId,
  }) {
    final body = _proposedUploadBody(
      proposed,
      basePayload,
      startedAt: startedAt,
      settledAt: settledAt,
      title: title,
      groupName: groupName,
      groupId: groupId,
    );
    final parsed = parseSessionUpload(body);
    return {
      'players': parsed.payload['players'],
      'transfers': parsed.payload['transfers'],
      if (parsed.payload['swaps'] != null) 'swaps': parsed.payload['swaps'],
      if (parsed.payload['game'] != null) 'game': parsed.payload['game'],
    };
  }

  Future<Response> _createCorrection(Request request, String sessionId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(sessionId)) {
      return _json({'error': '牌局 id 無效'}, status: 400);
    }
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final proposedRaw = body['proposed'];
    if (proposedRaw is! Map<String, dynamic>) {
      return _json({'error': 'proposed 必填'}, status: 400);
    }
    final reason = body['reason'];
    if (reason != null && reason is! String) {
      return _json({'error': 'reason 要係文字'}, status: 400);
    }
    if (reason is String && reason.length > 500) {
      return _json({'error': 'reason 太長'}, status: 400);
    }

    final rows = db.select(
      'SELECT settled_at, payload, title, group_name, group_id, started_at '
      'FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (rows.isEmpty) return _json({'error': '搵唔到'}, status: 404);
    final row = rows.first;
    final settledAt = row['settled_at'] as int?;
    if (settledAt == null) {
      return _json(
        {
          'error': '未找數唔使申請更正，請直接改鋪／Undo',
          'code': 'SESSION_NOT_SETTLED',
        },
        status: 409,
      );
    }
    if (!_isSessionMember(sessionId, uid)) {
      return _json(
        {'error': '只有參與者可以申請更正', 'code': 'NOT_PARTICIPANT'},
        status: 403,
      );
    }
    final pending = db.select(
      "SELECT 1 FROM session_corrections WHERE session_id = ? AND status = 'pending'",
      [sessionId],
    );
    if (pending.isNotEmpty) {
      return _json(
        {'error': '已有待確認更正', 'code': 'CORRECTION_PENDING'},
        status: 409,
      );
    }

    final payload =
        jsonDecode(row['payload'] as String) as Map<String, dynamic>;
    final err = _validateProposed(
      proposedRaw,
      payload,
      startedAt: row['started_at'] as int,
      settledAt: settledAt,
      title: row['title'] as String?,
      groupName: row['group_name'] as String?,
      groupId: row['group_id'] as String?,
    );
    if (err != null) return err;
    final clean = _cleanProposed(
      proposedRaw,
      payload,
      startedAt: row['started_at'] as int,
      settledAt: settledAt,
      title: row['title'] as String?,
      groupName: row['group_name'] as String?,
      groupId: row['group_id'] as String?,
    );

    final now = _clock().millisecondsSinceEpoch;
    final cid = newId();
    db.execute('BEGIN IMMEDIATE');
    try {
      final again = db.select(
        "SELECT 1 FROM session_corrections WHERE session_id = ? AND status = 'pending'",
        [sessionId],
      );
      if (again.isNotEmpty) {
        db.execute('ROLLBACK');
        return _json(
          {'error': '已有待確認更正', 'code': 'CORRECTION_PENDING'},
          status: 409,
        );
      }
      db.execute(
        'INSERT INTO session_corrections '
        '(id, session_id, requester_id, status, reason, proposed_payload, '
        'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          cid,
          sessionId,
          uid,
          'pending',
          reason is String && reason.trim().isNotEmpty ? reason.trim() : null,
          jsonEncode(clean),
          now,
          now,
        ],
      );
      _writeSessionAudit(
        sessionId: sessionId,
        who: uid,
        action: 'correction.request',
        before: {
          'players': payload['players'],
          'transfers': payload['transfers'],
        },
        after: clean,
      );
      db.execute('COMMIT');
    } on SqliteException catch (e) {
      db.execute('ROLLBACK');
      // unique pending index
      if (e.extendedResultCode == 2067 || e.resultCode == 19) {
        return _json(
          {'error': '已有待確認更正', 'code': 'CORRECTION_PENDING'},
          status: 409,
        );
      }
      rethrow;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    final created = db.select(
      'SELECT * FROM session_corrections WHERE id = ?',
      [cid],
    ).first;
    await _notifyCorrectionRequested(
      sessionId: sessionId,
      correctionId: cid,
      requesterId: uid,
      groupId: row['group_id'] as String?,
    );
    return _json(_correctionJson(created), status: 201);
  }

  Future<Response> _listCorrections(Request request, String sessionId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(sessionId)) {
      return _json({'error': '牌局 id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT group_id FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (rows.isEmpty) return _json({'error': '搵唔到'}, status: 404);
    if (!_canViewSessionLedger(sessionId, uid,
        groupId: rows.first['group_id'] as String?)) {
      return _json(
        {'error': '只有參與者可以睇更正', 'code': 'NOT_PARTICIPANT'},
        status: 403,
      );
    }
    final list = db.select(
      'SELECT * FROM session_corrections WHERE session_id = ? '
      'ORDER BY created_at DESC',
      [sessionId],
    );
    return _json({'corrections': [for (final r in list) _correctionJson(r)]});
  }

  Future<Response> _getCorrection(
      Request request, String sessionId, String cid) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(sessionId) || !Api._idPattern.hasMatch(cid)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final sess = db.select(
      'SELECT group_id FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (sess.isEmpty) return _json({'error': '搵唔到'}, status: 404);
    if (!_canViewSessionLedger(sessionId, uid,
        groupId: sess.first['group_id'] as String?)) {
      return _json(
        {'error': '只有參與者可以睇更正', 'code': 'NOT_PARTICIPANT'},
        status: 403,
      );
    }
    final rows = db.select(
      'SELECT * FROM session_corrections WHERE id = ? AND session_id = ?',
      [cid, sessionId],
    );
    if (rows.isEmpty) return _json({'error': '搵唔到更正'}, status: 404);
    return _json(_correctionJson(rows.first));
  }

  Future<Response> _decideCorrection(
      Request request, String sessionId, String cid) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(sessionId) || !Api._idPattern.hasMatch(cid)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final decision = body['decision'];
    if (decision != 'approve' && decision != 'reject') {
      return _json({'error': 'decision 要係 approve 或 reject'}, status: 400);
    }
    final note = body['note'];
    if (note != null && note is! String) {
      return _json({'error': 'note 要係文字'}, status: 400);
    }
    if (note is String && note.length > 500) {
      return _json({'error': 'note 太長'}, status: 400);
    }

    final sess = db.select(
      'SELECT settled_at, payload, title, group_name, group_id, started_at, '
      'updated_at FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (sess.isEmpty) return _json({'error': '搵唔到'}, status: 404);
    final s = sess.first;
    final settledAt = s['settled_at'] as int?;
    if (settledAt == null) {
      return _json(
        {'error': '未找數', 'code': 'SESSION_NOT_SETTLED'},
        status: 409,
      );
    }
    final corrRows = db.select(
      'SELECT * FROM session_corrections WHERE id = ? AND session_id = ?',
      [cid, sessionId],
    );
    if (corrRows.isEmpty) return _json({'error': '搵唔到更正'}, status: 404);
    final corr = corrRows.first;
    if (corr['status'] != 'pending') {
      return _json(
        {'error': '呢單已經處理過', 'code': 'CORRECTION_NOT_PENDING'},
        status: 409,
      );
    }
    final requesterId = corr['requester_id'] as String;
    final groupId = s['group_id'] as String?;
    if (!_canDecideCorrection(
      sessionId: sessionId,
      uid: uid,
      requesterId: requesterId,
      groupId: groupId,
    )) {
      return _json(
        {'error': '你唔可以確認呢單更正', 'code': 'NOT_DECIDER'},
        status: 403,
      );
    }

    final payload = jsonDecode(s['payload'] as String) as Map<String, dynamic>;
    final proposed =
        jsonDecode(corr['proposed_payload'] as String) as Map<String, dynamic>;
    final now = _clock().millisecondsSinceEpoch;
    final noteVal =
        note is String && note.trim().isNotEmpty ? note.trim() : null;

    if (decision == 'reject') {
      db.execute('BEGIN IMMEDIATE');
      try {
        final still = db.select(
          "SELECT status FROM session_corrections WHERE id = ?",
          [cid],
        );
        if (still.isEmpty || still.first['status'] != 'pending') {
          db.execute('ROLLBACK');
          return _json(
            {'error': '呢單已經處理過', 'code': 'CORRECTION_NOT_PENDING'},
            status: 409,
          );
        }
        db.execute(
          "UPDATE session_corrections SET status = 'rejected', decided_by = ?, "
          'decided_at = ?, decide_note = ?, updated_at = ? WHERE id = ?',
          [uid, now, noteVal, now, cid],
        );
        _writeSessionAudit(
          sessionId: sessionId,
          who: uid,
          action: 'correction.reject',
          before: {'correctionId': cid, 'status': 'pending'},
          after: {
            'correctionId': cid,
            'status': 'rejected',
            'note': noteVal,
          },
        );
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
      final out = db.select(
        'SELECT * FROM session_corrections WHERE id = ?',
        [cid],
      ).first;
      return _json(_correctionJson(out));
    }

    // approve
    final err = _validateProposed(
      proposed,
      payload,
      startedAt: s['started_at'] as int,
      settledAt: settledAt,
      title: s['title'] as String?,
      groupName: s['group_name'] as String?,
      groupId: groupId,
    );
    if (err != null) return err;
    final clean = _cleanProposed(
      proposed,
      payload,
      startedAt: s['started_at'] as int,
      settledAt: settledAt,
      title: s['title'] as String?,
      groupName: s['group_name'] as String?,
      groupId: groupId,
    );
    final newPayload = Map<String, dynamic>.from(payload)
      ..['players'] = clean['players']
      ..['transfers'] = clean['transfers']
      ..remove('live');
    if (clean['swaps'] != null) {
      newPayload['swaps'] = clean['swaps'];
    } else {
      newPayload.remove('swaps');
    }
    if (clean['game'] != null) {
      newPayload['game'] = clean['game'];
    }
    newPayload['settledAt'] = settledAt;

    // 更新成員：保留枱主 + 提案 players 入面有 userId 嘅人
    final ownerRow = db.select(
      'SELECT owner_id FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    final ownerId = ownerRow.first['owner_id'] as String;
    final memberIds = <String>{ownerId};
    for (final p in (clean['players'] as List)) {
      final m = p as Map<String, dynamic>;
      final u = m['userId'];
      if (u is String) memberIds.add(u);
    }

    db.execute('BEGIN IMMEDIATE');
    try {
      final still = db.select(
        "SELECT status FROM session_corrections WHERE id = ?",
        [cid],
      );
      if (still.isEmpty || still.first['status'] != 'pending') {
        db.execute('ROLLBACK');
        return _json(
          {'error': '呢單已經處理過', 'code': 'CORRECTION_NOT_PENDING'},
          status: 409,
        );
      }
      final beforeSnap = {
        'players': payload['players'],
        'transfers': payload['transfers'],
      };
      db.execute(
        'UPDATE game_sessions SET payload = ?, updated_at = ? WHERE id = ?',
        [jsonEncode(newPayload), now, sessionId],
      );
      db.execute(
        'DELETE FROM session_members WHERE session_id = ?',
        [sessionId],
      );
      for (final m in memberIds) {
        db.execute(
          'INSERT INTO session_members (session_id, user_id) VALUES (?, ?)',
          [sessionId, m],
        );
      }
      db.execute(
        "UPDATE session_corrections SET status = 'approved', decided_by = ?, "
        'decided_at = ?, decide_note = ?, updated_at = ? WHERE id = ?',
        [uid, now, noteVal, now, cid],
      );
      _writeSessionAudit(
        sessionId: sessionId,
        who: uid,
        action: 'correction.approve',
        before: {'correctionId': cid, 'status': 'pending'},
        after: {
          'correctionId': cid,
          'status': 'approved',
          'note': noteVal,
        },
      );
      _writeSessionAudit(
        sessionId: sessionId,
        who: uid,
        action: 'correction.apply',
        before: beforeSnap,
        after: clean,
      );
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    final out = db.select(
      'SELECT * FROM session_corrections WHERE id = ?',
      [cid],
    ).first;
    return _json(_correctionJson(out));
  }

  Future<Response> _cancelCorrection(
      Request request, String sessionId, String cid) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(sessionId) || !Api._idPattern.hasMatch(cid)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT * FROM session_corrections WHERE id = ? AND session_id = ?',
      [cid, sessionId],
    );
    if (rows.isEmpty) return _json({'error': '搵唔到更正'}, status: 404);
    final corr = rows.first;
    if (corr['requester_id'] != uid) {
      return _json(
        {'error': '只有發起人可以取消', 'code': 'NOT_PARTICIPANT'},
        status: 403,
      );
    }
    if (corr['status'] != 'pending') {
      return _json(
        {'error': '呢單已經處理過', 'code': 'CORRECTION_NOT_PENDING'},
        status: 409,
      );
    }
    final now = _clock().millisecondsSinceEpoch;
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute(
        "UPDATE session_corrections SET status = 'cancelled', updated_at = ? "
        'WHERE id = ?',
        [now, cid],
      );
      _writeSessionAudit(
        sessionId: sessionId,
        who: uid,
        action: 'correction.cancel',
        before: {'correctionId': cid, 'status': 'pending'},
        after: {'correctionId': cid, 'status': 'cancelled'},
      );
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    final out = db.select(
      'SELECT * FROM session_corrections WHERE id = ?',
      [cid],
    ).first;
    return _json(_correctionJson(out));
  }

  Future<Response> _listSessionAudit(Request request, String sessionId) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(sessionId)) {
      return _json({'error': '牌局 id 無效'}, status: 400);
    }
    final sess = db.select(
      'SELECT group_id FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (sess.isEmpty) return _json({'error': '搵唔到'}, status: 404);
    if (!_canViewSessionLedger(sessionId, uid,
        groupId: sess.first['group_id'] as String?)) {
      return _json(
        {'error': '只有參與者可以睇 audit', 'code': 'NOT_PARTICIPANT'},
        status: 403,
      );
    }
    final qp = request.url.queryParameters;
    final offset = int.tryParse(qp['offset'] ?? '') ?? 0;
    final limit = (int.tryParse(qp['limit'] ?? '') ?? 50).clamp(1, 200);
    final rows = db.select(
      'SELECT * FROM session_audit WHERE session_id = ? '
      'ORDER BY id DESC LIMIT ? OFFSET ?',
      [sessionId, limit, offset < 0 ? 0 : offset],
    );
    return _json({
      'audit': [
        for (final r in rows)
          {
            'id': r['id'],
            'sessionId': r['session_id'],
            'who': r['who'],
            'action': r['action'],
            'before': r['before_json'] == null
                ? null
                : jsonDecode(r['before_json'] as String),
            'after': r['after_json'] == null
                ? null
                : jsonDecode(r['after_json'] as String),
            'at': r['at'],
          },
      ],
      'offset': offset < 0 ? 0 : offset,
      'limit': limit,
    });
  }
}
