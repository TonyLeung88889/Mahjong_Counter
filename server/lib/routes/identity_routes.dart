part of '../api.dart';

/// 支援嘅外部登入。
const loginProviders = {'google', 'apple'};

/// 自動產生用戶名：前綴最長幾多字。
const _generatedUsernameMax = 12;

/// Google／Apple 登入同帳號連結。
///
/// 原則：外部帳號（provider + sub）只認 identities 表；**唔會**因為 email
/// 一樣就自動併入現有帳號，一定要用戶登入咗自己去「連結」。
/// 一個電郵一個帳號：新外部登入用供應商驗證咗嘅電郵開帳號；個電郵已經屬於
/// 另一個帳號就回 409 EMAIL_IN_USE（唔開第二個、唔自動合併）。
/// Apple 私人轉發地址照計做一個電郵。
extension IdentityRoutes on Api {
  IdTokenVerifier? _verifierFor(String provider) => switch (provider) {
        'google' => googleIds,
        'apple' => appleIds,
        _ => null,
      };

  /// 驗證 body 入面嘅 token；失敗就回 Response。
  Future<(VerifiedIdentity?, Response?)> _verifyBody(
    String provider,
    Map<String, dynamic> body,
  ) async {
    final verifier = _verifierFor(provider);
    if (verifier == null) {
      return (null, _json({'error': '唔支援'}, status: 404));
    }
    final token = (body['idToken'] ?? body['identityToken']) as String?;
    if (token == null || token.isEmpty) {
      return (null, _json({'error': '冇 token'}, status: 400));
    }
    try {
      final id = await verifier.verify(
        token,
        rawNonce: body['rawNonce'] as String?,
      );
      return (id, null);
    } on NotConfiguredException {
      return (
        null,
        _json({'error': '伺服器未設定$provider登入', 'code': 'NOT_CONFIGURED'},
            status: 503),
      );
    } on IdTokenException {
      return (
        null,
        _json({'error': '登入驗證失敗', 'code': 'INVALID_TOKEN'}, status: 401),
      );
    } on Exception {
      return (
        null,
        _json({'error': '暫時連唔到$provider', 'code': 'PROVIDER_UNAVAILABLE'},
            status: 502),
      );
    }
  }

  String? _identityOwner(String provider, String sub) {
    final rows = db.select(
      'SELECT user_id FROM identities WHERE provider = ? AND provider_sub = ?',
      [provider, sub],
    );
    return rows.isEmpty ? null : rows.first['user_id'] as String;
  }

  void _insertIdentity(String userId, VerifiedIdentity id) {
    db.execute(
      'INSERT INTO identities (provider, provider_sub, user_id, email, linked_at) '
      'VALUES (?, ?, ?, ?, ?)',
      [
        id.provider,
        id.subject,
        userId,
        id.email,
        _clock().millisecondsSinceEpoch,
      ],
    );
  }

  /// Android「用 Apple 登入」網頁流程：Apple form_post 去呢度，再 redirect
  /// 返 App（sign_in_with_apple 嘅 intent）。唔驗 token：App 拎到之後會再
  /// 經 /auth/apple 交返嚟驗。
  Future<Response> _appleWebCallback(Request request) async {
    final pkg = androidPackage;
    if (pkg == null || !isValidAndroidPackage(pkg)) {
      return _json({'code': 'NOT_CONFIGURED'}, status: 503);
    }
    final rawBytes = await _readLimited(request, maxAppleCallbackBytes);
    if (rawBytes == null) {
      return _json({'error': '表單太大'}, status: 413);
    }
    final form = utf8.decode(rawBytes, allowMalformed: true);
    final safeQuery = sanitizeAppleCallbackQuery(form);
    return Response.found(
      'intent://callback?$safeQuery#Intent;package=$pkg;'
      'scheme=signinwithapple;end',
    );
  }

  /// 供應商驗證咗嘅電郵（Apple 俾嘅電郵一定驗證過，包括私人轉發地址）。
  static String? _providerEmail(VerifiedIdentity id) {
    final e = id.email;
    if (e == null || !isValidEmail(e)) return null;
    final verified = id.emailVerified || id.provider == 'apple';
    return verified ? normalizeEmail(e) : null;
  }

  /// 帳號未有已驗證電郵、而供應商電郵冇人用 → 寫入（唔覆蓋已有嘅）。
  void _adoptProviderEmail(String userId, VerifiedIdentity id) {
    final email = _providerEmail(id);
    if (email == null || _emailVerified(userId)) return;
    if (_emailOwner(emailKey(email)) != null) return;
    _setVerifiedEmail(userId, email);
  }

