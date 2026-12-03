part of '../api.dart';

/// G-P1-04：裝置 token 註冊＋產品事件推播鉤子。
extension PushRoutes on Api {
  static final _tokenPattern = RegExp(r'^[\x21-\x7E]{8,4096}$');

  Future<Response> _registerDeviceToken(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final token = (body['token'] as String?)?.trim() ?? '';
    if (!_tokenPattern.hasMatch(token)) {
      return _json({'error': 'token 無效', 'code': 'BAD_TOKEN'}, status: 400);
    }
    final platform = (body['platform'] as String?)?.trim().toLowerCase();
    final allowed = {'android', 'ios', 'web', 'other'};
    final plat =
        platform != null && allowed.contains(platform) ? platform : 'other';
    final now = _clock().millisecondsSinceEpoch;
    // 同一 token 只能綁一個用戶（換機／換帳）
    db.execute('DELETE FROM device_tokens WHERE token = ?', [token]);
    db.execute(
      'INSERT INTO device_tokens (token, user_id, platform, updated_at) '
      'VALUES (?, ?, ?, ?)',
      [token, uid, plat, now],
    );
    return _json({'ok': true, 'platform': plat});
  }

  Future<Response> _unregisterDeviceToken(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final token = (body['token'] as String?)?.trim() ?? '';
    if (token.isEmpty) {
      return _json({'error': '缺 token'}, status: 400);
    }
    db.execute(
      'DELETE FROM device_tokens WHERE token = ? AND user_id = ?',
      [token, uid],
    );
    return _json({'ok': true});
  }

  /// 查可收推播嘅 token（push_enabled≠0 且有 token）。
  List<({String userId, String token})> _tokensForUsers(Iterable<String> uids) {
    final ids = {
      for (final u in uids)
        if (u.isNotEmpty) u,
    };
    if (ids.isEmpty) return const [];
    final out = <({String userId, String token})>[];
    for (final uid in ids) {
      final enabled = db.select(
        'SELECT push_enabled FROM users WHERE id = ? AND deleted_at IS NULL',
        [uid],
      );
      if (enabled.isEmpty) continue;
      final pe = enabled.first['push_enabled'];
      if (pe == 0) continue;
      final rows = db.select(
        'SELECT token FROM device_tokens WHERE user_id = ?',
        [uid],
      );
      for (final r in rows) {
        out.add((userId: uid, token: r['token'] as String));
      }
    }
    return out;
  }

  /// 業務路徑用：永遠唔 throw；無 token／opt-out／dry-run 都 OK。
  Future<void> _emitProductPush({
    required Iterable<String> userIds,
    required String type,
    required Map<String, String> data,
    String? title,
    String? body,
    String? excludeUserId,
  }) async {
    try {
      final targets = {
        for (final u in userIds)
          if (u.isNotEmpty && u != excludeUserId) u,
      };
      if (targets.isEmpty) return;
      final resolved = <ResolvedPush>[];
      for (final t in _tokensForUsers(targets)) {
        resolved.add(ResolvedPush(
          userId: t.userId,
          token: t.token,
          type: type,
          data: {'type': type, ...data},
          title: title,
          body: body,
        ));
      }
      if (resolved.isEmpty) return;
      await pushSender.sendResolved(resolved);
    } catch (e) {
      stderr.writeln('[push] emit failed type=$type: $e');
    }
  }

  Future<void> _notifyHandRecorded({
    required String sessionId,
    required String actorId,
  }) async {
    if (_isSessionDeleted(sessionId)) return;
    final members = db.select(
      'SELECT user_id FROM session_members WHERE session_id = ?',
      [sessionId],
    );
    await _emitProductPush(
      userIds: [for (final r in members) r['user_id'] as String],
      excludeUserId: actorId,
      type: ProductPushType.handRecorded,
      data: {'sessionId': sessionId},
      title: '有人記咗一鋪',
      body: '撳開睇場',
    );
  }

  Future<void> _notifySettlementProduced({
    required String sessionId,
    required String actorId,
  }) async {
    if (_isSessionDeleted(sessionId)) return;
    final members = db.select(
      'SELECT user_id FROM session_members WHERE session_id = ?',
      [sessionId],
    );
    await _emitProductPush(
      userIds: [for (final r in members) r['user_id'] as String],
      excludeUserId: actorId,
      type: ProductPushType.settlementProduced,
      data: {'sessionId': sessionId},
      title: '找數已產生',
      body: '撳開睇結算',
    );
  }

  Future<void> _notifyCorrectionRequested({
    required String sessionId,
    required String correctionId,
    required String requesterId,
    String? groupId,
  }) async {
    if (_isSessionDeleted(sessionId)) return;
    final members = db.select(
      'SELECT user_id FROM session_members WHERE session_id = ?',
      [sessionId],
    );
    final recipients = <String>{};
    for (final r in members) {
      final uid = r['user_id'] as String;
      if (_canDecideCorrection(
        sessionId: sessionId,
        uid: uid,
        requesterId: requesterId,
        groupId: groupId,
      )) {
        recipients.add(uid);
      }
    }
    if (groupId != null && groupId.isNotEmpty) {
      final g = db.select(
        'SELECT owner_id FROM friend_groups WHERE id = ? AND deleted_at IS NULL',
        [groupId],
      );
      if (g.isNotEmpty) {
        final owner = g.first['owner_id'] as String;
        if (_canDecideCorrection(
          sessionId: sessionId,
          uid: owner,
          requesterId: requesterId,
          groupId: groupId,
        )) {
          recipients.add(owner);
        }
      }
    }
    await _emitProductPush(
      userIds: recipients,
      type: ProductPushType.correctionRequested,
      data: {'sessionId': sessionId, 'correctionId': correctionId},
      title: '有人申請更正',
      body: '撳開審批',
    );
  }

  Future<void> _notifyFriendInvite({
    required String fromUserId,
    required String toUserId,
  }) async {
    await _emitProductPush(
      userIds: [toUserId],
      type: ProductPushType.friendInvite,
      data: {'fromUserId': fromUserId},
      title: '好友邀請',
      body: '有人想加你做好友',
    );
  }

  bool _isSessionDeleted(String sessionId) => db
      .select('SELECT 1 FROM deleted_sessions WHERE id = ?', [sessionId])
      .isNotEmpty;
}
