part of '../api.dart';

/// 電郵驗證、改電郵、忘記密碼、防濫用。
///
/// 規則：一個帳號一個**已驗證**電郵（users.email_key UNIQUE）；未驗證嘅電郵
/// 只喺 email_codes，唔會霸住個地址。未驗證唔可以用網上功能（403
/// EMAIL_UNVERIFIED），本機記分照用。冇設定寄信就唔開新帳號（503）。
extension EmailRoutes on Api {
  /// 網上功能：要已驗證電郵 + Premium。
  Function online(Function handler) {
    final inner = premium(handler);
    return (Request request, [String? a, String? b]) {
      final uid = _userId(request);
      if (uid != null && requireVerifiedEmail && !_emailVerified(uid)) {
        return _json(
          {'error': '要先驗證電郵', 'code': 'EMAIL_UNVERIFIED'},
          status: 403,
        );
      }
      return Function.apply(
          inner, [request, if (a != null) a, if (b != null) b]);
    };
  }

  bool _emailVerified(String uid) => db.select(
        'SELECT 1 FROM users WHERE id = ? AND email_key IS NOT NULL',
        [uid],
      ).isNotEmpty;

  /// 自己睇到嘅帳號資料（有電郵；俾其他人睇嘅 [_publicUser] 冇）。
  Map<String, dynamic> _selfUser(String uid) {
    final rows = db.select('SELECT * FROM users WHERE id = ?', [uid]);
    if (rows.isEmpty) return {};
    final r = rows.first;
    final pending = emailCodes.pending(CodePurpose.verify, uid);
    return {
      ..._publicUser(r),
      'email': r['email'],
      'emailVerified': r['email_key'] != null,
      'pushEnabled': (r['push_enabled'] as int?) != 0,
      // 只有伺服器設定嘅管理員先會有；App 見到先顯示「管理後台」入口
      if (r['role'] == adminRole && r['email_key'] != null) 'role': adminRole,
      if (pending != null && pending.email != r['email'])
        'pendingEmail': pending.email,
    };
  }

  /// 經 Cloudflare Tunnel 入嚟時（連線來自本機）用 CF-Connecting-IP；
  /// 直接連就用連線地址。外面嘅人冒充唔到個 header。
  String _clientIp(Request request) {
    final info = request.context['shelf.io.connection_info'];
    final remote = info is HttpConnectionInfo ? info.remoteAddress : null;
    final viaLocalProxy = remote == null || remote.isLoopback;
    final forwarded = request.headers['cf-connecting-ip']?.trim();
    if (viaLocalProxy && forwarded != null && forwarded.isNotEmpty) {
      return forwarded;
    }
    return remote?.address ?? 'local';
  }

  Response _rateLimited([Duration? retryAfter]) => _json(
        {
          'error': '太多次，請稍後再試',
          'code': 'RATE_LIMITED',
          if (retryAfter != null) 'retryAfter': retryAfter.inSeconds + 1,
        },
        status: 429,
      );

  Response _mailNotConfigured() => _json(
        {'error': '伺服器未設定寄信', 'code': 'MAIL_NOT_CONFIGURED'},
        status: 503,
      );

  /// 呢個電郵已經屬於其他帳號？
  String? _emailOwner(String key) {
    final rows = db.select('SELECT id FROM users WHERE email_key = ?', [key]);
    return rows.isEmpty ? null : rows.first['id'] as String;
  }