  /// POST /auth/google、/auth/apple：已連結就登入；未見過就用供應商電郵開
  /// 新帳號（電郵已有帳號 → 409，請登入嗰個帳號再連結）。
  Future<Response> _socialLogin(Request request, String provider) async {
    final (body, bodyErr) = await _readJsonBody(request);
    if (bodyErr != null || body == null) {
      return bodyErr ?? _json({'error': 'JSON 無效'}, status: 400);
    }
    final (id, error) = await _verifyBody(provider, body);
    if (error != null) return error;
    var userId = _identityOwner(provider, id!.subject);
    final created = userId == null;
    if (userId != null) {
      _adoptProviderEmail(userId, id);
    } else {
      final email = _providerEmail(id);
      if (email == null) {
        return _json(
          {'error': '$provider 冇俾已驗證電郵', 'code': 'PROVIDER_EMAIL_MISSING'},
          status: 400,
        );
      }
      if (_emailOwner(emailKey(email)) != null) {
        return _emailInUseForProvider(provider);
      }
      if (!rateLimiter.hit(
          'signup:ip:${_clientIp(request)}', limits.signupsPerIp)) {
        return _rateLimited();
      }
      db.execute('BEGIN IMMEDIATE');
      try {
        userId = _createSocialUser(id, body['displayName'] as String?);
        _insertIdentity(userId, id);
        if (!_setVerifiedEmail(userId, email)) {
          db.execute('ROLLBACK');
          return _emailInUseForProvider(provider);
        }
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    }
    if (_isDisabled(userId)) return _accountDisabled();
    return _json({
      'token': _issue(userId),
      'user': _userById(userId) ?? {},
      'created': created,
      'ttlDays': tokenTtl.inDays,
    });
  }

  Response _emailInUseForProvider(String provider) => _json(
        {
          'error': '呢個電郵已經有帳號，請登入嗰個帳號再連結',
          'code': 'EMAIL_IN_USE',
          'provider': provider,
        },
        status: 409,
      );

  /// 開新帳號（冇密碼：password_hash 留空，只可以用外部登入）。
  String _createSocialUser(VerifiedIdentity id, String? displayName) {
    final userId = newId();
    final name = sanitizeSingleLine(displayName ?? id.name ?? '', maxLength: 40);
    final username = _freeUsername(id);
    db.execute(
      '''
INSERT INTO users (id, username, password_hash, salt, display_name, created_at)
VALUES (?, ?, '', '', ?, ?)
''',
      [
        userId,
        username,
        name.isEmpty ? username : name,
        _clock().millisecondsSinceEpoch,
      ],
    );
    return userId;
  }

  /// 由 email 前綴砌一個未用嘅用戶名（只係預設，用戶唔使記）。
  String _freeUsername(VerifiedIdentity id) {
    final local = (id.email ?? '').split('@').first.toLowerCase();
    var base = local.replaceAll(RegExp(r'[^a-z0-9_]'), '');
    if (base.length < 3) base = id.provider;
    if (base.length > _generatedUsernameMax) {
      base = base.substring(0, _generatedUsernameMax);
    }
    final rng = Random.secure();
    while (true) {
      final candidate = '${base}_${1000 + rng.nextInt(9000)}';
      if (!usernameTaken(db, candidate)) return candidate;
    }
  }

  bool _hasPassword(String userId) {
    final rows = db.select(
      'SELECT password_hash FROM users WHERE id = ?',
      [userId],
    );
    return rows.isNotEmpty &&
        (rows.first['password_hash'] as String).isNotEmpty;
  }

  List<Map<String, dynamic>> _identitiesOf(String userId) => [
        for (final r in db.select(
          'SELECT provider, email, linked_at FROM identities '
          'WHERE user_id = ? ORDER BY linked_at',
          [userId],
        ))
          {
            'provider': r['provider'],
            'email': r['email'],
            'linkedAt': r['linked_at'],
          },
      ];

  Future<Response> _listIdentities(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    return _json({
      'hasPassword': _hasPassword(uid),
      'identities': _identitiesOf(uid),
    });
  }

  /// POST /me/identities/<provider>：將外部帳號連到而家登入緊嘅帳號。
  Future<Response> _linkIdentity(Request request, String provider) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final (id, error) = await _verifyBody(provider, body);
    if (error != null) return error;
    final owner = _identityOwner(provider, id!.subject);
    if (owner == uid) return _listIdentities(request);
    if (owner != null) {
      return _json(
        {'error': '呢個帳號已經連結咗另一個用戶', 'code': 'IDENTITY_IN_USE'},
        status: 409,
      );
    }
    final already = db.select(
      'SELECT 1 FROM identities WHERE user_id = ? AND provider = ?',
      [uid, provider],
    );
    if (already.isNotEmpty) {
      return _json(
        {'error': '已經連結咗另一個帳號，請先解除', 'code': 'PROVIDER_ALREADY_LINKED'},
        status: 409,
      );
    }
    _insertIdentity(uid, id);
    _adoptProviderEmail(uid, id);
    return _listIdentities(request);
  }

  /// DELETE /me/identities/<provider>：唔可以解除最後一個登入方法。
  Future<Response> _unlinkIdentity(Request request, String provider) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final mine = _identitiesOf(uid);
    if (!mine.any((i) => i['provider'] == provider)) {
      return _json({'error': '未連結'}, status: 404);
    }
    final methods = mine.length + (_hasPassword(uid) ? 1 : 0);
    if (methods <= 1) {
      return _json(
        {'error': '至少要留一個登入方法', 'code': 'LAST_LOGIN_METHOD'},
        status: 400,
      );
    }
    db.execute(
      'DELETE FROM identities WHERE user_id = ? AND provider = ?',
      [uid, provider],
    );
    return _listIdentities(request);
  }
}
