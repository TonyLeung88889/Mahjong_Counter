part of '../api.dart';

/// 敏感操作要幾耐之內再輸入過密碼。
const adminReauthWindow = Duration(minutes: 5);

/// 寫入 SQL 要打呢兩個字確認。
const adminSqlConfirmText = '執行';

/// 管理後台清單每頁幾多個。
const adminPageSize = 50;

/// 香港時區（「今日」牌局數）。
const _hktOffset = Duration(hours: 8);

/// 管理後台 /admin/*。
///
/// - 每個請求都喺伺服器查角色（users.role = admin + 已驗證電郵 + 未停用）；
///   唔係管理員一律回同「冇呢條路」一樣嘅 404。
/// - 敏感操作（改 Premium、刪用戶／牌局、改資料庫、下載備份）要 5 分鐘內
///   POST /admin/reauth 輸入過密碼，否則 403 REAUTH_REQUIRED。
/// - 所有改動寫入 admin_audit_log（只可以加）；有限速。
extension AdminRoutes on Api {
  void _mountAdmin(Router r) {
    r
      ..post('/admin/reauth', admin(_adminReauth))
      ..get('/admin/overview', admin(_adminOverview))
      ..get('/admin/users', admin(_adminUsers))
      ..get('/admin/users/<id>', admin(_adminUser))
      ..post('/admin/users/<id>/premium', admin(_adminPremium, sensitive: true))
      ..post('/admin/users/<id>/verify-email', admin(_adminVerifyEmail))
      ..post('/admin/users/<id>/logout-all', admin(_adminLogoutAll))
      ..post('/admin/users/<id>/reset-password', admin(_adminResetPassword))
      ..post('/admin/users/<id>/disable', admin(_adminDisable))
      ..delete('/admin/users/<id>', admin(_adminDeleteUser, sensitive: true))
      ..get('/admin/sessions', admin(_adminSessions))
      ..get('/admin/sessions/<id>', admin(_adminSession))
      ..delete(
          '/admin/sessions/<id>', admin(_adminDeleteSession, sensitive: true))
      ..post('/admin/sessions/<id>/release-lock', admin(_adminReleaseLock))
      ..get('/admin/entitlements', admin(_adminEntitlements))
      ..get('/admin/db/tables', admin(_adminTables))
      ..get('/admin/db/tables/<table>/rows', admin(_adminRows))
      ..get('/admin/db/tables/<table>/rows/<rowid>', admin(_adminRow))
      ..patch('/admin/db/tables/<table>/rows/<rowid>',
          admin(_adminUpdateRow, sensitive: true))
      ..delete('/admin/db/tables/<table>/rows/<rowid>',
          admin(_adminDeleteRow, sensitive: true))
      ..post('/admin/db/query', admin(_adminQuery))
      ..post('/admin/db/execute', admin(_adminExecute, sensitive: true))
      ..get('/admin/backups', admin(_adminBackups))
      ..post('/admin/backups', admin(_adminCreateBackup))
      ..get(
          '/admin/backups/<name>', admin(_adminDownloadBackup, sensitive: true))
      ..get('/admin/audit', admin(_adminAudit));
  }

  /// 同 shelf_router「冇呢條路」一樣，唔透露有管理後台。
  Response _hidden() => Response.notFound('Route not found');

  Function admin(Function handler, {bool sensitive = false}) =>
      (Request request, [String? a, String? b]) async {
        final uid = _userId(request);
        if (uid == null || !adminAccounts.isAdmin(uid)) return _hidden();
        if (!rateLimiter.hit('admin:$uid', limits.adminRequests)) {
          return _rateLimited();
        }
        if (sensitive && !_recentlyReauthed(request)) {
          return _json({'error': '請再輸入密碼', 'code': 'REAUTH_REQUIRED'},
              status: 403);
        }
        final req = request.change(context: {'admin.id': uid});
        return await Function.apply(
            handler, [req, if (a != null) a, if (b != null) b]);
      };

  String _adminId(Request r) => r.context['admin.id'] as String;

  bool _recentlyReauthed(Request request) {
    final rows = db.select('SELECT reauth_at FROM tokens WHERE token = ?',
        [tokenDigest(_bearer(request)!)]);
    final at = rows.isEmpty ? null : rows.first['reauth_at'] as int?;
    return at != null &&
        _clock().millisecondsSinceEpoch - at <=
            adminReauthWindow.inMilliseconds;
  }

