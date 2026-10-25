import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:sqlite3/sqlite3.dart';

import 'abuse/rate_limiter.dart';
import 'admin/admin_accounts.dart';
import 'admin/audit_log.dart';
import 'admin/db_console.dart';
import 'auth.dart';
import 'auth/email.dart';
import 'auth/email_codes.dart';
import 'auth/id_tokens.dart';
import 'auth/passwords.dart';
import 'auth/usernames.dart';
import 'billing/apple_jws.dart';
import 'billing/entitlements.dart';
import 'billing/rtdn_auth.dart';
import 'billing/store_clients.dart';
import 'mail/mailer.dart';
import 'sessions/live_seats.dart';
import 'web/web_app.dart';
import 'web/web_session.dart';

part 'routes/account_routes.dart';
part 'routes/admin_routes.dart';
part 'routes/billing_routes.dart';
part 'routes/email_routes.dart';
part 'routes/identity_routes.dart';

/// 頭像最大 512 KB（App 會先裁成 256×256 JPEG，通常 20–40 KB）。
const maxAvatarBytes = 512 * 1024;

/// 一場牌局上傳最大 64 KB。
const maxSessionBytes = 64 * 1024;

/// 用戶名最少字數。
const minUsernameLength = 3;

/// 密碼最少字數。
const minPasswordLength = 4;

/// 伺服器未設定商店收費（例如未有 Google Play 設定）時，App 撳訂閱見到嘅字。
const billingNotConfiguredMessage = '網上訂閱暫時未開放，請搵管理員開通 Premium';

/// 一次問幾多個人嘅牌局狀態。
const maxLiveStatusIds = 50;

class Api {
  Api(
    this.db, {
    String? avatarDir,
    this.tokenTtl = const Duration(days: 90),
    this.webDir,
    DateTime Function()? clock,
    this.googleIds,
    this.appleIds,
    this.playStore = const UnconfiguredPlayStore(),
    this.appStore = const UnconfiguredAppStore(),
    this.requirePremium = true,
    this.premiumTestUsers = const {},
    this.rtdnPushToken,
    this.androidPackage,
    this.mailer = const UnconfiguredMailer(),
    this.limits = const AbuseLimits(),
    this.requireVerifiedEmail = true,
    this.passwordHasher = const Argon2idHasher(),
    this.rtdnAuth,
    SignedPayloadVerifier? appleNotifications,
    this.dbPath,
  })  : _clock = clock ?? DateTime.now,
        adminAccounts = AdminAccounts(db, passwordHasher, clock: clock),
        auditLog = AuditLog(db, clock: clock),
        dbConsole =
            dbPath == null ? null : DbConsole(db, dbPath: dbPath, clock: clock),
        appleNotifications =
            appleNotifications ?? AppleJwsVerifier(clock: clock),
        loginThrottle = LoginThrottle(db, clock: clock),
        avatarDir = Directory(avatarDir ?? 'data/avatars'),
        entitlements = EntitlementRepository(db, clock: clock),
        emailCodes = EmailCodeRepository(db, clock: clock),
        rateLimiter = RateLimiter(db, clock: clock),
        liveSeats = LiveSeatRepository(db, clock: clock);
  final Database db;

  /// 資料庫檔案（管理後台唯讀 SQL／備份用；null = 停用嗰啲功能）。
  final String? dbPath;

  /// 管理員角色（只喺伺服器設定）。
  final AdminAccounts adminAccounts;

  /// 管理員操作紀錄（只可以加）。
  final AuditLog auditLog;

  /// 管理後台資料庫工具。
  final DbConsole? dbConsole;

  /// 伺服器開始時間（管理後台總覽）。
  final DateTime startedAt = DateTime.now();

  /// 寄驗證碼（冇設定 = 唔開新帳號、唔寄碼）。
  final Mailer mailer;

  /// 防濫用次數限制。
  final AbuseLimits limits;

  /// true = 網上功能要已驗證電郵。只有舊測試先會關；正式伺服器一定開。
  final bool requireVerifiedEmail;

  /// Play RTDN：驗 Pub/Sub 嘅 Google OIDC JWT。
  final RtdnAuth? rtdnAuth;

  /// App Store 通知 JWS 驗證（預設釘 Apple Root CA G3）。
  final SignedPayloadVerifier appleNotifications;

  /// 密碼 hash（Argon2id）。
  final PasswordHasher passwordHasher;

  /// 登入錯太多次就逐步加長等候。
  final LoginThrottle loginThrottle;

  /// 搵唔到帳號時用嚟「照計一次」嘅假 hash（唔對應任何密碼）。
  late final String _dummyPasswordHash = passwordHasher.hash(randomToken());

  final EmailCodeRepository emailCodes;
  final RateLimiter rateLimiter;

  /// 一人一場進行中牌局。
  final LiveSeatRepository liveSeats;

  /// Google／Apple ID token 驗證（null = 唔支援）。
  final IdTokenVerifier? googleIds;
  final IdTokenVerifier? appleIds;

  /// 商店 API（未設定就係 Unconfigured*，verify 會回 503）。
  final PlayStoreClient playStore;
  final AppStoreClient appStore;
  final EntitlementRepository entitlements;

  /// false = 所有網上功能免費（自己架伺服器、舊版相容）。
  final bool requirePremium;

  /// 測試帳號（用戶名）：唔使訂閱都當 Premium。只由伺服器環境變數設定。
  final Set<String> premiumTestUsers;

  /// Google Play RTDN push 網址要帶嘅 ?token=。
  final String? rtdnPushToken;

  /// Android 包名：Apple 網頁登入完 redirect 返 App 用。
  final String? androidPackage;

  /// 登入有效期：每次用都會順延（滑動到期）；超過冇用先要重新登入。
  final Duration tokenTtl;
  final DateTime Function() _clock;

  /// 頭像存放位置，預設 `server/data/avatars`（Docker 入面係 `/data/avatars`）。
  final Directory avatarDir;

  /// 網頁版檔案（`flutter build web` 輸出，Docker 入面係 server/web）。
  /// null／唔存在 = `/app` 回 404，API 照用。
  final Directory? webDir;

