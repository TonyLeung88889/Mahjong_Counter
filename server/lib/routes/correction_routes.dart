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

  /// 已找數場：players（除咗將原本未連結嘅本機玩家補連／合併去帳號之外）／transfers／
  /// game（忽略純顯示名／日期改動及已驗證嘅本機合併 key 對應）／swaps 有變，或取消找數 → 鎖定。
  /// 容許已找數後只修改日期（startedAt／settledAt，但必須保持已找數）。
  bool _settledLedgerChanged(
    Map<String, dynamic> oldPayload,
    SessionUpload parsed,
  ) {
    final keyMap = _verifiedSettledLinkKeyMap(
      oldPayload['players'],
      parsed.payload['players'],
    );
    if (keyMap == null) return true;
    String canon(Object? v) => jsonEncode(_canonicalizeJson(v));
    final oldTransfers = _remapSettledIds(
      oldPayload['transfers'] ?? const [],
      keyMap,
    );
    if (!_sameSettledTransfers(
      oldTransfers,
      parsed.payload['transfers'] ?? const [],
    )) {
      return true;
    }
    final oldGameRaw = oldPayload['game'];
    final newGameRaw = parsed.payload['game'];
    final oldGameRemapped = _remapSettledIds(oldGameRaw, keyMap);
    if (oldGameRemapped is Map && newGameRaw is Map) {
      final oldWithoutPoker = Map<String, dynamic>.from(oldGameRemapped)
        ..remove('poker');
      final newWithoutPoker = Map<String, dynamic>.from(newGameRaw)
        ..remove('poker');
      if (canon(_normalizeGameForLock(oldWithoutPoker)) !=
          canon(_normalizeGameForLock(newWithoutPoker))) {
        return true;
      }
      final oldPokerRaw = oldGameRaw is Map ? oldGameRaw['poker'] : null;
      final oldPokerRemapped = oldGameRemapped['poker'];
      final newPoker = newGameRaw['poker'];
      final pokerMatches = canon(oldPokerRemapped) == canon(newPoker) ||
          (keyMap.isNotEmpty && canon(oldPokerRaw) == canon(newPoker));
      if (!pokerMatches) return true;
    } else {
      final oldGame = _normalizeGameForLock(oldGameRemapped);
      if (canon(oldGame) != canon(_normalizeGameForLock(newGameRaw))) {
        return true;
      }
    }
    final oldSwaps = _remapSettledIds(
      oldPayload['swaps'] ?? const [],
      keyMap,
    );
    if (canon(oldSwaps) != canon(parsed.payload['swaps'] ?? const [])) {
      return true;
    }
    if (parsed.settledAt == null) return true;
    return false;
  }

  /// 遞迴排序 Map key，確保 JSON 字串比對唔受鍵值插入順序影響。
  Object? _canonicalizeJson(Object? v) {
    if (v is List) return [for (final x in v) _canonicalizeJson(x)];
    if (v is Map) {
      final keys = [for (final k in v.keys) k.toString()]..sort();
      return <String, dynamic>{
        for (final k in keys) k: _canonicalizeJson(v[k]),
      };
    }
    return v;
  }

  /// 比對已找數場嘅 transfers：唔受列表順序影響，並容許舊 1 位小數紀錄升級做 2 位小數
  /// （例如 66.7 → 66.67），但唔容許任何真實改帳。
  bool _sameSettledTransfers(Object? oldRaw, Object? newRaw) {
    if (oldRaw is! List || newRaw is! List) return false;
    if (oldRaw.length != newRaw.length) return false;
    Map<String, num>? toMap(List raw) {
      final out = <String, num>{};
      for (final item in raw) {
        if (item is! Map) return null;
        final from = item['from'];
        final to = item['to'];
        final amt = item['amount'];
        if (from is! String || to is! String || amt is! num) return null;
        final k = '$from->$to';
        if (out.containsKey(k)) return null;
        out[k] = amt;
      }
      return out;
    }

    final oldMap = toMap(oldRaw);
    final newMap = toMap(newRaw);
    if (oldMap == null || newMap == null || oldMap.length != newMap.length) {
      return false;
    }
    for (final e in oldMap.entries) {
      final n = newMap[e.key];
      if (n == null) return false;
      final o = e.value;
      if (o == n) continue;
      if ((n * 10).round() / 10 == o) continue;
      return false;
    }
    return true;
  }

  /// 將已驗證嘅舊本機玩家 key 對應套用到已找數舊 payload 以便比對（唔改任何銀碼或鋪數）。
  Object? _remapSettledIds(Object? v, Map<String, String> keyMap) {
    if (keyMap.isEmpty) return v;
    if (v is String) return keyMap[v] ?? v;
    if (v is List) return [for (final x in v) _remapSettledIds(x, keyMap)];
    if (v is Map) {
      return <String, dynamic>{
        for (final e in v.entries)
          (keyMap[e.key] ?? e.key as String): _remapSettledIds(e.value, keyMap),
      };
    }
    return v;
  }

  /// 比較已找數場嘅 game 流水時，只忽略牌局名稱（title，改名唔屬改帳）同玩家顯示名
  /// （players[*].name 及 swaps[*].in/out.name，連結帳號後顯示名可能會跟帳號更新），
  /// 並將以 playerId 鍵入嘅列表排序（hands[*].x、hands[*].w、extras[*].deltas，
  /// 避免本機玩家合併改 UUID 後排序唔同而誤判改帳）；
  /// 其餘所有 id、鋪數、番數、規則、換人、額外項目、金額仍然嚴格鎖定。
  Object? _normalizeGameForLock(Object? raw) {
    if (raw is! Map) return raw;
    final copy = Map<String, dynamic>.from(raw)
      ..remove('title')
      ..remove('startedAt')
      ..remove('settledAt');
    final players = copy['players'];
    if (players is List) {
      copy['players'] = [
        for (final p in players)
          p is Map ? ({...Map<String, dynamic>.from(p), 'name': ''}) : p,
      ];
    }
    final hands = copy['hands'];
    if (hands is List) {
      copy['hands'] = [
        for (final h in hands)
          if (h is Map)
            () {
              final hm = Map<String, dynamic>.from(h);
              final w = hm['w'];
              if (w is List) {
                hm['w'] = ([for (final x in w) x.toString()]..sort());
              }
              final xs = hm['x'];
              if (xs is List) {
                final list = [for (final r in xs) r];
                list.sort((a, b) {
                  final ka = (a is List && a.isNotEmpty) ? a.first.toString() : '';
                  final kb = (b is List && b.isNotEmpty) ? b.first.toString() : '';
                  return ka.compareTo(kb);
                });
                hm['x'] = list;
              }
              return hm;
            }()
          else
            h,
      ];
    }
    final extras = copy['extras'];
    if (extras is List) {
      copy['extras'] = [
        for (final e in extras)
          if (e is Map)
            () {
              final em = Map<String, dynamic>.from(e);
              final deltas = em['deltas'];
              if (deltas is List) {
                final list = [for (final d in deltas) d];
                list.sort((a, b) {
                  final ka = a is Map ? (a['playerId']?.toString() ?? '') : '';
                  final kb = b is Map ? (b['playerId']?.toString() ?? '') : '';
                  return ka.compareTo(kb);
                });
                em['deltas'] = list;
              }
              return em;
            }()
          else
            e,
      ];
    }
    final swaps = copy['swaps'];
    if (swaps is List) {
      copy['swaps'] = [
        for (final w in swaps)
          if (w is Map)
            {
              ...Map<String, dynamic>.from(w),
              if (w['out'] is Map)
                'out': {...Map<String, dynamic>.from(w['out'] as Map), 'name': ''},
              if (w['in'] is Map)
                'in': {...Map<String, dynamic>.from(w['in'] as Map), 'name': ''},
            }
          else
            w,
      ];
    }
    return copy;
  }

  /// 比較已找數場嘅 players：容許原本 `userId == null` 嘅本機玩家補連去已註冊帳號
  /// （包括合併去該好友原有嘅本機 player key），但唔容許改銀碼／統計或頂替已有 userId。
  /// 驗證通過回傳 `oldKey -> newKey` 對應表（冇改 key 則為空 map）；違規回傳 null。
  Map<String, String>? _verifiedSettledLinkKeyMap(
    Object? oldRaw,
    Object? newRaw,
  ) {
    if (oldRaw is! List || newRaw is! List) return null;
    if (oldRaw.length != newRaw.length) return null;
    final oldByKey = <String, Map<String, dynamic>>{};
    for (final item in oldRaw) {
      if (item is! Map) return null;
      final m = Map<String, dynamic>.from(item);
      final k = m['key'];
      if (k is! String) return null;
      oldByKey[k] = m;
    }
    final unmatchedNew = <Map<String, dynamic>>[];
    for (final item in newRaw) {
      if (item is! Map) return null;
      final n = Map<String, dynamic>.from(item);
      final k = n['key'];
      if (k is! String) return null;
      final o = oldByKey.remove(k);
      if (o == null) {
        unmatchedNew.add(n);
        continue;
      }
      if (!_sameSettledPlayerStats(o, n)) return null;
      final oldUid = o['userId'];
      final newUid = n['userId'];
      if (oldUid != newUid) {
        // 只容許由 null 補連去新帳號；已連結嘅帳號唔准改或拆。
        if (oldUid != null || newUid == null) return null;
      }
    }
    if (oldByKey.isEmpty && unmatchedNew.isEmpty) return const {};
    if (oldByKey.length != unmatchedNew.length) return null;
    // 容許兩種合法 key 轉換（銀碼／統計必須完全一致）：
    // 1. 原本 userId == null 嘅本機玩家合併到一個帶新 userId 嘅好友 key；
    // 2. 同一個已驗證 userId 喺重登／換機 hydrate 後本地 key 改變。
    final keyMap = <String, String>{};
    final remainingOld = oldByKey.values.toList();
    for (final n in unmatchedNew) {
      final newKey = n['key'] as String;
      final newUid = n['userId'];
      if (newUid == null) return null;
      final idx = remainingOld.indexWhere(
        (o) =>
            (o['userId'] == null || o['userId'] == newUid) &&
            _sameSettledPlayerStats(o, n),
      );
      if (idx < 0) return null;
      final o = remainingOld.removeAt(idx);
      keyMap[o['key'] as String] = newKey;
    }
    return remainingOld.isEmpty ? keyMap : null;
  }

  bool _sameSettledPlayerStats(
    Map<String, dynamic> o,
    Map<String, dynamic> n,
  ) =>
      o['net'] == n['net'] &&
      (o['hu'] ?? 0) == (n['hu'] ?? 0) &&
      (o['zimo'] ?? 0) == (n['zimo'] ?? 0) &&
      (o['chong'] ?? 0) == (n['chong'] ?? 0);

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