  void _audit(Request r, String action,
      {String? target, Object? before, Object? after}) {
    final id = _adminId(r);
    final name = db.select('SELECT username FROM users WHERE id = ?',
        [id]).firstOrNull?['username'] as String?;
    auditLog.write(
      adminId: id,
      adminName: name ?? id,
      action: action,
      target: target,
      before: before,
      after: after,
      ip: _clientIp(r),
    );
  }

  Response _bad(String msg, {String code = 'BAD_REQUEST', int status = 400}) =>
      _json({'error': msg, 'code': code}, status: status);

  int _int(Request r, String k, int fallback) =>
      int.tryParse(r.url.queryParameters[k] ?? '') ?? fallback;

  // ---------- 再驗證 ----------

  Future<Response> _adminReauth(Request request) async {
    final uid = _adminId(request);
    final body = _body(request, await request.readAsString());
    if (body == null) return _bad('JSON 無效');
    final key = 'admin-reauth:$uid';
    final ip = _clientIp(request);
    final wait = loginThrottle.waitFor(key, ip);
    if (wait != null) return _rateLimited(wait);
    final row = db.select(
        'SELECT password_hash, salt FROM users WHERE id = ?', [uid]).first;
    final stored = row['password_hash'] as String? ?? '';
    final ok = stored.isNotEmpty &&
        passwordHasher.verify(body['password'] as String? ?? '', stored,
            legacySalt: row['salt'] as String?);
    if (!ok) {
      loginThrottle.recordFailure(key, ip);
      _audit(request, 'admin.reauth.fail');
      return _bad('密碼唔啱', code: 'BAD_CREDENTIALS', status: 401);
    }
    loginThrottle.recordSuccess(key);
    final now = _clock().millisecondsSinceEpoch;
    db.execute('UPDATE tokens SET reauth_at = ? WHERE token = ?',
        [now, tokenDigest(_bearer(request)!)]);
    _audit(request, 'admin.reauth');
    return _json({
      'ok': true,
      'until': now + adminReauthWindow.inMilliseconds,
    });
  }

  // ---------- 總覽 ----------

  int _count(String sql, [List<Object?> args = const []]) =>
      db.select(sql, args).first[0] as int;

  Future<Response> _adminOverview(Request request) async {
    final now = _clock();
    final hk = now.toUtc().add(_hktOffset);
    final todayStart = DateTime.utc(hk.year, hk.month, hk.day)
        .subtract(_hktOffset)
        .millisecondsSinceEpoch;
    final nowMs = now.millisecondsSinceEpoch;
    final dbFile = dbPath == null ? null : File(dbPath!);
    return _json({
      'users': _count('SELECT COUNT(*) FROM users'),
      'verified':
          _count('SELECT COUNT(*) FROM users WHERE email_key IS NOT NULL'),
      'disabled':
          _count('SELECT COUNT(*) FROM users WHERE disabled_at IS NOT NULL'),
      'premium': _count(
          "SELECT COUNT(DISTINCT user_id) FROM entitlements WHERE status != 'revoked' "
          'AND expires_at + ? > ?',
          [premiumGrace.inMilliseconds, nowMs]),
      'premiumRequired': requirePremium,
      'liveGames': _count('SELECT COUNT(DISTINCT session_id) FROM live_seats'),
      'gamesToday': _count(
          'SELECT COUNT(*) FROM game_sessions WHERE started_at >= ?',
          [todayStart]),
      'games': _count('SELECT COUNT(*) FROM game_sessions'),
      'health': {
        'ok': true,
        'uptimeSeconds': now.difference(startedAt).inSeconds,
        'dbBytes':
            dbFile != null && dbFile.existsSync() ? dbFile.lengthSync() : null,
        'sqlite': sqlite3.version.libVersion,
        'mail': mailer.configured,
        'playStore': playStore.configured,
        'appStore': appStore.configured,
      },
      // 伺服器睇到嘅積壓：太耐冇更新嘅進行中座位、等緊驗證嘅碼、tombstone。
      // （各部機未上傳嘅 outbox 伺服器睇唔到。）
      'backlog': {
        'staleLiveSeats': _count(
            'SELECT COUNT(*) FROM live_seats WHERE updated_at < ?',
            [nowMs - const Duration(hours: 6).inMilliseconds]),
        'pendingCodes': _count(
            'SELECT COUNT(*) FROM email_codes WHERE consumed_at IS NULL AND expires_at > ?',
            [nowMs]),
        'deletedSessions': _count('SELECT COUNT(*) FROM deleted_sessions'),
      },
    });
  }