  /// 開碼 + 寄信（已檢查冷卻同次數限制）；寄唔到就作廢個碼。
  Future<Response?> _sendCode(
    Request request,
    CodePurpose purpose, {
    required String userId,
    required String email,
  }) async {
    if (!mailer.configured) return _mailNotConfigured();
    final wait = emailCodes.cooldownLeft(purpose, userId: userId);
    if (wait != null) return _rateLimited(wait);
    final key = emailKey(email);
    if (!rateLimiter.allows(
            'code:ip:${_clientIp(request)}', limits.codesPerIp) ||
        !rateLimiter.allows('code:email:$key', limits.codesPerEmail)) {
      return _rateLimited();
    }
    rateLimiter.hit('code:ip:${_clientIp(request)}', limits.codesPerIp);
    rateLimiter.hit('code:email:$key', limits.codesPerEmail);
    final code =
        emailCodes.issue(purpose, userId: userId, email: email, emailKey: key);
    try {
      await mailer.send(codeEmail(email, code, purpose, codeTtl));
    } on MailerException catch (e) {
      stderr.writeln('[mail] failed (${purpose.name}): $e');
      emailCodes.cancel(purpose, userId);
      return _json({'error': '寄唔到電郵', 'code': 'MAIL_FAILED'}, status: 502);
    }
    return null;
  }

  Response _codeError(CodeCheck c) => switch (c) {
        CodeCheck.expired =>
          _json({'error': '驗證碼過咗期', 'code': 'CODE_EXPIRED'}, status: 400),
        CodeCheck.tooManyAttempts => _json(
            {'error': '試太多次，請重新寄', 'code': 'CODE_TOO_MANY_ATTEMPTS'},
            status: 400),
        CodeCheck.missing =>
          _json({'error': '請先寄驗證碼', 'code': 'CODE_MISSING'}, status: 400),
        _ => _json({'error': '驗證碼唔啱', 'code': 'CODE_INVALID'}, status: 400),
      };

  /// POST /me/email {email}：加／改電郵，寄驗證碼去新地址（驗證咗先生效）。
  Future<Response> _requestEmail(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final raw = body['email'] as String? ?? '';
    if (!isValidEmail(raw)) {
      return _json({'error': '電郵格式唔啱', 'code': 'EMAIL_INVALID'}, status: 400);
    }
    final email = normalizeEmail(raw);
    final owner = _emailOwner(emailKey(email));
    if (owner != null && owner != uid) {
      return _json({'error': '呢個電郵已經有帳號用緊', 'code': 'EMAIL_IN_USE'},
          status: 409);
    }
    if (owner == uid) return _json({'user': _selfUser(uid)});
    final err =
        await _sendCode(request, CodePurpose.verify, userId: uid, email: email);
    return err ?? _json({'user': _selfUser(uid), 'sent': true});
  }

  /// POST /me/email/resend：再寄去等緊驗證嘅地址。
  Future<Response> _resendEmail(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final pending = emailCodes.latestEmail(CodePurpose.verify, uid);
    if (pending == null) {
      return _json({'error': '請先輸入電郵', 'code': 'CODE_MISSING'}, status: 400);
    }
    final err = await _sendCode(request, CodePurpose.verify,
        userId: uid, email: pending);
    return err ?? _json({'user': _selfUser(uid), 'sent': true});
  }

  /// POST /me/email/verify {code}
  Future<Response> _verifyEmail(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final (result, email) = emailCodes
        .check(CodePurpose.verify, body['code'] as String? ?? '', userId: uid);
    if (result != CodeCheck.ok) return _codeError(result);
    final changing = _emailVerified(uid);
    if (!_setVerifiedEmail(uid, email!)) {
      return _json({'error': '呢個電郵已經有帳號用緊', 'code': 'EMAIL_IN_USE'},
          status: 409);
    }
    if (changing) {
      // 改電郵：其他裝置要重新登入（呢部機繼續用）
      db.execute(
        'DELETE FROM tokens WHERE user_id = ? AND token != ?',
        [uid, tokenDigest(_bearer(request)!)],
      );
    }
    return _json({'user': _selfUser(uid)});
  }

  /// 寫入已驗證電郵；撞 UNIQUE（被人搶先）就回 false。
  bool _setVerifiedEmail(String uid, String email) {
    try {
      db.execute(
        'UPDATE users SET email = ?, email_key = ?, email_verified_at = ? '
        'WHERE id = ?',
        [email, emailKey(email), _clock().millisecondsSinceEpoch, uid],
      );
      return true;
    } on SqliteException {
      return false;
    }
  }

