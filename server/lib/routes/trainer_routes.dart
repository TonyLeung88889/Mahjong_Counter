part of '../api.dart';

/// 港麻讀牌 AI 訓練對戰紀錄（私人，跟帳號雲端同步，支援繼續未完場次、復盤與個人出牌風格分析）。
extension TrainerRoutes on Api {
  static const int _maxTrainerPayloadBytes = 512 * 1024;

  Map<String, dynamic> _trainerSessionJson(Row r) {
    Map<String, dynamic>? payload;
    try {
      final decoded = jsonDecode(r['payload_json'] as String);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } catch (_) {}
    return {
      'id': r['id'],
      'seedLabel': r['seed_label'],
      'seedInt': r['seed_int'],
      'minFaan': r['min_faan'],
      'status': r['status'],
      'turnNumber': r['turn_number'],
      'summary': r['summary'],
      'outcomeType': r['outcome_type'],
      'winnerSeat': r['winner_seat'],
      'loserSeat': r['loser_seat'],
      'winFaan': r['win_faan'],
      'humanDiscards': r['human_discards'],
      'humanMelds': r['human_melds'],
      'humanReachedTenpai': (r['human_reached_tenpai'] as int? ?? 0) == 1,
      'humanTenpaiTurn': r['human_tenpai_turn'],
      'humanWaitSwitches': r['human_wait_switches'],
      if (payload != null) 'payload': payload,
      'createdAt': r['created_at'],
      'updatedAt': r['updated_at'],
      'deletedAt': r['deleted_at'],
    };
  }

  Future<Response> _listTrainerSessions(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final rows = db.select(
      'SELECT * FROM trainer_sessions '
      'WHERE owner_id = ? AND deleted_at IS NULL '
      'ORDER BY updated_at DESC LIMIT 50',
      [uid],
    );
    return _json({
      'trainerSessions': [for (final r in rows) _trainerSessionJson(r)],
    });
  }

  Future<Response> _putTrainerSession(Request request, String id) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(id)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final (body, bodyErr) = await _readJsonBody(
      request,
      maxBytes: _maxTrainerPayloadBytes,
    );
    if (bodyErr != null) return bodyErr;

    final seedLabel = (body!['seedLabel'] as String?)?.trim() ?? '';
    if (seedLabel.isEmpty || seedLabel.length > 64) {
      return _json({'error': 'seedLabel 無效'}, status: 400);
    }
    final seedInt = (body['seedInt'] as num?)?.toInt() ?? 0;
    final minFaan = ((body['minFaan'] as num?)?.toInt() ?? 3).clamp(0, 13);
    final status = (body['status'] as String?)?.trim() == 'finished'
        ? 'finished'
        : 'in_progress';
    final turnNumber =
        ((body['turnNumber'] as num?)?.toInt() ?? 1).clamp(1, 200);
    final summary = sanitizeSingleLine(
      body['summary'] as String? ?? '進行中',
      maxLength: 160,
    );

    const allowedOutcomes = {
      'human_zimo',
      'human_ron',
      'human_chong',
      'bot_win',
      'draw',
    };
    final rawOutcomeType = (body['outcomeType'] as String?)?.trim();
    final outcomeType =
        (rawOutcomeType != null && allowedOutcomes.contains(rawOutcomeType))
            ? rawOutcomeType
            : null;
    final winnerSeat = (body['winnerSeat'] as num?)?.toInt();
    final loserSeat = (body['loserSeat'] as num?)?.toInt();
    final winFaan = (body['winFaan'] as num?)?.toInt();
    final humanDiscards =
        ((body['humanDiscards'] as num?)?.toInt() ?? 0).clamp(0, 200);
    final humanMelds =
        ((body['humanMelds'] as num?)?.toInt() ?? 0).clamp(0, 4);
    final humanReachedTenpai = body['humanReachedTenpai'] == true ? 1 : 0;
    final humanTenpaiTurn = (body['humanTenpaiTurn'] as num?)?.toInt();
    final humanWaitSwitches =
        ((body['humanWaitSwitches'] as num?)?.toInt() ?? 0).clamp(0, 200);