  // ---------- 用戶 ----------

  Map<String, dynamic> _adminUserRow(Row r) {
    final e = entitlements.active(r['id'] as String);
    return {
      'id': r['id'],
      'username': r['username'],
      'displayName': r['display_name'],
      'email': r['email'],
      'emailVerified': r['email_key'] != null,
      'role': r['role'],
      'disabled': r['disabled_at'] != null,
      'createdAt': r['created_at'],
      'premium': isPremium(r['id'] as String),
      if (e != null) 'entitlement': e.toJson(),
    };
  }

  Future<Response> _adminUsers(Request request) async {
    final q = (request.url.queryParameters['q'] ?? '').trim();
    final like = '%$q%';
    final rows = db.select(
      'SELECT * FROM users WHERE (?1 = \'\' OR username LIKE ?2 OR email LIKE ?2 '
      'OR display_name LIKE ?2) ORDER BY created_at DESC '
      'LIMIT $adminPageSize OFFSET ?3',
      [q, like, _int(request, 'offset', 0).clamp(0, 1 << 30)],
    );
    return _json({
      'users': [for (final r in rows) _adminUserRow(r)],
    });
  }

  Row? _userRow(String id) =>
      db.select('SELECT * FROM users WHERE id = ?', [id]).firstOrNull;

  Future<Response> _adminUser(Request request, String id) async {
    final r = _userRow(id);
    if (r == null) return _bad('冇呢個用戶', code: 'NOT_FOUND', status: 404);
    final pending = emailCodes.pending(CodePurpose.verify, id);
    return _json({
      ..._adminUserRow(r),
      'pendingEmail': pending?.email,
      'hasPassword': (r['password_hash'] as String? ?? '').isNotEmpty,
      'identities': [
        for (final i in db.select(
            'SELECT provider, email, linked_at FROM identities WHERE user_id = ?',
            [id]))
          {
            'provider': i['provider'],
            'email': i['email'],
            'linkedAt': i['linked_at'],
          },
      ],
      // 登入中嘅裝置（只有時間，唔回 token）
      'devices': [
        for (final t in db.select(
            'SELECT created_at, last_used_at FROM tokens WHERE user_id = ? '
            'ORDER BY created_at DESC',
            [id]))
          {'createdAt': t['created_at'], 'lastUsedAt': t['last_used_at']},
      ],
      'games': _count(
          'SELECT COUNT(*) FROM game_sessions WHERE owner_id = ?1 OR id IN '
          '(SELECT session_id FROM session_members WHERE user_id = ?1)',
          [id]),
      'friends': _count(
          "SELECT COUNT(*) FROM friends WHERE user_id = ? AND status = 'accepted'",
          [id]),
      'entitlements': entitlements.listAll(userId: id),
    });
  }

  Future<Response> _adminPremium(Request request, String id) async {
    if (_userRow(id) == null) {
      return _bad('冇呢個用戶', code: 'NOT_FOUND', status: 404);
    }
    final body = _body(request, await request.readAsString());
    if (body == null) return _bad('JSON 無效');
    final grant = body['grant'] == true;
    final expRaw = body['expiresAt'];
    final exp =
        expRaw is int ? DateTime.fromMillisecondsSinceEpoch(expRaw) : null;
    if (grant && exp != null && exp.isBefore(_clock())) {
      return _bad('到期日已過');
    }
    final before = entitlements.active(id)?.toJson();
    if (grant) {
      entitlements.grantAdmin(id, expiresAt: exp);
    } else {
      entitlements.revokeAdmin(id);
    }
    final after = entitlements.active(id)?.toJson();
    _audit(request, grant ? 'premium.grant' : 'premium.revoke',
        target: id,
        before: {'entitlement': before},
        after: {'entitlement': after, 'permanent': grant && exp == null});
    return _json({'premium': isPremium(id), 'entitlement': after});
  }