  Handler get handler {
    final router = Router()
      ..get('/health', (_) => _json({'ok': true}))
      ..post('/register', _register)
      ..post('/login', _login)
      ..post('/auth/refresh', _refresh)
      ..post('/logout', _logout)
      ..get('/me', _me)
      ..patch('/me', _updateMe)
      ..post('/me/email', _requestEmail)
      ..post('/me/email/resend', _resendEmail)
      ..post('/me/email/verify', _verifyEmail)
      ..post('/auth/password/forgot', _forgotPassword)
      ..post('/auth/password/verify', _verifyResetCode)
      ..post('/auth/password/reset', _resetPassword)
      ..post('/auth/apple/callback', _appleWebCallback)
      ..post('/auth/<provider>', _socialLogin)
      ..get('/me/identities', _listIdentities)
      ..post('/me/identities/<provider>', _linkIdentity)
      ..delete('/me/identities/<provider>', _unlinkIdentity)
      ..get('/billing/status', _billingStatusRoute)
      ..post('/billing/verify', _verifyPurchase)
      ..post('/billing/google/rtdn', _playRtdn)
      ..post('/billing/apple/notifications', _appleNotification)
      ..get('/users', online(_searchUsers))
      ..get('/friends', online(_friends))
      ..post('/friends/request', online(_request))
      ..post('/friends/accept', online(_accept))
      ..post('/friends/reject', online(_reject))
      ..post('/friends/cancel', online(_cancel))
      ..get('/friends/suggestions', online(_suggestions))
      ..post('/friends/suggestions/<id>/dismiss', online(_dismissSuggestion))
      ..delete('/friends/<id>', online(_deleteFriend))
      ..post('/users/<id>/block', online(_block))
      ..delete('/users/<id>/block', online(_unblock))
      ..post('/me/avatar', online(_uploadAvatar))
      ..delete('/me/avatar', online(_deleteAvatar))
      ..get('/users/<id>/avatar', online(_getAvatar))
      ..put('/sessions/<id>', online(_putSession))
      ..get('/me/sessions', online(_mySessions))
      ..get('/me/live-sessions', online(_myLiveSessions))
      ..get('/sessions/<id>', online(_getSession))
      ..post('/sessions/<id>/host', online(_transferHost))
      // 刪自己嘅牌局唔使 Premium（訂閱過期都可以清走）
      ..delete('/sessions/<id>', _deleteSession)
      ..delete('/me', _deleteAccount)
      ..get('/users/<id>/head-to-head', online(_headToHead))
      ..post('/users/live-status', online(_liveStatus));
    _mountAdmin(router);

    final api = const Pipeline()
        .addMiddleware(_cors)
        .addMiddleware(logRequests())
        .addMiddleware(webSession(ttl: tokenTtl))
        .addHandler(router.call);
    final web = const Pipeline().addMiddleware(logRequests()).addHandler(
        webDir == null
            ? (_) => Response.notFound('網頁版未裝', headers: webSecurityHeaders)
            : webAppHandler(webDir!));
    // `/app`、`/app/...` = 網頁版；`/` 轉去網頁版；其他全部係 API（包括 /admin/*）
    return (request) {
      final path = request.requestedUri.path;
      if (isWebAppPath(path)) return web(request);
      if (path == '/' && request.method == 'GET') {
        return Response.found('$webAppPrefix/');
      }
      return api(request);
    };
  }

  Middleware get _cors => (inner) {
        return (request) async {
          if (request.method == 'OPTIONS') {
            return Response.ok('', headers: _headers);
          }
          final res = await inner(request);
          // 圖片已經有自己 content-type，只補 CORS。
          final type = res.headers['content-type'] ?? '';
          // 圖片同備份檔（下載）保留自己嘅 content-type
          final binary =
              type.startsWith('image/') || type == 'application/vnd.sqlite3';
          return res.change(headers: binary ? _corsHeaders : _headers);
        };
      };

  static const _corsHeaders = {
    'access-control-allow-origin': '*',
    'access-control-allow-headers': 'Authorization, Content-Type',
    'access-control-allow-methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
  };

  Map<String, String> get _headers => {
        'content-type': 'application/json; charset=utf-8',
        ..._corsHeaders,
      };

  Response _json(Object? body, {int status = 200}) => Response(status,
      body: jsonEncode(body ?? {'error': '空回應'}), headers: _headers);