    final rawPayload = body['payload'] ?? body['payloadJson'];
    String payloadJson;
    if (rawPayload is Map) {
      payloadJson = jsonEncode(rawPayload);
    } else if (rawPayload is String && rawPayload.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPayload);
        if (decoded is! Map) {
          return _json({'error': 'payload 格式無效'}, status: 400);
        }
        payloadJson = rawPayload;
      } catch (_) {
        return _json({'error': 'payload JSON 無效'}, status: 400);
      }
    } else {
      return _json({'error': '缺少 payload'}, status: 400);
    }
    if (payloadJson.length > _maxTrainerPayloadBytes) {
      return _json({'error': '對戰紀錄資料太大'}, status: 413);
    }

    final now = _clock().millisecondsSinceEpoch;
    final createdAt = (body['createdAt'] as num?)?.toInt() ?? now;
    final updatedAt = (body['updatedAt'] as num?)?.toInt() ?? now;

    final existing = db.select(
      'SELECT owner_id, updated_at, deleted_at FROM trainer_sessions WHERE id = ?',
      [id],
    );
    if (existing.isNotEmpty) {
      final row = existing.first;
      if (row['owner_id'] != uid) {
        return _json(
          {'error': '唔係你嘅訓練紀錄', 'code': 'NOT_OWNER'},
          status: 403,
        );
      }
      final remoteUpdated = row['updated_at'] as int;
      if (updatedAt < remoteUpdated && row['deleted_at'] == null) {
        return _json(_trainerSessionJson(
          db.select('SELECT * FROM trainer_sessions WHERE id = ?', [id]).first,
        ));
      }
    }

    db.execute(
      'INSERT INTO trainer_sessions ('
      'id, owner_id, seed_label, seed_int, min_faan, status, turn_number, '
      'summary, outcome_type, winner_seat, loser_seat, win_faan, '
      'human_discards, human_melds, human_reached_tenpai, human_tenpai_turn, '
      'human_wait_switches, payload_json, created_at, updated_at, deleted_at'
      ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) '
      'ON CONFLICT(id) DO UPDATE SET '
      'seed_label = excluded.seed_label, '
      'seed_int = excluded.seed_int, '
      'min_faan = excluded.min_faan, '
      'status = excluded.status, '
      'turn_number = excluded.turn_number, '
      'summary = excluded.summary, '
      'outcome_type = excluded.outcome_type, '
      'winner_seat = excluded.winner_seat, '
      'loser_seat = excluded.loser_seat, '
      'win_faan = excluded.win_faan, '
      'human_discards = excluded.human_discards, '
      'human_melds = excluded.human_melds, '
      'human_reached_tenpai = excluded.human_reached_tenpai, '
      'human_tenpai_turn = excluded.human_tenpai_turn, '
      'human_wait_switches = excluded.human_wait_switches, '
      'payload_json = excluded.payload_json, '
      'updated_at = excluded.updated_at, '
      'deleted_at = NULL',
      [
        id,
        uid,
        seedLabel,
        seedInt,
        minFaan,
        status,
        turnNumber,
        summary,
        outcomeType,
        winnerSeat,
        loserSeat,
        winFaan,
        humanDiscards,
        humanMelds,
        humanReachedTenpai,
        humanTenpaiTurn,
        humanWaitSwitches,
        payloadJson,
        createdAt,
        updatedAt,
      ],
    );

    return _json(_trainerSessionJson(
      db.select('SELECT * FROM trainer_sessions WHERE id = ?', [id]).first,
    ));
  }

  Future<Response> _deleteTrainerSession(Request request, String id) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    if (!Api._idPattern.hasMatch(id)) {
      return _json({'error': 'id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id FROM trainer_sessions WHERE id = ?',
      [id],
    );
    if (rows.isEmpty) return _json({'deleted': true});
    if (rows.first['owner_id'] != uid) {
      return _json(
        {'error': '唔係你嘅訓練紀錄', 'code': 'NOT_OWNER'},
        status: 403,
      );
    }
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      'UPDATE trainer_sessions SET deleted_at = ?, updated_at = ? WHERE id = ?',
      [now, now, id],
    );
    return _json({'deleted': true, 'id': id, 'updatedAt': now});
  }
}