  Future<Response> _adminVerifyEmail(Request request, String id) async {
    final r = _userRow(id);
    if (r == null) return _bad('冇呢個用戶', code: 'NOT_FOUND', status: 404);
    if (r['email_key'] != null) return _json({'emailVerified': true});
    final pending = emailCodes.pending(CodePurpose.verify, id);
    if (pending == null) return _bad('冇電郵', code: 'NO_EMAIL');
    if (!_setVerifiedEmail(id, pending.email)) {
      return _bad('電郵已經有帳號用緊', code: 'EMAIL_IN_USE', status: 409);
    }
    _audit(request, 'user.verify-email',
        target: id,
        before: {'emailVerified': false},
        after: {'emailVerified': true});
    return _json({'emailVerified': true});
  }

  Future<Response> _adminLogoutAll(Request request, String id) async {
    if (_userRow(id) == null) {
      return _bad('冇呢個用戶', code: 'NOT_FOUND', status: 404);
    }
    final n = _count('SELECT COUNT(*) FROM tokens WHERE user_id = ?', [id]);
    db.execute('DELETE FROM tokens WHERE user_id = ?', [id]);
    _audit(request, 'user.logout-all', target: id, before: {'devices': n});
    return _json({'loggedOut': n});
  }

  Future<Response> _adminResetPassword(Request request, String id) async {
    final r = _userRow(id);
    if (r == null) return _bad('冇呢個用戶', code: 'NOT_FOUND', status: 404);
    final email = r['email'] as String?;
    if (r['email_key'] == null || email == null) {
      return _bad('未有已驗證電郵', code: 'NO_EMAIL');
    }
    final err =
        await _sendCode(request, CodePurpose.reset, userId: id, email: email);
    if (err != null) return err;
    _audit(request, 'user.reset-password', target: id);
    return _json({'sent': true});
  }

  Future<Response> _adminDisable(Request request, String id) async {
    final r = _userRow(id);
    if (r == null) return _bad('冇呢個用戶', code: 'NOT_FOUND', status: 404);
    if (id == _adminId(request)) return _bad('唔可以停用自己', code: 'SELF');
    final body = _body(request, await request.readAsString());
    if (body == null) return _bad('JSON 無效');
    final disable = body['disabled'] == true;
    db.execute('UPDATE users SET disabled_at = ? WHERE id = ?',
        [disable ? _clock().millisecondsSinceEpoch : null, id]);
    if (disable) db.execute('DELETE FROM tokens WHERE user_id = ?', [id]);
    _audit(request, disable ? 'user.disable' : 'user.enable',
        target: id,
        before: {'disabled': r['disabled_at'] != null},
        after: {'disabled': disable});
    return _json({'disabled': disable});
  }

  Future<Response> _adminDeleteUser(Request request, String id) async {
    final r = _userRow(id);
    if (r == null) return _bad('冇呢個用戶', code: 'NOT_FOUND', status: 404);
    if (id == _adminId(request)) return _bad('唔可以喺度刪自己', code: 'SELF');
    final before = _adminUserRow(r);
    _purgeUser(id);
    _audit(request, 'user.delete', target: id, before: before);
    return _json({'deleted': true});
  }

  // ---------- 牌局 ----------

  Map<String, dynamic> _adminSessionRow(Row r) => {
        'id': r['id'],
        'title': r['title'],
        'ownerId': r['owner_id'],
        'owner': r['owner'],
        'startedAt': r['started_at'],
        'settledAt': r['settled_at'],
        'updatedAt': r['updated_at'],
        'live': r['locked'] == 1,
        'members': r['members'],
      };

  static const _sessionSelect =
      "SELECT g.id, g.title, g.owner_id, g.started_at, g.settled_at, g.updated_at, "
      "COALESCE(u.username, '') AS owner, "
      'EXISTS (SELECT 1 FROM live_seats s WHERE s.session_id = g.id) AS locked, '
      '(SELECT COUNT(*) FROM session_members m WHERE m.session_id = g.id) AS members '
      'FROM game_sessions g LEFT JOIN users u ON u.id = g.owner_id ';