  Map<String, dynamic>? _body(Request request, String raw) {
    if (raw.isEmpty) return {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  String? _userId(Request request) {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('Bearer ')) return null;
    final token = tokenDigest(header.substring(7));
    final rows = db.select(
      'SELECT t.user_id, t.created_at, t.last_used_at, u.disabled_at '
      'FROM tokens t LEFT JOIN users u ON u.id = t.user_id WHERE t.token = ?',
      [token],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    if (row['disabled_at'] != null) return null;
    final now = _clock().millisecondsSinceEpoch;
    final last = (row['last_used_at'] as int?) ?? (row['created_at'] as int);
    if (now - last > tokenTtl.inMilliseconds) {
      db.execute('DELETE FROM tokens WHERE token = ?', [token]);
      return null;
    }
    // 一日最多寫一次，唔好每個 request 都寫 DB
    if (now - last > const Duration(days: 1).inMilliseconds) {
      db.execute(
        'UPDATE tokens SET last_used_at = ? WHERE token = ?',
        [now, token],
      );
    }
    return row['user_id'] as String;
  }

  String? _bearer(Request request) {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('Bearer ')) return null;
    return header.substring(7);
  }

  /// 換一條新 token（舊嗰條即時作廢），App 定期叫，保持長期登入。
  Future<Response> _refresh(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '登入已過期'}, status: 401);
    db.execute(
        'DELETE FROM tokens WHERE token = ?', [tokenDigest(_bearer(request)!)]);
    final token = _issue(uid);
    return _json({
      'token': token,
      'user': _userById(uid) ?? {},
      'ttlDays': tokenTtl.inDays,
    });
  }

  Future<Response> _logout(Request request) async {
    final token = _bearer(request);
    if (token != null) {
      db.execute('DELETE FROM tokens WHERE token = ?', [tokenDigest(token)]);
    }
    return _json({'ok': true});
  }

  Map<String, dynamic> _publicUser(Row row) => {
        'id': row['id'],
        'username': row['username'],
        'displayName': row['display_name'],
        'avatarVersion': row['avatar_version'],
      };

  /// 註冊：一定要電郵；開帳號同時寄驗證碼。驗證咗先用得網上功能。
  /// 冇設定寄信就唔開（503），寄唔到就唔留低個帳號。
  Future<Response> _register(Request request) async {
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final username = (body['username'] as String? ?? '').trim().toLowerCase();
    final password = body['password'] as String? ?? '';
    final displayName = (body['displayName'] as String? ?? username).trim();
    final rawEmail = body['email'] as String? ?? '';
    if (username.length < minUsernameLength ||
        password.length < minPasswordLength) {
      return _json({
        'error': '用戶名至少 $minUsernameLength 字，'
            '密碼至少 $minPasswordLength 字'
      }, status: 400);
    }
    if (!RegExp(r'^[a-z0-9_]+$').hasMatch(username)) {
      return _json({'error': '用戶名只可以用英數同底線'}, status: 400);
    }
    if (rawEmail.trim().isEmpty) {
      return _json({'error': '要填電郵', 'code': 'EMAIL_REQUIRED'}, status: 400);
    }
    if (!isValidEmail(rawEmail)) {
      return _json({'error': '電郵格式唔啱', 'code': 'EMAIL_INVALID'}, status: 400);
    }
    if (!mailer.configured) return _mailNotConfigured();
    final email = normalizeEmail(rawEmail);
    if (usernameTaken(db, username)) return usernameTakenResponse();
    if (_emailOwner(emailKey(email)) != null) {
      return _json({'error': '呢個電郵已經有帳號用緊', 'code': 'EMAIL_IN_USE'},
          status: 409);
    }
    if (!rateLimiter.hit(
        'signup:ip:${_clientIp(request)}', limits.signupsPerIp)) {
      return _rateLimited();
    }
    final id = newId();
    try {
      db.execute(
        '''
INSERT INTO users (id, username, password_hash, salt, display_name, created_at)
VALUES (?, ?, ?, '', ?, ?)
''',
        [
          id,
          username,
          passwordHasher.hash(password),
          displayName.isEmpty ? username : displayName,
          _clock().millisecondsSinceEpoch,
        ],
      );
    } on SqliteException catch (e) {
      // 兩部機同時註冊同一個名：DB 唯一索引擋咗
      if (isUsernameConflict(e)) return usernameTakenResponse();
      rethrow;
    }
    final err =
        await _sendCode(request, CodePurpose.verify, userId: id, email: email);
    if (err != null) {
      // 寄唔到驗證碼：唔留低一個永遠驗證唔到嘅帳號
      emailCodes.deleteFor(id);
      db.execute('DELETE FROM users WHERE id = ?', [id]);
      return err;
    }
    final token = _issue(id);
    return _json({
      'token': token,
      'user': _selfUser(id),
      'ttlDays': tokenTtl.inDays,
    });
  }

  /// 登入：Email（或舊客戶端用戶名）+ 密碼。錯就一律「Email 或密碼錯誤」（唔透露有冇
  /// 呢個帳號）；連續錯會逐步加長等候（429 + retryAfter）。
  Future<Response> _login(Request request) async {
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final identifier =
        ((body['identifier'] ?? body['username']) as String? ?? '').trim();
    final password = body['password'] as String? ?? '';
    final isEmail = identifier.contains('@');
    final accountKey =
        isEmail ? emailKey(identifier) : identifier.toLowerCase();
    final ip = _clientIp(request);
    final wait = loginThrottle.waitFor(accountKey, ip);
    if (wait != null) return _rateLimited(wait);
    final rows = db.select(
      'SELECT * FROM users WHERE '
      '${isEmail ? 'email_key = ?' : 'username = ? COLLATE NOCASE'}',
      [accountKey],
    );
    final row = rows.isEmpty ? null : rows.first;
    // 搵唔到帳號都照計一次 hash：唔好俾回應時間透露帳號存唔存在
    final stored = row?['password_hash'] as String? ?? _dummyPasswordHash;
    final ok = passwordHasher.verify(password, stored,
            legacySalt: row?['salt'] as String?) &&
        row != null;
    if (!ok) {
      loginThrottle.recordFailure(accountKey, ip);
      return _json({'error': 'Email 或密碼錯誤', 'code': 'BAD_CREDENTIALS'},
          status: 401);
    }
    loginThrottle.recordSuccess(accountKey);
    if (row['deleted_at'] != null) {
      return _json({'error': 'Email 或密碼錯誤', 'code': 'BAD_CREDENTIALS'},
          status: 401);
    }
    if (row['disabled_at'] != null) return _accountDisabled();
    if (passwordHasher.needsRehash(stored)) {
      db.execute(
        "UPDATE users SET password_hash = ?, salt = '' WHERE id = ?",
        [passwordHasher.hash(password), row['id']],
      );
    }
    final token = _issue(row['id'] as String);
    return _json({
      'token': token,
      'user': _selfUser(row['id'] as String),
      'ttlDays': tokenTtl.inDays,
    });
  }

  bool _isDisabled(String userId) => db.select(
      'SELECT 1 FROM users WHERE id = ? AND disabled_at IS NOT NULL',
      [userId]).isNotEmpty;

  Response _accountDisabled() =>
      _json({'error': '帳號已停用', 'code': 'ACCOUNT_DISABLED'}, status: 403);

  String _issue(String userId) {
    final token = randomToken();
    db.execute(
      'INSERT INTO tokens (token, user_id, created_at, last_used_at, hashed) '
      'VALUES (?, ?, ?, ?, 1)',
      [
        tokenDigest(token),
        userId,
        _clock().millisecondsSinceEpoch,
        _clock().millisecondsSinceEpoch
      ],
    );
    return token;
  }

  /// 自己嘅帳號資料（有電郵）；搵唔到就 null。
  Map<String, dynamic>? _userById(String id) {
    final u = _selfUser(id);
    return u.isEmpty ? null : u;
  }

  Future<Response> _me(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final user = _userById(id);
    if (user == null) return _json({'error': '用戶唔存在'}, status: 404);
    return _json({...user, 'billing': _billingStatus(id)});
  }

  Future<Response> _updateMe(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    // 舊版 App 仲會傳 payme／fps：唔認識嘅欄一律忽略。
    final displayName = (body['displayName'] as String?)?.trim();
    if (displayName != null && displayName.isNotEmpty) {
      db.execute(
        'UPDATE users SET display_name = ? WHERE id = ?',
        [displayName, id],
      );
    }
    return _json(_userById(id) ?? {'error': '搵唔到用戶'});
  }

  /// 搜尋（保護私隱）：
  /// - 完全相同嘅用戶名：任何人都搵到；
  /// - 部分用戶名／顯示名：只限有關係嘅人（好友、待確認、共同好友、一齊打過）。
  Future<Response> _searchUsers(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final q = (request.url.queryParameters['q'] ?? '').trim().toLowerCase();
    if (q.isEmpty) return _json({'users': []});
    if (q.length > 64) return _json({'error': '搜尋太長'}, status: 400);
    final blocked = _blockedEither(id);
    final exact = db.select(
        'SELECT * FROM users WHERE username = ? AND deleted_at IS NULL', [q]);
    final like =
        '%${q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    final partial = db.select(
      r"""
SELECT * FROM users
WHERE id != ? AND deleted_at IS NULL
AND (username LIKE ? ESCAPE '\' OR lower(display_name) LIKE ? ESCAPE '\')
LIMIT 200
""",
      [id, like, like],
    );
    final connected = _connectedIds(id);
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final r in [...exact, ...partial]) {
      final uid = r['id'] as String;
      if (uid == id || blocked.contains(uid) || !seen.add(uid)) continue;
      final isExact = r['username'] == q;
      if (!isExact && !connected.contains(uid)) continue;
      out.add({..._publicUser(r), 'relation': _relation(id, uid)});
      if (out.length >= 20) break;
    }
    return _json({'users': out});
  }

  /// friend／outgoing（我送出）／incoming（佢送嚟）／none。
  /// status=deleted 當冇好友（可以再邀請）。
  String _relation(String me, String other) {
    final mine = db.select(
      'SELECT status FROM friends WHERE user_id = ? AND friend_id = ?',
      [me, other],
    );
    if (mine.isNotEmpty) {
      final st = mine.first['status'] as String;
      if (st == 'accepted') return 'friend';
      if (st == 'pending') return 'outgoing';
    }
    final theirs = db.select(
      "SELECT 1 FROM friends WHERE user_id = ? AND friend_id = ? "
      "AND status = 'pending'",
      [other, me],
    );
    return theirs.isNotEmpty ? 'incoming' : 'none';
  }

  /// Soft-delete 好友（兩邊 status=deleted）。保留對戰紀錄；唔通知對方。
  void _softDeleteFriendship(String a, String b) {
    final now = _clock().millisecondsSinceEpoch;
    for (final pair in [
      [a, b],
      [b, a]
    ]) {
      final u = pair[0];
      final f = pair[1];
      final rows = db.select(
        'SELECT status FROM friends WHERE user_id = ? AND friend_id = ?',
        [u, f],
      );
      if (rows.isEmpty) {
        db.execute(
          "INSERT INTO friends (user_id, friend_id, status, created_at) "
          "VALUES (?, ?, 'deleted', ?)",
          [u, f, now],
        );
      } else {
        db.execute(
          "UPDATE friends SET status = 'deleted' WHERE user_id = ? AND friend_id = ?",
          [u, f],
        );
      }
    }
  }

  Future<Response> _deleteFriend(Request request, String other) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (!_idPattern.hasMatch(other) || other == id) {
      return _json({'error': '用戶 id 無效'}, status: 400);
    }
    if (_relation(id, other) == 'friend') {
      _softDeleteFriendship(id, other);
    }
    return Response(204);
  }

  Set<String> _blockedEither(String me) => {
        for (final r in db.select(
          'SELECT blocked_id AS u FROM user_blocks WHERE user_id = ? '
          'UNION SELECT user_id AS u FROM user_blocks WHERE blocked_id = ?',
          [me, me],
        ))
          r['u'] as String,
      };

  /// 同我有任何關係嘅人（俾搜尋判斷可唔可以顯示）。
  Set<String> _connectedIds(String me) => {
        for (final r in db.select(
          'SELECT friend_id AS u FROM friends WHERE user_id = ? '
          'UNION SELECT user_id AS u FROM friends WHERE friend_id = ?',
          [me, me],
        ))
          r['u'] as String,
        ..._mutualCounts(me).keys,
        ..._coPlays(me).keys,
      };

  /// 非好友 → 共同好友數目。
  Map<String, int> _mutualCounts(String me) => {
        for (final r in db.select(
          """
SELECT f2.friend_id AS u, COUNT(*) AS n
FROM friends f1
JOIN friends f2 ON f2.user_id = f1.friend_id AND f2.status = 'accepted'
WHERE f1.user_id = ? AND f1.status = 'accepted' AND f2.friend_id != ?
GROUP BY f2.friend_id
""",
          [me, me],
        ))
          r['u'] as String: r['n'] as int,
      };

  /// 一齊打過（已上傳、已完場、有連結帳號嘅座位）：人 → (場數, 最近一場)。
  Map<String, ({int games, int last})> _coPlays(String me) => {
        for (final r in db.select(
          r"""
SELECT m2.user_id AS u, COUNT(DISTINCT g.id) AS n, MAX(g.started_at) AS last
FROM session_members m1
JOIN session_members m2 ON m2.session_id = m1.session_id AND m2.user_id != m1.user_id
JOIN game_sessions g ON g.id = m1.session_id
WHERE m1.user_id = ? AND json_extract(g.payload, '$.live') IS NULL
GROUP BY m2.user_id
""",
          [me],
        ))
          r['u'] as String: (games: r['n'] as int, last: r['last'] as int),
      };

  /// 「你可能認識」：共同好友 ×3 + 一齊打過嘅場數 ×2（最多計 10 場）
  /// + 最近一齊打（30 日內 +3、90 日內 +1）。
  /// 只會推介有共同好友或者一齊打過嘅人；排除自己、好友、待確認、
  /// 撳過 ✕、封鎖（雙方向）。
  Future<Response> _suggestions(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final limit =
        (int.tryParse(request.url.queryParameters['limit'] ?? '') ?? 20)
            .clamp(1, 50);
    final exclude = <String>{
      id,
      ..._blockedEither(id),
      for (final r in db.select(
        'SELECT friend_id AS u FROM friends WHERE user_id = ? '
        'UNION SELECT user_id AS u FROM friends WHERE friend_id = ? '
        'UNION SELECT other_id AS u FROM suggestion_dismissals WHERE user_id = ?',
        [id, id, id],
      ))
        r['u'] as String,
    };
    final mutual = _mutualCounts(id);
    final plays = _coPlays(id);
    final now = _clock().millisecondsSinceEpoch;
    const day = 24 * 60 * 60 * 1000;
    final scored = <({String uid, int score, int last})>[];
    for (final uid in {...mutual.keys, ...plays.keys}) {
      if (exclude.contains(uid)) continue;
      final m = mutual[uid] ?? 0;
      final p = plays[uid];
      final games = p?.games ?? 0;
      final last = p?.last ?? 0;
      final age = now - last;
      final recency = p == null
          ? 0
          : age <= 30 * day
              ? 3
              : age <= 90 * day
                  ? 1
                  : 0;
      scored.add((
        uid: uid,
        score: m * 3 + games.clamp(0, 10) * 2 + recency,
        last: last,
      ));
    }
    scored.sort((a, b) {
      final c = b.score.compareTo(a.score);
      return c != 0 ? c : b.last.compareTo(a.last);
    });
    final out = <Map<String, dynamic>>[];
    for (final s in scored.take(limit)) {
      final rows = db.select('SELECT * FROM users WHERE id = ?', [s.uid]);
      if (rows.isEmpty) continue;
      final p = plays[s.uid];
      final group = p == null
          ? const <Row>[]
          : db.select(
              r"""
SELECT g.group_name FROM game_sessions g
JOIN session_members a ON a.session_id = g.id AND a.user_id = ?
JOIN session_members b ON b.session_id = g.id AND b.user_id = ?
WHERE g.group_name IS NOT NULL AND json_extract(g.payload, '$.live') IS NULL
ORDER BY g.started_at DESC LIMIT 1
""",
              [id, s.uid],
            );
      out.add({
        ..._publicUser(rows.first),
        'mutualFriends': mutual[s.uid] ?? 0,
        'coPlays': p?.games ?? 0,
        if (p != null) 'lastPlayedAt': p.last,
        if (group.isNotEmpty) 'groupName': group.first['group_name'],
        'score': s.score,
      });
    }
    return _json({'suggestions': out});
  }

  Future<Response> _dismissSuggestion(Request request, String other) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (!_idPattern.hasMatch(other)) {
      return _json({'error': '用戶 id 無效'}, status: 400);
    }
    db.execute(
      'INSERT OR REPLACE INTO suggestion_dismissals (user_id, other_id, created_at) '
      'VALUES (?, ?, ?)',
      [id, other, _clock().millisecondsSinceEpoch],
    );
    return _json({'ok': true});
  }

  Future<Response> _block(Request request, String other) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (!_idPattern.hasMatch(other) || other == id) {
      return _json({'error': '用戶 id 無效'}, status: 400);
    }
    db.execute(
      'INSERT OR IGNORE INTO user_blocks (user_id, blocked_id, created_at) '
      'VALUES (?, ?, ?)',
      [id, other, _clock().millisecondsSinceEpoch],
    );
    _softDeleteFriendship(id, other);
    return _json({'ok': true});
  }

  Future<Response> _unblock(Request request, String other) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    db.execute(
      'DELETE FROM user_blocks WHERE user_id = ? AND blocked_id = ?',
      [id, other],
    );
    return _json({'ok': true});
  }

  /// 取消我送出、對方未接受嘅申請。
  Future<Response> _cancel(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final other = body['userId'] as String? ?? '';
    db.execute(
      "DELETE FROM friends WHERE user_id = ? AND friend_id = ? "
      "AND status = 'pending'",
      [id, other],
    );
    return _json({'ok': true});
  }

  Future<Response> _friends(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final accepted = db.select(
      '''
SELECT u.*, f.status FROM friends f
JOIN users u ON u.id = f.friend_id
WHERE f.user_id = ? AND f.status = 'accepted'
''',
      [id],
    );
    final incoming = db.select(
      '''
SELECT u.*, f.status FROM friends f
JOIN users u ON u.id = f.user_id
WHERE f.friend_id = ? AND f.status = 'pending'
''',
      [id],
    );
    final outgoing = db.select(
      '''
SELECT u.*, f.status FROM friends f
JOIN users u ON u.id = f.friend_id
WHERE f.user_id = ? AND f.status = 'pending'
''',
      [id],
    );
    return _json({
      'friends': [for (final r in accepted) _publicUser(r)],
      'incoming': [for (final r in incoming) _publicUser(r)],
      'outgoing': [for (final r in outgoing) _publicUser(r)],
    });
  }

  Future<Response> _request(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final username = (body['username'] as String? ?? '').trim().toLowerCase();
    final rows = db.select(
        'SELECT id FROM users WHERE username = ? COLLATE NOCASE', [username]);
    if (rows.isEmpty) return _json({'error': '搵唔到呢個用戶'}, status: 404);
    final other = rows.first['id'] as String;
    if (other == id) return _json({'error': '唔可以加自己'}, status: 400);
    if (_blockedEither(id).contains(other)) {
      return _json({'error': '搵唔到呢個用戶'}, status: 404);
    }
    // 對方已經申請咗加我：直接變好友
    if (_relation(id, other) == 'incoming') {
      final now = _clock().millisecondsSinceEpoch;
      db.execute(
        "UPDATE friends SET status = 'accepted' WHERE user_id = ? AND friend_id = ?",
        [other, id],
      );
      db.execute(
        "INSERT OR REPLACE INTO friends (user_id, friend_id, status, created_at) "
        "VALUES (?, ?, 'accepted', ?)",
        [id, other, now],
      );
      return _json({'ok': true, 'relation': 'friend'});
    }
    final now = _clock().millisecondsSinceEpoch;
    final existing = db.select(
      'SELECT status FROM friends WHERE user_id = ? AND friend_id = ?',
      [id, other],
    );
    if (existing.isEmpty) {
      db.execute(
        "INSERT INTO friends (user_id, friend_id, status, created_at) "
        "VALUES (?, ?, 'pending', ?)",
        [id, other, now],
      );
    } else if (existing.first['status'] == 'deleted') {
      db.execute(
        "UPDATE friends SET status = 'pending', created_at = ? "
        "WHERE user_id = ? AND friend_id = ?",
        [now, id, other],
      );
    }
    return _json({'ok': true, 'relation': 'outgoing'});
  }

  Future<Response> _accept(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final other = body['userId'] as String? ?? '';
    db.execute(
      "UPDATE friends SET status = 'accepted' WHERE user_id = ? AND friend_id = ?",
      [other, id],
    );
    db.execute(
      '''
INSERT OR REPLACE INTO friends (user_id, friend_id, status, created_at)
VALUES (?, ?, 'accepted', ?)
''',
      [id, other, DateTime.now().millisecondsSinceEpoch],
    );
    return _json({'ok': true});
  }

  Future<Response> _reject(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final other = body['userId'] as String? ?? '';
    db.execute(
      'DELETE FROM friends WHERE user_id = ? AND friend_id = ?',
      [other, id],
    );
    return _json({'ok': true});
  }

  // ---------- 頭像 ----------

  /// 讀 body，超過 [max] 就回 null。
  Future<Uint8List?> _readLimited(Request request, int max) async {
    final declared = request.contentLength;
    if (declared != null && declared > max) return null;
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request.read()) {
      builder.add(chunk);
      if (builder.length > max) return null;
    }
    return builder.takeBytes();
  }

  /// 只收 JPEG／PNG，用檔頭判斷，唔信 content-type。
  static String? imageType(List<int> b) {
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return 'jpg';
    }
    const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    if (b.length >= 8) {
      var ok = true;
      for (var i = 0; i < 8; i++) {
        if (b[i] != png[i]) ok = false;
      }
      if (ok) return 'png';
    }
    return null;
  }

  static final _idPattern = RegExp(r'^[A-Za-z0-9-]{1,64}$');

  File _avatarFile(String userId, String ext) =>
      File('${avatarDir.path}/$userId.$ext');

  void _removeAvatarFiles(String userId) {
    for (final ext in ['jpg', 'png']) {
      final f = _avatarFile(userId, ext);
      if (f.existsSync()) f.deleteSync();
    }
  }

  Future<Response> _uploadAvatar(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final bytes = await _readLimited(request, maxAvatarBytes);
    if (bytes == null) {
      return _json({'error': '相太大，最多 512 KB'}, status: 413);
    }
    final ext = imageType(bytes);
    if (ext == null) {
      return _json({'error': '只接受 JPEG 或 PNG'}, status: 415);
    }
    avatarDir.createSync(recursive: true);
    _removeAvatarFiles(id);
    final tmp = File('${avatarDir.path}/.$id.tmp');
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(_avatarFile(id, ext).path);
    db.execute(
      'UPDATE users SET avatar_version = ? WHERE id = ?',
      [DateTime.now().millisecondsSinceEpoch, id],
    );
    return _json(_userById(id) ?? {'error': '搵唔到用戶'});
  }

  Future<Response> _deleteAvatar(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    _removeAvatarFiles(id);
    db.execute('UPDATE users SET avatar_version = NULL WHERE id = ?', [id]);
    return _json(_userById(id) ?? {'error': '搵唔到用戶'});
  }

  Future<Response> _getAvatar(Request request, String userId) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (!_idPattern.hasMatch(userId)) {
      return _json({'error': '用戶 id 無效'}, status: 400);
    }
    for (final ext in ['jpg', 'png']) {
      final f = _avatarFile(userId, ext);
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
    return _json({'error': '冇頭像'}, status: 404);
  }

  // ---------- 牌局同步同對戰 ----------

  bool _areFriends(String a, String b) {
    final rows = db.select(
      "SELECT 1 FROM friends WHERE user_id = ? AND friend_id = ? "
      "AND status = 'accepted'",
      [a, b],
    );
    return rows.isNotEmpty;
  }

  /// 上傳一場牌局（場為單位），格式見 [parseSessionUpload]。
  /// 只有枱主（第一個上傳者，或者轉讓咗之後嘅新枱主）可以改；枱主唔使坐喺枱
  /// （例如換咗自己出嚟），佢一定算係呢場嘅成員。新加嘅 `userId` 要係枱主嘅
  /// 好友；本身已經喺呢場嘅人（例如轉讓之前加嘅）唔使。
  Future<Response> _putSession(Request request, String sessionId) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (!_idPattern.hasMatch(sessionId)) {
      return _json({'error': '牌局 id 無效'}, status: 400);
    }
    if (db.select('SELECT 1 FROM deleted_sessions WHERE id = ?',
        [sessionId]).isNotEmpty) {
      return _json(
        {'error': '呢場已經刪咗', 'code': 'SESSION_DELETED'},
        status: 410,
      );
    }
    final raw = await _readLimited(request, maxSessionBytes);
    if (raw == null) return _json({'error': '資料太大'}, status: 413);
    final body = _body(request, utf8.decode(raw, allowMalformed: true));
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);

    final parsed = parseSessionUpload(body);
    if (parsed.error != null) {
      return _json({'error': parsed.error}, status: 400);
    }
    final existing = db.select(
      'SELECT owner_id FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (existing.isNotEmpty && existing.first['owner_id'] != id) {
      return _json(
        {
          'error': '只有枱主可以改呢場',
          'code': 'NOT_HOST',
          'ownerId': existing.first['owner_id'],
        },
        status: 409,
      );
    }
    final members = {...parsed.userIds, id};
    final already = existing.isEmpty
        ? const <String>{}
        : {
            for (final r in db.select(
                'SELECT user_id FROM session_members WHERE session_id = ?',
                [sessionId]))
              r['user_id'] as String,
          };
    for (final m in members) {
      if (m != id && !already.contains(m) && !_areFriends(id, m)) {
        return _json({'error': '只可以標記你嘅好友'}, status: 403);
      }
    }
    final now = _clock().millisecondsSinceEpoch;
    // 一人一場進行中：上傳者（枱主）同坐喺枱嘅帳號唔可以喺另一場。
    // BEGIN IMMEDIATE + live_seats PRIMARY KEY 防兩部機同時搶。
    final seated = {...parsed.seatedUserIds, id};
    db.execute('BEGIN IMMEDIATE');
    try {
      if (parsed.isLive) {
        final busy = liveSeats.busyElsewhere(sessionId, seated);
        if (busy.isNotEmpty) {
          db.execute('ROLLBACK');
          return _inLiveGame(busy);
        }
      }
      db.execute(
        'INSERT INTO game_sessions '
        '(id, owner_id, title, group_name, started_at, settled_at, payload, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(id) DO UPDATE SET title = excluded.title, '
        'group_name = excluded.group_name, started_at = excluded.started_at, '
        'settled_at = excluded.settled_at, payload = excluded.payload, '
        'updated_at = excluded.updated_at',
        [
          sessionId,
          id,
          parsed.title,
          parsed.groupName,
          parsed.startedAt,
          parsed.settledAt,
          jsonEncode(parsed.payload),
          now,
        ],
      );
      db.execute(
        'DELETE FROM session_members WHERE session_id = ?',
        [sessionId],
      );
      for (final m in members) {
        db.execute(
          'INSERT INTO session_members (session_id, user_id) VALUES (?, ?)',
          [sessionId, m],
        );
      }
      if (parsed.isLive) {
        liveSeats.claim(sessionId, seated);
      } else {
        liveSeats.release(sessionId);
      }
      db.execute('COMMIT');
    } on SqliteException catch (e) {
      db.execute('ROLLBACK');
      if (e.extendedResultCode == _sqliteConstraintPrimaryKey) {
        return _inLiveGame(liveSeats.busyElsewhere(sessionId, seated));
      }
      rethrow;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return _json({'ok': true, 'id': sessionId});
  }

  /// POST /sessions/<id>/host {userId}：枱主將「枱主」轉俾呢場另一個有連結
  /// 帳號嘅人（坐緊或者有份嘅成員）。只限進行中牌局；新枱主唔可以喺另一場。
  /// 每次轉讓都記入 session_host_log。
  Future<Response> _transferHost(Request request, String sessionId) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (!_idPattern.hasMatch(sessionId)) {
      return _json({'error': '牌局 id 無效'}, status: 400);
    }
    final body = _body(request, await request.readAsString());
    final to = body?['userId'];
    if (to is! String || !_idPattern.hasMatch(to)) {
      return _json({'error': 'userId 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id, payload FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (rows.isEmpty) return _json({'error': '搵唔到'}, status: 404);
    final owner = rows.first['owner_id'] as String;
    if (owner != id) {
      return _json(
        {'error': '只有枱主可以轉讓', 'code': 'NOT_HOST', 'ownerId': owner},
        status: 403,
      );
    }
    final payload =
        jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>;
    if (payload['live'] != true) {
      return _json(
        {'error': '完咗場唔使轉讓', 'code': 'NOT_LIVE'},
        status: 409,
      );
    }
    if (to == id) return _json({'error': '你已經係枱主'}, status: 400);
    final isMember = db.select(
      'SELECT 1 FROM session_members WHERE session_id = ? AND user_id = ?',
      [sessionId, to],
    ).isNotEmpty;
    final target = db.select(
      'SELECT 1 FROM users WHERE id = ? AND disabled_at IS NULL',
      [to],
    );
    if (!isMember || target.isEmpty) {
      return _json(
        {'error': '只可以轉俾呢場有份嘅人', 'code': 'NOT_MEMBER'},
        status: 403,
      );
    }
    final seated = {
      ...parseSessionUpload(payload).seatedUserIds,
    };
    db.execute('BEGIN IMMEDIATE');
    try {
      // 新枱主坐唔坐都算喺呢場（一人一場）；舊枱主冇坐就放返。
      final busy = liveSeats.busyElsewhere(sessionId, {to});
      if (busy.isNotEmpty) {
        db.execute('ROLLBACK');
        return _inLiveGame(busy);
      }
      final now = _clock().millisecondsSinceEpoch;
      db.execute(
        'UPDATE game_sessions SET owner_id = ?, updated_at = ? WHERE id = ?',
        [to, now, sessionId],
      );
      liveSeats.claim(sessionId, {...seated, to});
      db.execute(
        'INSERT INTO session_host_log (session_id, from_id, to_id, at) '
        'VALUES (?, ?, ?, ?)',
        [sessionId, id, to, now],
      );
      db.execute('COMMIT');
    } on SqliteException catch (e) {
      db.execute('ROLLBACK');
      if (e.extendedResultCode == _sqliteConstraintPrimaryKey) {
        return _inLiveGame(liveSeats.busyElsewhere(sessionId, {to}));
      }
      rethrow;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    stdout.writeln('枱主轉讓：牌局 $sessionId $id → $to');
    return _json({'ok': true, 'ownerId': to});
  }

  /// SQLITE_CONSTRAINT_PRIMARYKEY。
  static const _sqliteConstraintPrimaryKey = 1555;

  Response _inLiveGame(Set<String> userIds) => _json(
        {
          'error': '有人喺另一場牌局',
          'code': 'IN_LIVE_GAME',
          'userIds': userIds.toList()..sort(),
        },
        status: 409,
      );

  /// POST /users/live-status {ids}：邊個喺進行中牌局（只限自己同好友）。
  Future<Response> _liveStatus(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    final ids = body?['ids'];
    if (ids is! List || ids.length > maxLiveStatusIds) {
      return _json({'error': 'ids 無效'}, status: 400);
    }
    final allowed = {
      for (final u in ids.whereType<String>())
        if (u == id || _areFriends(id, u)) u,
    };
    return _json({'busy': liveSeats.busy(allowed).toList()..sort()});
  }

  /// DELETE /sessions/<id>：枱主刪除牌局（放返座位）；參與者冇權。
  Future<Response> _deleteSession(Request request, String sessionId) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (!_idPattern.hasMatch(sessionId)) {
      return _json({'error': '牌局 id 無效'}, status: 400);
    }
    final rows = db.select(
      'SELECT owner_id FROM game_sessions WHERE id = ?',
      [sessionId],
    );
    if (rows.isNotEmpty && rows.first['owner_id'] != id) {
      return _json({'error': '只有枱主可以刪', 'code': 'NOT_HOST'}, status: 403);
    }
    _removeSession(
        sessionId, rows.isEmpty ? id : rows.first['owner_id'] as String);
    return _json({'ok': true});
  }

  /// 刪牌局：記 tombstone、放返座位、參與者唔再見到。
  void _removeSession(String sessionId, String ownerId) {
    db.execute('BEGIN');
    try {
      // 未上傳過都記低：之後排隊嘅舊上傳會回 410，唔會整返出嚟。
      db.execute(
        'INSERT OR IGNORE INTO deleted_sessions (id, owner_id, deleted_at) '
        'VALUES (?, ?, ?)',
        [sessionId, ownerId, _clock().millisecondsSinceEpoch],
      );
      liveSeats.release(sessionId);
      db.execute(
          'DELETE FROM session_members WHERE session_id = ?', [sessionId]);
      db.execute('DELETE FROM game_sessions WHERE id = ?', [sessionId]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// [userId] 有份嘅牌局。預設只計已完場；[live] = true 就只要進行中。
  /// [mode]（`hongKong`／`paoma`）篩玩法；null = 全部。
  List<Map<String, dynamic>> _sessionsFor(
    String userId, {
    String? mode,
    bool live = false,
  }) {
    final rows = db.select(
      "SELECT g.*, COALESCE(u.display_name, '已刪除帳號') AS owner_name "
      'FROM game_sessions g '
      'INNER JOIN session_members m ON m.session_id = g.id '
      'LEFT JOIN users u ON u.id = g.owner_id '
      'WHERE m.user_id = ? ORDER BY g.started_at DESC LIMIT 1000',
      [userId],
    );
    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      final p = jsonDecode(r['payload'] as String) as Map<String, dynamic>
        ..remove('game'); // 逐鋪資料大：清單唔帶，要就 GET /sessions/<id>
      if ((p['live'] == true) != live) continue;
      if (mode != null && p['mode'] != mode) continue;
      out.add({
        'id': r['id'],
        ...p,
        if (live) ...{
          'ownerId': r['owner_id'],
          'ownerName': r['owner_name'],
          'updatedAt': r['updated_at'],
        },
      });
    }
    return out;
  }

  /// `?mode=` 只接受已知玩法；其他值當冇篩。
  static String? _modeParam(Request request) {
    final m = request.url.queryParameters['mode'];
    return gameModes.contains(m) ? m : null;
  }

  Future<Response> _mySessions(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    return _json({'sessions': _sessionsFor(id, mode: _modeParam(request))});
  }

  /// 我有份、但係由第二個人（枱主）記緊嘅進行中牌局（唯讀睇）。
  /// 太耐冇更新（[liveSessionMaxAge]）嘅當已經冇人記，唔列出。
  Future<Response> _myLiveSessions(Request request) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final cutoff =
        _clock().millisecondsSinceEpoch - liveSessionMaxAge.inMilliseconds;
    // includeOwn=1（1.0.7+）：連自己做枱主嘅都列（例如啱啱轉咗俾我，
    // 本機未有）；App 會剔走本機已經有嘅。
    final own = request.url.queryParameters['includeOwn'] == '1';
    return _json({
      'sessions': [
        for (final s in _sessionsFor(id, live: true))
          if ((own || s['ownerId'] != id) && (s['updatedAt'] as int) >= cutoff)
            s,
      ],
    });
  }

  /// 一場牌局（參與者唯讀睇：流水、統計）。只有有份嘅人（session_members）
  /// 睇到；其他人一律 404（唔透露有冇呢場）。
  Future<Response> _getSession(Request request, String sessionId) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    final rows = db.select(
      "SELECT g.*, COALESCE(u.display_name, '已刪除帳號') AS owner_name "
      'FROM game_sessions g '
      'INNER JOIN session_members m ON m.session_id = g.id AND m.user_id = ? '
      'LEFT JOIN users u ON u.id = g.owner_id WHERE g.id = ?',
      [id, sessionId],
    );
    if (rows.isEmpty) return _json({'error': '搵唔到'}, status: 404);
    final r = rows.first;
    final p = jsonDecode(r['payload'] as String) as Map<String, dynamic>;
    return _json({
      'id': r['id'],
      ...p,
      'live': p['live'] == true,
      'ownerId': r['owner_id'],
      'ownerName': r['owner_name'],
      'updatedAt': r['updated_at'],
    });
  }

  /// 你同某位好友一齊打過嘅牌局同總數。
  Future<Response> _headToHead(Request request, String otherId) async {
    final id = _userId(request);
    if (id == null) return _json({'error': '未登入'}, status: 401);
    if (otherId != id && !_areFriends(id, otherId)) {
      return _json({'error': '要係好友先睇到'}, status: 403);
    }
    final shared = [
      for (final s in _sessionsFor(id, mode: _modeParam(request)))
        if ((s['players'] as List)
            .any((p) => (p as Map<String, dynamic>)['userId'] == otherId))
          s,
    ];
    return _json({
      'userId': otherId,
      'sessions': shared,
      'summary': headToHeadSummary(id, otherId, shared),
    });
  }
}

void attachSignal(HttpServer server) {
  ProcessSignal.sigint.watch().listen((_) async {
    await server.close(force: true);
    exit(0);
  });
}

class SessionUpload {
  SessionUpload.error(this.error)
      : title = '',
        groupName = null,
        startedAt = 0,
        settledAt = null,
        userIds = const {},
        seatedUserIds = const {},
        payload = const {};

  SessionUpload({
    required this.title,
    required this.groupName,
    required this.startedAt,
    required this.settledAt,
    required this.userIds,
    this.seatedUserIds = const {},
    required this.payload,
  }) : error = null;

  final String? error;
  final String title;
  final String? groupName;
  final int startedAt;
  final int? settledAt;
  final Set<String> userIds;

  /// 而家坐喺枱嘅帳號（換咗出去嘅唔計）。
  final Set<String> seatedUserIds;
  final Map<String, dynamic> payload;

  /// 進行中（未找數、標咗 live）：參與者佔住座位。
  bool get isLive => payload['live'] == true && settledAt == null;
}

/// 驗證並整理上傳嘅牌局。純函數，方便測試。
///
/// body：`{title, groupName?, startedAt, settledAt?, players: [{key, name,
/// userId?, net}], transfers: [{from, to, amount}], swaps?: [{afterHand, seat,
/// out, in}]}`；`key` 係本機玩家 id。中途換人時 players 包括離場同入替嘅人
/// （一場最多 12 個參與者），swaps 記錄邊鋪之後邊個位換咗邊個。
/// `transfers` 係兩兩之間嘅淨流向（App 由一場淨額比例分拆；金額可有 1 位小數），唔係找數路線。
/// 進行中牌局幾耐冇更新就當冇人記緊（唔再俾參與者睇）。
const liveSessionMaxAge = Duration(hours: 12);

/// 一場最多幾多鋪（逐鋪資料）。
const maxHandsPerGame = 1000;

/// 一場入面每人食糊／自摸／出銃上限（防亂上傳）。
const maxCountPerGame = 10000;

/// App 嘅玩法（同 scoring 套件 `GameMode.name` 一致）。
const gameModes = {'hongKong', 'paoma'};

SessionUpload parseSessionUpload(Map<String, dynamic> body) {
  final rawTitle = body['title'];
  final rawGroup = body['groupName'];
  final startedAt = body['startedAt'];
  final settledAt = body['settledAt'];
  final players = body['players'];
  final transfers = body['transfers'] ?? const [];
  final swaps = body['swaps'] ?? const [];
  final title =
      rawTitle is String && rawTitle.trim().isNotEmpty ? rawTitle.trim() : '牌局';
  final groupName =
      rawGroup is String && rawGroup.trim().isNotEmpty ? rawGroup.trim() : null;
  if (title.length > 80 || (groupName?.length ?? 0) > 80) {
    return SessionUpload.error('名稱太長');
  }
  if (startedAt is! int) return SessionUpload.error('startedAt 要係毫秒整數');
  if (settledAt != null && settledAt is! int) {
    return SessionUpload.error('settledAt 要係毫秒整數');
  }
  if (players is! List || players.length < 2 || players.length > 12) {
    return SessionUpload.error('玩家數目要 2–12 個');
  }
  if (transfers is! List || transfers.length > 66) {
    return SessionUpload.error('轉帳格式唔啱');
  }
  if (swaps is! List || swaps.length > 8) {
    return SessionUpload.error('換人格式唔啱');
  }
  if (players.length > 4 + swaps.length) {
    return SessionUpload.error('玩家數目同換人紀錄唔夾');
  }
  final keys = <String>{};
  final userIds = <String>{};
  final cleanPlayers = <Map<String, dynamic>>[];
  var sum = 0;
  for (final p in players) {
    if (p is! Map<String, dynamic>) return SessionUpload.error('玩家格式唔啱');
    final key = p['key'];
    final name = p['name'];
    final net = p['net'];
    final userId = p['userId'];
    if (key is! String || key.isEmpty || key.length > 64) {
      return SessionUpload.error('玩家 key 無效');
    }
    if (name is! String || name.trim().isEmpty || name.length > 40) {
      return SessionUpload.error('玩家名無效');
    }
    if (net is! int) return SessionUpload.error('net 要係整數');
    if (userId != null && userId is! String) {
      return SessionUpload.error('userId 無效');
    }
    if (!keys.add(key)) return SessionUpload.error('玩家 key 重複');
    if (userId is String && !userIds.add(userId)) {
      return SessionUpload.error('同一帳號唔可以坐兩個位');
    }
    final counts = <String, int>{};
    for (final k in const ['hu', 'zimo', 'chong']) {
      final v = p[k];
      if (v == null) continue;
      if (v is! int || v < 0 || v > maxCountPerGame) {
        return SessionUpload.error('$k 要係 0–$maxCountPerGame 嘅整數');
      }
      counts[k] = v;
    }
    sum += net;
    cleanPlayers.add({
      'key': key,
      'name': name.trim(),
      'userId': userId,
      'net': net,
      ...counts,
    });
  }
  if (sum != 0) return SessionUpload.error('各人淨額加埋要等於 0');
  final cleanTransfers = <Map<String, dynamic>>[];
  for (final t in transfers) {
    if (t is! Map<String, dynamic>) return SessionUpload.error('轉帳格式唔啱');
    final from = t['from'];
    final to = t['to'];
    final amount = t['amount'];
    if (from is! String ||
        to is! String ||
        !keys.contains(from) ||
        !keys.contains(to) ||
        from == to) {
      return SessionUpload.error('轉帳玩家唔啱');
    }
    // 1.0.9：對帳用一場淨額比例分拆，金額可以有 1 位小數（JSON 會係 double）。
    if (amount is! num || amount <= 0) {
      return SessionUpload.error('轉帳金額要大過 0');
    }
    final rounded = ((amount as num) * 10).round() / 10;
    if (rounded <= 0) {
      return SessionUpload.error('轉帳金額要大過 0');
    }
    final stored =
        rounded == rounded.roundToDouble() ? rounded.round() : rounded;
    cleanTransfers.add({'from': from, 'to': to, 'amount': stored});
  }
  final cleanSwaps = <Map<String, dynamic>>[];
  for (final w in swaps) {
    if (w is! Map<String, dynamic>) return SessionUpload.error('換人格式唔啱');
    final after = w['afterHand'];
    final seat = w['seat'];
    final out = w['out'];
    final inn = w['in'];
    if (after is! int || after < 0 || seat is! int || seat < 0 || seat > 3) {
      return SessionUpload.error('換人鋪數／座位唔啱');
    }
    if (out is! String ||
        inn is! String ||
        !keys.contains(out) ||
        !keys.contains(inn) ||
        out == inn) {
      return SessionUpload.error('換人玩家唔啱');
    }
    cleanSwaps.add({'afterHand': after, 'seat': seat, 'out': out, 'in': inn});
  }
  // 最後一次換人係「out」嘅人已經離枱
  final lastMove = <String, bool>{};
  final ordered = [...cleanSwaps]
    ..sort((a, b) => (a['afterHand'] as int).compareTo(b['afterHand'] as int));
  for (final w in ordered) {
    lastMove[w['out'] as String] = false;
    lastMove[w['in'] as String] = true;
  }
  final seated = <String>{
    for (final p in cleanPlayers)
      if (p['userId'] is String && lastMove[p['key']] != false)
        p['userId'] as String,
  };
  // 逐鋪資料（俾參與者睇流水／統計）：伺服器唔重新計，只檢查形狀同大細；
  // 成個 body 已經限咗 maxSessionBytes。
  final rawGame = body['game'];
  Map<String, dynamic>? game;
  if (rawGame != null) {
    if (rawGame is! Map<String, dynamic> ||
        rawGame['v'] != 1 ||
        rawGame['hands'] is! List ||
        (rawGame['hands'] as List).length > maxHandsPerGame) {
      return SessionUpload.error('逐鋪資料唔啱');
    }
    game = rawGame;
  }
  return SessionUpload(
    title: title,
    groupName: groupName,
    startedAt: startedAt,
    settledAt: settledAt as int?,
    userIds: userIds,
    seatedUserIds: seated,
    payload: {
      'title': title,
      'groupName': groupName,
      'startedAt': startedAt,
      'settledAt': settledAt,
      if (body['live'] == true) 'live': true,
      if (gameModes.contains(body['mode'])) 'mode': body['mode'],
      'players': cleanPlayers,
      'transfers': cleanTransfers,
      if (cleanSwaps.isNotEmpty) 'swaps': cleanSwaps,
      if (game != null) 'game': game,
    },
  );
}

/// 你（[me]）同 [other] 喺共同牌局嘅總數；`net` 正數 = 佢俾咗你。
Map<String, num> headToHeadSummary(
  String me,
  String other,
  List<Map<String, dynamic>> sessions,
) {
  var games = 0;
  num net = 0, myNet = 0, theirNet = 0;
  for (final s in sessions) {
    String? myKey, theirKey;
    var mine = 0, theirs = 0;
    for (final p in (s['players'] as List).cast<Map<String, dynamic>>()) {
      if (p['userId'] == me) {
        myKey = p['key'] as String;
        mine = (p['net'] as num).toInt();
      } else if (p['userId'] == other) {
        theirKey = p['key'] as String;
        theirs = (p['net'] as num).toInt();
      }
    }
    if (myKey == null || theirKey == null) continue;
    games += 1;
    myNet += mine;
    theirNet += theirs;
    for (final t in (s['transfers'] as List).cast<Map<String, dynamic>>()) {
      final amount = t['amount'] as num;
      if (t['from'] == theirKey && t['to'] == myKey) net += amount;
      if (t['from'] == myKey && t['to'] == theirKey) net -= amount;
    }
  }
  return {'games': games, 'net': net, 'myNet': myNet, 'theirNet': theirNet};
}
