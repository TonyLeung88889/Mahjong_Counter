part of '../api.dart';

/// Soft-delete 帳號（§5.9.1）：好友 soft-delete、座位清走、自己開嘅牌局 tombstone、
/// 用戶匿名化（username 釋放、email 清空、display_name「已刪除用戶」）。
/// 保留參與過嘅牌局流水／transfers；唔取消商店訂閱。
extension AccountRoutes on Api {
  Future<Response> _deleteAccount(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final hadSubscription = _softDeleteUser(uid);
    return _json({
      'deleted': true,
      // 商店訂閱唔會因為刪帳號自動停：App 提用戶去商店取消
      'manageSubscriptionInStore': hadSubscription,
    });
  }

  /// Soft-delete；回之前有冇訂閱。
  bool _softDeleteUser(String uid) {
    final hadSubscription = entitlements.active(uid) != null;
    final now = _clock().millisecondsSinceEpoch;
    db.execute('BEGIN');
    try {
      // 好友雙向 soft-delete
      final friendRows = db.select(
        'SELECT user_id, friend_id FROM friends '
        "WHERE (user_id = ? OR friend_id = ?) AND status != 'deleted'",
        [uid, uid],
      );
      for (final r in friendRows) {
        _softDeleteFriendship(r['user_id'] as String, r['friend_id'] as String);
      }

      // 進行中座位清走（自己同自己開嘅牌局）
      db.execute(
        'DELETE FROM live_seats WHERE user_id = ?1 OR session_id IN '
        '(SELECT id FROM game_sessions WHERE owner_id = ?1)',
        [uid],
      );

      // 自己開／有份嘅牌局：有其他參與者 → 匿名化保留流水；淨自己 → tombstone 刪走
      final involved = db.select(
        'SELECT g.id, g.owner_id, g.title, g.group_name, g.group_id, '
        'g.started_at, g.settled_at, g.payload FROM game_sessions g '
        'INNER JOIN session_members m ON m.session_id = g.id WHERE m.user_id = ?',
        [uid],
      );
      for (final r in involved) {
        final id = r['id'] as String;
        final owned = r['owner_id'] == uid;
        final others = db.select(
          'SELECT 1 FROM session_members WHERE session_id = ? AND user_id != ?',
          [id, uid],
        );
        if (others.isEmpty) {
          db.execute(
            'INSERT OR IGNORE INTO deleted_sessions '
            '(id, owner_id, deleted_at, deleted_by, title, group_name, group_id, '
            'started_at, settled_at, payload, members_json) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              id,
              owned ? uid : '',
              now,
              'account_delete',
              r['title'],
              r['group_name'],
              r['group_id'],
              r['started_at'],
              r['settled_at'],
              r['payload'],
              jsonEncode([uid]),
            ],
          );
          db.execute('DELETE FROM session_members WHERE session_id = ?', [id]);
          db.execute('DELETE FROM poker_actions WHERE session_id = ?', [id]);
          db.execute('DELETE FROM game_sessions WHERE id = ?', [id]);
          continue;
        }
        final payload =
            jsonDecode(r['payload'] as String) as Map<String, dynamic>;
        for (final pl
            in (payload['players'] as List).cast<Map<String, dynamic>>()) {
          if (pl['userId'] == uid) pl['userId'] = null;
        }
        if (owned) payload.remove('live');
        db.execute(
          'UPDATE game_sessions SET payload = ?, owner_id = ? WHERE id = ?',
          [jsonEncode(payload), owned ? '' : r['owner_id'], id],
        );
        db.execute(
          'DELETE FROM session_members WHERE session_id = ? AND user_id = ?',
          [id, uid],
        );
      }

      db.execute(
        "UPDATE deleted_sessions SET owner_id = '' WHERE owner_id = ?",
        [uid],
      );

      // 登入／電郵／訂閱／封鎖／推介
      for (final sql in [
        'DELETE FROM email_codes WHERE user_id = ?',
        'DELETE FROM tokens WHERE user_id = ?',
        'DELETE FROM device_tokens WHERE user_id = ?',
        'DELETE FROM identities WHERE user_id = ?',
        'DELETE FROM entitlements WHERE user_id = ?',
        'DELETE FROM suggestion_dismissals WHERE user_id = ?1 OR other_id = ?1',
        'DELETE FROM user_blocks WHERE user_id = ?1 OR blocked_id = ?1',
      ]) {
        db.execute(sql, [uid]);
      }

      // 匿名化：釋放 username／email，保留 id 俾舊資料引用
      final uname = '_deleted_${uid.substring(0, 8)}_$now';
      db.execute(
        'UPDATE users SET username = ?, email = NULL, email_key = NULL, '
        "email_verified_at = NULL, display_name = '已刪除用戶', "
        "password_hash = '', salt = '', deleted_at = ?, disabled_at = ? "
        'WHERE id = ?',
        [uname, now, now, uid],
      );

      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    _removeAvatarFiles(uid);
    _purgeOwnedGroups(uid);
    _purgeOwnedRulesPresets(uid);
    return hadSubscription;
  }

  /// 舊名：管理後台同自助刪帳都走 soft-delete。
  bool _purgeUser(String uid) => _softDeleteUser(uid);
}