  /// POST /auth/password/forgot {email}：有呢個已驗證電郵就寄重設碼。
  /// 唔透露個電郵有冇帳號（都回 ok）。
  Future<Response> _forgotPassword(Request request) async {
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final raw = body['email'] as String? ?? '';
    if (!isValidEmail(raw)) {
      return _json({'error': '電郵格式唔啱', 'code': 'EMAIL_INVALID'}, status: 400);
    }
    if (!mailer.configured) return _mailNotConfigured();
    if (!rateLimiter.hit(
        'reset:ip:${_clientIp(request)}', limits.resetsPerIp)) {
      return _rateLimited();
    }
    final rows = db.select(
      'SELECT id, email FROM users WHERE email_key = ?',
      [emailKey(raw)],
    );
    if (rows.isNotEmpty) {
      // 冷卻／次數限制／寄唔到都唔講：回應同冇帳號一樣
      await _sendCode(request, CodePurpose.reset,
          userId: rows.first['id'] as String,
          email: rows.first['email'] as String);
    }
    return _json({'ok': true});
  }

  /// POST /auth/password/verify {email, code}：驗證碼啱就回一次性
  /// resetToken（10 分鐘），再用嚟設定新密碼。錯一律 CODE_INVALID 類。
  Future<Response> _verifyResetCode(Request request) async {
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final user = _userByEmail(body['email'] as String? ?? '');
    if (user == null) return _codeError(CodeCheck.invalid);
    final (uid, email) = user;
    final (result, _) = emailCodes
        .check(CodePurpose.reset, body['code'] as String? ?? '', userId: uid);
    if (result != CodeCheck.ok) return _codeError(result);
    final ticket = emailCodes.issue(CodePurpose.resetTicket,
        userId: uid,
        email: email,
        emailKey: emailKey(email),
        secret: randomToken());
    return _json({'resetToken': ticket});
  }

  (String, String)? _userByEmail(String raw) {
    final rows = db.select(
      'SELECT id, email FROM users WHERE email_key = ?',
      [emailKey(raw)],
    );
    if (rows.isEmpty) return null;
    return (rows.first['id'] as String, rows.first['email'] as String);
  }

  /// POST /auth/password/reset {email, resetToken, password}
  /// （或者一步過 {email, code, password}）：改密碼、登出全部裝置、回新 token。
  Future<Response> _resetPassword(Request request) async {
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final password = body['password'] as String? ?? '';
    if (password.length < minPasswordLength) {
      return _json({'error': '密碼至少 $minPasswordLength 字'}, status: 400);
    }
    final user = _userByEmail(body['email'] as String? ?? '');
    if (user == null) return _codeError(CodeCheck.invalid);
    final (uid, _) = user;
    final ticket = body['resetToken'] as String?;
    final (result, _) = ticket != null
        ? emailCodes.check(CodePurpose.resetTicket, ticket, userId: uid)
        : emailCodes.check(CodePurpose.reset, body['code'] as String? ?? '',
            userId: uid);
    if (result != CodeCheck.ok) return _codeError(result);
    db.execute(
      "UPDATE users SET password_hash = ?, salt = '' WHERE id = ?",
      [passwordHasher.hash(password), uid],
    );
    // 改咗密碼：全部裝置要重新登入；登入錯誤次數清零
    db.execute('DELETE FROM tokens WHERE user_id = ?', [uid]);
    final row = db.select(
        'SELECT username, email_key FROM users WHERE id = ?', [uid]).first;
    loginThrottle.recordSuccess(row['username'] as String);
    loginThrottle.recordSuccess(row['email_key'] as String);
    if (_isDisabled(uid)) return _accountDisabled();
    return _json({
      'token': _issue(uid),
      'user': _selfUser(uid),
      'ttlDays': tokenTtl.inDays,
    });
  }
}