  Future<Response> _adminSessions(Request request) async {
    final p = request.url.queryParameters;
    final status = p['status'];
    final q = (p['q'] ?? '').trim();
    final where = <String>[
      if (status == 'live') 'g.settled_at IS NULL',
      if (status == 'finished') 'g.settled_at IS NOT NULL',
      if (q.isNotEmpty) '(g.title LIKE ?1 OR g.id = ?2 OR u.username LIKE ?1)',
    ];
    final rows = db.select(
      '$_sessionSelect${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')} '}'
      'ORDER BY g.started_at DESC LIMIT $adminPageSize '
      'OFFSET ${_int(request, 'offset', 0).clamp(0, 1 << 30)}',
      [
        if (q.isNotEmpty) ...['%$q%', q]
      ],
    );
    return _json({
      'sessions': [for (final r in rows) _adminSessionRow(r)],
    });
  }

  Future<Response> _adminSession(Request request, String id) async {
    final r = db.select('${_sessionSelect}WHERE g.id = ?', [id]).firstOrNull;
    if (r == null) return _bad('冇呢場', code: 'NOT_FOUND', status: 404);
    final payload = db.select('SELECT payload FROM game_sessions WHERE id = ?',
        [id]).first['payload'];
    return _json({
      ..._adminSessionRow(r),
      'payload': jsonDecode(payload as String),
      'memberUsers': [
        for (final m in db.select(
            'SELECT m.user_id, u.username FROM session_members m '
            'LEFT JOIN users u ON u.id = m.user_id WHERE m.session_id = ?',
            [id]))
          {'id': m['user_id'], 'username': m['username']},
      ],
    });
  }

  Future<Response> _adminDeleteSession(Request request, String id) async {
    final r = db.select('${_sessionSelect}WHERE g.id = ?', [id]).firstOrNull;
    if (r == null) return _bad('冇呢場', code: 'NOT_FOUND', status: 404);
    _removeSession(id, r['owner_id'] as String);
    _audit(request, 'session.delete', target: id, before: _adminSessionRow(r));
    return _json({'deleted': true});
  }

  Future<Response> _adminReleaseLock(Request request, String id) async {
    final n =
        _count('SELECT COUNT(*) FROM live_seats WHERE session_id = ?', [id]);
    liveSeats.release(id);
    _audit(request, 'session.release-lock', target: id, before: {'seats': n});
    return _json({'released': n});
  }

  // ---------- Premium／訂閱 ----------

  Future<Response> _adminEntitlements(Request request) async {
    final p = request.url.queryParameters;
    final days = int.tryParse(p['expiringDays'] ?? '');
    return _json({
      'entitlements': entitlements.listAll(
        source: p['source'],
        expiringWithin: days == null ? null : Duration(days: days),
        offset: _int(request, 'offset', 0),
      ),
    });
  }

  // ---------- 資料庫 ----------

  Response? _noConsole() => dbConsole == null
      ? _bad('未設定 DB_PATH', code: 'NOT_CONFIGURED', status: 503)
      : null;

  Response _consoleError(DbConsoleError e) => _bad(e.message,
      code: e.code,
      status: switch (e.code) {
        'NOT_FOUND' => 404,
        usernameTakenCode => 409,
        _ => 400,
      });

  Future<Response> _adminTables(Request request) async {
    final off = _noConsole();
    if (off != null) return off;
    return _json({
      'tables': [
        for (final t in dbConsole!.tables())
          {
            'name': t.name,
            'rows': t.rows,
            'protected': protectedTables.contains(t.name),
          },
      ],
    });
  }

  Future<Response> _adminRows(Request request, String table) async {
    final off = _noConsole();
    if (off != null) return off;
    try {
      final r = dbConsole!.rows(table,
          offset: _int(request, 'offset', 0),
          limit: _int(request, 'limit', adminPageSize),
          q: request.url.queryParameters['q']);
      return _json({'columns': r.columns, 'rows': r.rows, 'total': r.total});
    } on DbConsoleError catch (e) {
      return _consoleError(e);
    }
  }

  Future<Response> _adminRow(
      Request request, String table, String rowid) async {
    final off = _noConsole();
    if (off != null) return off;
    final id = int.tryParse(rowid);
    if (id == null) return _bad('rowid 無效');
    try {
      final r = dbConsole!.row(table, id);
      if (r == null) return _bad('搵唔到', code: 'NOT_FOUND', status: 404);
      return _json({'row': r});
    } on DbConsoleError catch (e) {
      return _consoleError(e);
    }
  }

  Future<Response> _adminUpdateRow(
      Request request, String table, String rowid) async {
    final off = _noConsole();
    if (off != null) return off;
    final id = int.tryParse(rowid);
    final body = _body(request, await request.readAsString());
    if (id == null || body == null) return _bad('請求無效');
    if (body['confirm'] != true) return _bad('要確認', code: 'CONFIRM_REQUIRED');
    final values = body['values'];
    if (values is! Map<String, dynamic>) return _bad('values 無效');
    try {
      final (before, after) = dbConsole!.updateRow(table, id, values);
      _audit(request, 'db.update',
          target: '$table#$id', before: before, after: after);
      return _json({'row': after});
    } on DbConsoleError catch (e) {
      return _consoleError(e);
    } on SqliteException catch (e) {
      if (isUsernameConflict(e)) return usernameTakenResponse();
      return _bad(e.message, code: 'SQL_ERROR');
    }
  }

  Future<Response> _adminDeleteRow(
      Request request, String table, String rowid) async {
    final off = _noConsole();
    if (off != null) return off;
    final id = int.tryParse(rowid);
    if (id == null) return _bad('rowid 無效');
    if (request.url.queryParameters['confirm'] != 'true') {
      return _bad('要確認', code: 'CONFIRM_REQUIRED');
    }
    try {
      final before = dbConsole!.deleteRow(table, id);
      _audit(request, 'db.delete', target: '$table#$id', before: before);
      return _json({'deleted': true});
    } on DbConsoleError catch (e) {
      return _consoleError(e);
    } on SqliteException catch (e) {
      return _bad(e.message, code: 'SQL_ERROR');
    }
  }

  Future<Response> _adminQuery(Request request) async {
    final off = _noConsole();
    if (off != null) return off;
    final body = _body(request, await request.readAsString());
    final sql = (body?['sql'] as String? ?? '').trim();
    if (sql.isEmpty) return _bad('冇 SQL');
    try {
      final r = await dbConsole!.readQuery(sql);
      _audit(request, 'db.query', after: {'sql': sql, 'rows': r.rows.length});
      return _json(r.toJson());
    } on DbConsoleError catch (e) {
      _audit(request, 'db.query.rejected', after: {'sql': sql, 'code': e.code});
      return _consoleError(e);
    }
  }

  Future<Response> _adminExecute(Request request) async {
    final off = _noConsole();
    if (off != null) return off;
    final body = _body(request, await request.readAsString());
    final sql = (body?['sql'] as String? ?? '').trim();
    if (body?['confirm'] != adminSqlConfirmText) {
      return _bad('要打「$adminSqlConfirmText」確認', code: 'CONFIRM_REQUIRED');
    }
    // 執行之前先記低（就算之後出錯都有紀錄）
    _audit(request, 'db.execute', after: {'sql': sql});
    try {
      final (backup, changes) = dbConsole!.execute(sql);
      _audit(request, 'db.execute.done',
          after: {'backup': backup, 'changes': changes});
      return _json({'backup': backup, 'changes': changes});
    } on DbConsoleError catch (e) {
      _audit(request, 'db.execute.failed', after: {'error': e.message});
      return _consoleError(e);
    }
  }

  Future<Response> _adminBackups(Request request) async {
    final off = _noConsole();
    if (off != null) return off;
    return _json({
      'backups': [
        for (final b in dbConsole!.backups())
          {'name': b.name, 'bytes': b.bytes, 'at': b.at.millisecondsSinceEpoch},
      ],
    });
  }

  Future<Response> _adminCreateBackup(Request request) async {
    final off = _noConsole();
    if (off != null) return off;
    final name = dbConsole!.backup(label: 'manual');
    _audit(request, 'db.backup', after: {'backup': name});
    return _json({'backup': name});
  }

  Future<Response> _adminDownloadBackup(Request request, String name) async {
    final off = _noConsole();
    if (off != null) return off;
    final f = dbConsole!.backupFile(name);
    if (f == null) return _bad('搵唔到', code: 'NOT_FOUND', status: 404);
    _audit(request, 'db.backup.download', target: name);
    return Response.ok(f.openRead(), headers: {
      'content-type': 'application/vnd.sqlite3',
      'content-disposition': 'attachment; filename="$name"',
      'content-length': '${f.lengthSync()}',
    });
  }

  // ---------- 紀錄 ----------

  Future<Response> _adminAudit(Request request) async {
    final q = request.url.queryParameters['q']?.trim();
    return _json({
      'entries': [
        for (final e in auditLog.list(
            offset: _int(request, 'offset', 0),
            limit: adminPageSize,
            q: q == null || q.isEmpty ? null : q))
          e.toJson(),
      ],
    });
  }
}
