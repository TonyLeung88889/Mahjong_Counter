import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/social_credential.dart';
import '../billing/billing_models.dart';
import 'credential_store.dart';
import 'server_config.dart';

export '../auth/social_credential.dart';
export '../billing/billing_models.dart';

class ApiException implements Exception {
  ApiException(
    this.message, {
    this.statusCode,
    this.code,
    this.data = const {},
  });
  final String message;

  /// 伺服器回嘅其他欄（例如 userIds、retryAfter）。
  final Map<String, dynamic> data;

  /// HTTP status；連唔到伺服器（離線、Mini 熄咗、逾時）就係 null。
  final int? statusCode;

  /// 伺服器錯誤碼（例如 PREMIUM_REQUIRED、LAST_LOGIN_METHOD）。
  final String? code;
  bool get isOffline => statusCode == null;

  /// 訂閱過期／未訂閱（402）：轉返本機模式，資料唔會唔見。
  bool get isPremiumRequired => statusCode == 402;

  /// 未驗證電郵（403）：網上功能要先驗證，本機照用。
  bool get isEmailUnverified => code == 'EMAIL_UNVERIFIED';

  /// 呢個電郵已經屬於另一個帳號（409）。
  bool get isEmailInUse => code == 'EMAIL_IN_USE';

  /// 唔係枱主（只有枱主可以改／轉讓）。
  bool get isNotHost => code == 'NOT_HOST';

  /// 有玩家喺另一場進行中牌局（409）：[busyUserIds]。
  bool get isInLiveGame => code == 'IN_LIVE_GAME';

  /// 伺服器話呢場已經刪咗（410）。
  bool get isSessionDeleted => statusCode == 410;

  /// 已找數場改帳被拒（409 SESSION_LOCKED）。
  bool get isSessionLocked => code == 'SESSION_LOCKED';

  /// 冇權／搵唔到（例如唔係枱主）。
  bool get isForbiddenOrMissing => statusCode == 403 || statusCode == 404;

  Set<String> get busyUserIds => {
        for (final id in (data['userIds'] as List? ?? const []))
          if (id is String) id,
      };

  /// 429：幾多秒後先可以再試。
  int? get retryAfterSeconds => (data['retryAfter'] as num?)?.toInt();
  @override
  String toString() => message;
}

class RemoteUser {
  const RemoteUser({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatarVersion,
    this.email,
    this.emailVerified = false,
    this.pendingEmail,
    this.role,
    this.pushEnabled = true,
  });

  final String id;

  /// 伺服器設定嘅角色（只有管理員先有 'admin'）。App 只用嚟決定顯唔顯示
  /// 「管理後台」入口；真正權限每次都由伺服器查。
  final String? role;
  bool get isAdmin => role == 'admin';

  /// 自己先睇到（好友清單冇）。
  final String? email;

  /// 已驗證電郵先用得網上功能。
  final bool emailVerified;

  /// 等緊驗證嘅新電郵。
  final String? pendingEmail;
  final String username;
  final String displayName;

  /// 伺服器頭像版本（上傳時間）；null = 冇頭像。
  final int? avatarVersion;

  /// G-P1-04：產品推播 opt-out；舊 BE 缺欄當 true。
  final bool pushEnabled;

  factory RemoteUser.fromJson(Map<String, dynamic> json) => RemoteUser(
        id: json['id'] as String,
        username: json['username'] as String,
        displayName:
            json['displayName'] as String? ?? json['username'] as String,
        avatarVersion: (json['avatarVersion'] as num?)?.toInt(),
        email: json['email'] as String?,
        emailVerified: json['emailVerified'] == true,
        pendingEmail: json['pendingEmail'] as String?,
        role: json['role'] as String?,
        pushEnabled: json['pushEnabled'] != false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'displayName': displayName,
        'avatarVersion': avatarVersion,
        if (email != null) 'email': email,
        'emailVerified': emailVerified,
        if (pendingEmail != null) 'pendingEmail': pendingEmail,
        if (role != null) 'role': role,
        'pushEnabled': pushEnabled,
      };
}

class FriendLists {
  const FriendLists({
    required this.friends,
    required this.incoming,
    required this.outgoing,
  });
  final List<RemoteUser> friends;
  final List<RemoteUser> incoming;
  final List<RemoteUser> outgoing;
}

/// 我同對方嘅關係（伺服器 `relation`）。
enum FriendRelation { none, outgoing, incoming, friend }

FriendRelation parseRelation(Object? v) => switch (v) {
      'friend' => FriendRelation.friend,
      'outgoing' => FriendRelation.outgoing,
      'incoming' => FriendRelation.incoming,
      _ => FriendRelation.none,
    };

class UserHit {
  const UserHit(this.user, this.relation);
  final RemoteUser user;
  final FriendRelation relation;
}

/// 「你可能認識」：點解推介（共同好友、一齊打過、同一個圈）。
class FriendSuggestion {
  const FriendSuggestion({
    required this.user,
    this.mutualFriends = 0,
    this.coPlays = 0,
    this.lastPlayedAt,
    this.groupName,
  });

  factory FriendSuggestion.fromJson(Map<String, dynamic> j) => FriendSuggestion(
        user: RemoteUser.fromJson(j),
        mutualFriends: (j['mutualFriends'] as num?)?.toInt() ?? 0,
        coPlays: (j['coPlays'] as num?)?.toInt() ?? 0,
        lastPlayedAt: j['lastPlayedAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                (j['lastPlayedAt'] as num).toInt(),
              ),
        groupName: j['groupName'] as String?,
      );

  final RemoteUser user;
  final int mutualFriends;
  final int coPlays;
  final DateTime? lastPlayedAt;
  final String? groupName;

  /// 卡片上嘅原因（最多兩個）：同你打過 N 場 · 同屬「X」圈 · N 位共同好友。
  String get reason {
    final parts = [
      if (coPlays > 0) '同你打過 $coPlays 場',
      if (groupName != null && groupName!.isNotEmpty) '同屬「$groupName」圈',
      if (mutualFriends > 0) '$mutualFriends 位共同好友',
    ];
    return parts.isEmpty ? '你可能認識' : parts.take(2).join(' · ');
  }
}

class ApiClient {
  ApiClient({
    CredentialStore? store,
    DateTime Function()? clock,
    ServerConfig? server,
  })  : store =
            store ?? (kIsWeb ? WebCredentialStore() : SecureCredentialStore()),
        _clock = clock ?? DateTime.now,
        server = server ?? ServerConfig.standard,
        baseUrl = (server ?? ServerConfig.standard).defaultUrl;

  /// 連邊部伺服器（release 固定用內置網址）。
  final ServerConfig server;

  /// token、記住我嘅帳號密碼都放呢度（加密），唔入 SharedPreferences。
  final CredentialStore store;
  final DateTime Function() _clock;

  static const _tokenAtKey = 'auth_token_at';
  static const _meCacheKey = 'me_cache';
  static const _rememberKey = 'remember_me';
  static const _rememberUserKey = 'remember_user';
  static const _rememberPassKey = 'remember_pass';

  /// token 用咗幾耐就順手換條新（伺服器 90 日冇用先過期）。
  static const refreshAfter = Duration(days: 7);

  /// 伺服器話 token 過期／無效（401）之後係 true，登入頁可以提示。
  bool sessionExpired = false;

  static const _urlKey = 'server_url';
  static const _tokenKey = 'auth_token';

  /// 網址由 [ServerConfig] 決定（建置時 `SERVER_URL`）；空 = 本機模式：
  /// 記分、帳本、統計全部喺手機 SQLite，唔會連網。
  static const localModeMessage = '本機模式：未設定伺服器';

  bool get hasServer => baseUrl.isNotEmpty;

  void _requireServer() {
    if (!hasServer) throw ApiException(localModeMessage);
  }

  /// Mini 熄咗或者無網時唔好令 App 卡住；放寬至 12 秒以兼顧遠端／雲端瀏覽器延遲。
  static const timeout = Duration(seconds: 12);

  /// 註冊／登入／寄驗證碼（涉及 Argon2id 同 Resend／SMTP 寄信，伺服器上限 10–15 秒）。
  static const authTimeout = Duration(seconds: 20);

  /// 加密存放（Keystore）讀寫上限：某啲機會好慢甚至唔回應，唔可以卡死開機。
  static const storageTimeout = Duration(seconds: 3);

  Future<String?> _read(String key) async {
    try {
      return await store.read(key).timeout(storageTimeout);
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(String key, String? value) async {
    try {
      await store.write(key, value).timeout(storageTimeout);
    } catch (_) {}
  }

  String baseUrl;
  String? token;

  /// 登入狀態有變（登入、登出、過期、個人資料更新）就 +1。網頁版登入閘聽住佢。
  final authChanges = ValueNotifier<int>(0);

  RemoteUser? _me;

  /// 呢個個人資料係咪今次開 App 由伺服器確認過（唔係上次嘅快取）。
  /// 網頁版要 true 先入得 App（過期 token 唔會靠快取入去）。
  bool onlineConfirmed = false;

  RemoteUser? get me => _me;

  /// 由伺服器攞返嚟嘅個人資料（登入、註冊、驗證、/me…）。
  set me(RemoteUser? value) {
    _me = value;
    onlineConfirmed = value != null;
    authChanges.value++;
  }

  /// 上次嘅快取（離線顯示用；唔算伺服器確認）。
  void _useCachedMe(SharedPreferences p) {
    _me = _cachedMe(p);
    onlineConfirmed = false;
    authChanges.value++;
  }

  /// 網頁版先入得 App：已登入、伺服器確認過、電郵已驗證。
  bool get webSignedIn =>
      token != null && onlineConfirmed && (_me?.emailVerified ?? false);

  /// 開 App 時還原登入：有 token 就自動登入，唔使每次重新輸入。
  ///
  /// [online] 係 false 就只做本機嘢（讀設定、token、上次個人資料），
  /// 唔會連網；開機用呢個，之後再喺背景叫 [restoreOnline]。
  Future<void> load({bool online = true}) async {
    final p = await SharedPreferences.getInstance();
    if (!server.allowCustom && p.containsKey(_urlKey)) {
      // 舊版存低嘅自訂地址唔可以蓋過內置網址
      await p.remove(_urlKey);
    }
    baseUrl = server.resolve(p.getString(_urlKey));
    token = await _read(_tokenKey);
    // 舊版將 token 放咗喺 SharedPreferences：搬去加密存放
    final legacy = p.getString(_tokenKey);
    if (legacy != null) {
      if (token == null) {
        token = legacy;
        await _write(_tokenKey, legacy);
        await _write(_tokenAtKey, '${_clock().millisecondsSinceEpoch}');
      }
      await p.remove(_tokenKey);
    }
    if (token == null || !hasServer) return;
    // 先用上次嘅個人資料當登入咗（伺服器熄咗都照記分）
    _useCachedMe(p);
    if (online) await restoreOnline();
  }

  Future<void>? _restoreOnlineFuture;

  /// 同伺服器確認登入（背景做）：成功就更新資料、需要時換 token；
  /// 伺服器話 401 先登出；連唔到就保持本機登入狀態。
  /// 併發呼叫共用同一個請求，避免冷啟動時重複打 /me 或 /auth/refresh。
  Future<void> restoreOnline() {
    if (token == null || !hasServer) return Future.value();
    return _restoreOnlineFuture ??= _restoreOnlineImpl().whenComplete(() {
      _restoreOnlineFuture = null;
    });
  }

  Future<void> _restoreOnlineImpl() async {
    if (token == null || !hasServer) return;
    final p = await SharedPreferences.getInstance();
    try {
      me = await fetchMe();
      await _cacheMe(me);
      try {
        await _maybeRefresh();
      } catch (_) {
        // 換唔到新 token 唔緊要：舊嗰條伺服器啱啱先確認過
      }
    } on ApiException catch (e) {
      // 只有伺服器明確拒絕先登出；離線／Mini 熄咗就保留登入，用返上次嘅資料。
      if (!e.isOffline && (e.statusCode == 401 || e.statusCode == 403)) {
        await _clearSession(expired: true);
      } else {
        _useCachedMe(p);
      }
    } catch (_) {
      _useCachedMe(p);
    }
  }

  RemoteUser? _cachedMe(SharedPreferences p) {
    final raw = p.getString(_meCacheKey);
    if (raw == null) return null;
    try {
      return RemoteUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// 只係顯示用嘅個人資料（唔係秘密），離線時用。
  Future<void> _cacheMe(RemoteUser? user) async {
    final p = await SharedPreferences.getInstance();
    if (user == null) {
      await p.remove(_meCacheKey);
    } else {
      await p.setString(_meCacheKey, jsonEncode(user.toJson()));
    }
  }

  Future<void> _maybeRefresh() async {
    final at = int.tryParse(await _read(_tokenAtKey) ?? '');
    final age = at == null
        ? refreshAfter
        : _clock().difference(DateTime.fromMillisecondsSinceEpoch(at));
    if (age >= refreshAfter) await refreshToken();
  }

  /// 換新 token（舊嗰條作廢）。舊版伺服器冇呢個 endpoint 就當冇事。
  Future<bool> refreshToken() async {
    if (token == null || !hasServer) return false;
    try {
      final json = await _send('POST', '/auth/refresh');
      await _saveToken(json['token'] as String);
      final user = json['user'];
      if (user is Map<String, dynamic> && user['id'] != null) {
        me = RemoteUser.fromJson(user);
        await _cacheMe(me);
      }
      return true;
    } on ApiException {
      return false;
    }
  }

  Future<void> _clearSession({bool expired = false}) async {
    await _saveToken(null);
    me = null;
    lastBilling = null;
    sessionExpired = expired;
    await _cacheMe(null);
  }

  /// 記住我：帳號密碼只存喺加密存放。
  Future<RememberedLogin> rememberedLogin() async {
    final on = await _read(_rememberKey) == '1';
    if (!on) return const RememberedLogin(remember: false);
    return RememberedLogin(
      remember: true,
      username: await _read(_rememberUserKey),
      password: await _read(_rememberPassKey),
    );
  }

  /// 剔「記住我」就記低；唔剔就清走之前記低嘅帳號密碼。
  Future<void> setRemembered(
    bool remember, {
    String? username,
    String? password,
  }) async {
    if (remember) {
      await _write(_rememberKey, '1');
      await _write(_rememberUserKey, username);
      await _write(_rememberPassKey, password);
    } else {
      await _write(_rememberKey, null);
      await _write(_rememberUserKey, null);
      await _write(_rememberPassKey, null);
    }
  }

  /// 只限 debug（[ServerConfig.allowCustom]）：自訂地址，填空 = 本機模式。
  /// Release 唔理（永遠用內置網址）。
  Future<void> setBaseUrl(String url) async {
    if (!server.allowCustom) return;
    baseUrl = normalizeServerUrl(url);
    final p = await SharedPreferences.getInstance();
    await p.setString(_urlKey, baseUrl);
    if (baseUrl.isEmpty) me = null;
  }

  Future<void> _saveToken(String? value) async {
    token = value;
    authChanges.value++;
    await _write(_tokenKey, value);
    await _write(
      _tokenAtKey,
      value == null ? null : '${_clock().millisecondsSinceEpoch}',
    );
  }

  Uri _u(String path, [Map<String, String>? q]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: q);

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        ..._authHeaders,
      };

  /// 網頁版加 `x-mahjong-web`：伺服器用 HttpOnly cookie 代替 token
  /// （自訂 header 跨站送唔到，順便擋 CSRF）。
  Map<String, String> get _authHeaders => {
        if (token != null) 'authorization': 'Bearer $token',
        if (kIsWeb) webClientHeader: '1',
      };

  static const webClientHeader = 'x-mahjong-web';

  static const _transientStatuses = {502, 503, 504};

  /// 一般 GET 逾時 8 秒（配合 1 次短重試，避免瞬斷 502/503/504 或長卡 12 秒）。
  static const getTimeout = Duration(seconds: 8);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Duration? requestTimeout,
  }) async {
    _requireServer();
    final uri = _u(path, query);
    final limit = requestTimeout ?? (method == 'GET' ? getTimeout : timeout);
    final sentToken = token;
    final headers = _headers;
    final maxAttempts = method == 'GET' ? 2 : 1;
    late http.Response res;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        switch (method) {
          case 'GET':
            res = await http.get(uri, headers: headers).timeout(limit);
          case 'POST':
            res = await http
                .post(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(limit);
          case 'PATCH':
            res = await http
                .patch(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(limit);
          case 'PUT':
            res = await http
                .put(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(limit);
          case 'DELETE':
            res = await http.delete(uri, headers: headers).timeout(limit);
          default:
            throw ApiException('不支援 $method');
        }
        if (attempt < maxAttempts &&
            _transientStatuses.contains(res.statusCode)) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          continue;
        }
        break;
      } catch (_) {
        throw ApiException('連唔到伺服器 $baseUrl');
      }
    }
    Map<String, dynamic> json = {};
    if (res.body.isNotEmpty) {
      try {
        // 大回應（例如成個牌局紀錄）喺背景 isolate 解，唔阻 UI 一格（16ms）。
        json = res.body.length > isolateDecodeThreshold
            ? await compute(_decodeMap, res.body)
            : _decodeMap(res.body);
      } catch (_) {}
    }
    if (res.statusCode >= 400) {
      // 只有「發出時用嘅 token 仍然係目前 token」先清空登入，
      // 避免背景 refreshToken() 換新 token 期間，舊請求 401 誤踢剛更新嘅 session。
      if (res.statusCode == 401 &&
          sentToken != null &&
          token == sentToken &&
          path != '/login' &&
          path != '/register' &&
          !path.startsWith('/auth/') &&
          path != '/logout') {
        await _clearSession(expired: true);
      }
      throw ApiException(
        json['error'] as String? ?? '伺服器錯誤 ${res.statusCode}',
        statusCode: res.statusCode,
        code: json['code'] as String?,
        data: json,
      );
    }
    return json;
  }

  /// 註冊（一定要電郵）：伺服器寄驗證碼，驗證咗先用得網上功能。
  Future<RemoteUser> register({
    required String username,
    required String password,
    required String displayName,
    required String email,
  }) async {
    final json = await _send(
      'POST',
      '/register',
      body: {
        'username': username.trim(),
        'password': password,
        'displayName': displayName.trim(),
        'email': email.trim(),
      },
      requestTimeout: authTimeout,
    );
    await _saveToken(json['token'] as String);
    me = RemoteUser.fromJson(json['user'] as Map<String, dynamic>);
    sessionExpired = false;
    await _cacheMe(me);
    return me!;
  }

  /// [identifier]：用戶名或者電郵。[remember] 唔係 null 就同時更新「記住我」。
  Future<RemoteUser> login({
    required String identifier,
    required String password,
    bool? remember,
  }) async {
    final id = identifier.trim();
    final json = await _send(
      'POST',
      '/login',
      body: {'identifier': id, 'username': id, 'password': password},
      requestTimeout: authTimeout,
    );
    await _saveToken(json['token'] as String);
    me = RemoteUser.fromJson(json['user'] as Map<String, dynamic>);
    sessionExpired = false;
    await _cacheMe(me);
    if (remember != null) {
      await setRemembered(remember, username: id, password: password);
    }
    return me!;
  }

  /// Google／Apple 登入（冇帳號就開新帳號；唔會按 email 併入舊帳號）。
  Future<RemoteUser> loginWithProvider(SocialCredential c) async {
    final json = await _send(
      'POST',
      '/auth/${c.provider}',
      body: c.toJson(),
      requestTimeout: authTimeout,
    );
    await _saveToken(json['token'] as String);
    me = RemoteUser.fromJson(json['user'] as Map<String, dynamic>);
    lastBilling = null;
    sessionExpired = false;
    await _cacheMe(me);
    return me!;
  }

  Future<LinkedIdentities> identities() async =>
      LinkedIdentities.fromJson(await _send('GET', '/me/identities'));

  Future<LinkedIdentities> linkIdentity(SocialCredential c) async =>
      LinkedIdentities.fromJson(
        await _send('POST', '/me/identities/${c.provider}', body: c.toJson()),
      );

  Future<LinkedIdentities> unlinkIdentity(String provider) async =>
      LinkedIdentities.fromJson(
        await _send('DELETE', '/me/identities/$provider'),
      );

  /// 最近一次 /me 帶返嚟嘅訂閱狀態（EntitlementService 用）。
  BillingStatus? lastBilling;

  Future<BillingStatus> billingStatus() async =>
      BillingStatus.fromJson(await _send('GET', '/billing/status'));

  /// 將商店購買交俾伺服器驗證（伺服器向 Google／Apple 查）。
  Future<BillingStatus> verifyPurchase(VerifiablePurchase p) async =>
      BillingStatus.fromJson(
        await _send('POST', '/billing/verify', body: p.toJson()),
      );

  // ---- G-P1-04 推播 device token（BE：MJ-NEXT-G-P1-04-api-draft.md） ----
  /// 登出前由 [PushService] 暫存，logout 時一併 unregister（async 讀 store）。
  Future<String?> Function()? pendingPushToken;

  Future<Map<String, dynamic>> registerPushDevice({
    required String token,
    String platform = 'android',
    String? appVersion,
  }) =>
      _send('PUT', '/me/device-tokens', body: {
        'token': token,
        'platform': platform,
        if (appVersion != null) 'appVersion': appVersion,
      });

  Future<void> unregisterPushDevice(String token) =>
      _send('DELETE', '/me/device-tokens', body: {'token': token});

  /// `pushEnabled:false` = opt-out（token 可留）；true 恢復。
  Future<RemoteUser> setPushEnabled(bool enabled) async {
    final json = await _send('PATCH', '/me', body: {'pushEnabled': enabled});
    me = RemoteUser.fromJson(json);
    await _cacheMe(me);
    return me!;
  }

  /// GET /me 最新 `pushEnabled`（缺欄當 true）。
  Future<bool> fetchPushEnabled() async {
    final user = await fetchMe();
    return user.pushEnabled;
  }

  /// 登出：清走 token（盡量通知伺服器作廢），但「記住我」嘅帳號密碼保留。
  /// 推播 token 先 unregister，唔好 logout 後仲推俾已登出帳號。
  Future<void> logout() async {
    final pushToken = await pendingPushToken?.call();
    if (token != null && hasServer) {
      if (pushToken != null && pushToken.isNotEmpty) {
        try {
          await unregisterPushDevice(pushToken);
        } catch (_) {}
      }
      try {
        await _send('POST', '/logout');
      } catch (_) {}
    }
    await _clearSession();
  }

  Future<RemoteUser> fetchMe() async {
    final json = await _send('GET', '/me');
    me = RemoteUser.fromJson(json);
    await _cacheMe(me);
    final billing = json['billing'];
    lastBilling = billing is Map<String, dynamic>
        ? BillingStatus.fromJson(billing)
        : null;
    return me!;
  }

  Future<RemoteUser> updateMe({String? displayName}) async {
    final json = await _send(
      'PATCH',
      '/me',
      body: {
        if (displayName != null) 'displayName': displayName,
      },
    );
    me = RemoteUser.fromJson(json);
    return me!;
  }

  Future<List<RemoteUser>> search(String q) async {
    final json = await _send('GET', '/users', query: {'q': q});
    return [
      for (final u in json['users'] as List)
        RemoteUser.fromJson(u as Map<String, dynamic>),
    ];
  }

  Future<FriendLists> friends() async {
    final json = await _send('GET', '/friends');
    List<RemoteUser> parse(String key) => [
          for (final u in (json[key] as List? ?? const []))
            RemoteUser.fromJson(u as Map<String, dynamic>),
        ];
    return FriendLists(
      friends: parse('friends'),
      incoming: parse('incoming'),
      outgoing: parse('outgoing'),
    );
  }

  /// 加好友；回傳之後嘅關係（對方已經申請咗加我就即刻變好友）。
  Future<FriendRelation> requestFriend(String username) async {
    final json =
        await _send('POST', '/friends/request', body: {'username': username});
    return json['relation'] == null
        ? FriendRelation.outgoing
        : parseRelation(json['relation']);
  }

  /// 搜尋（有關係狀態）：完整用戶名搵到任何人；部分名只限有關係嘅人。
  Future<List<UserHit>> searchUsers(String q) async {
    final json = await _send('GET', '/users', query: {'q': q});
    return [
      for (final u in (json['users'] as List).cast<Map<String, dynamic>>())
        UserHit(RemoteUser.fromJson(u), parseRelation(u['relation'])),
    ];
  }

  Future<void> cancelFriendRequest(String userId) =>
      _send('POST', '/friends/cancel', body: {'userId': userId});

  Future<List<FriendSuggestion>> suggestions({int limit = 20}) async {
    final json = await _send(
      'GET',
      '/friends/suggestions',
      query: {'limit': '$limit'},
    );
    return [
      for (final s
          in (json['suggestions'] as List).cast<Map<String, dynamic>>())
        FriendSuggestion.fromJson(s),
    ];
  }

  Future<void> dismissSuggestion(String userId) =>
      _send('POST', '/friends/suggestions/$userId/dismiss');

  Future<void> acceptFriend(String userId) =>
      _send('POST', '/friends/accept', body: {'userId': userId});

  Future<void> rejectFriend(String userId) =>
      _send('POST', '/friends/reject', body: {'userId': userId});

  /// Soft-delete 好友（保留對戰紀錄）。204。
  Future<void> deleteFriend(String userId) =>
      _send('DELETE', '/friends/$userId');

  // ---------- 頭像 ----------

  /// 上傳已裁好嘅 JPEG（伺服器上限 512 KB）。
  Future<RemoteUser> uploadAvatar(Uint8List bytes) async {
    _requireServer();
    late http.Response res;
    try {
      res = await http
          .post(
            _u('/me/avatar'),
            headers: {
              'content-type': 'image/jpeg',
              ..._authHeaders,
            },
            body: bytes,
          )
          .timeout(timeout);
    } catch (_) {
      throw ApiException('連唔到伺服器 $baseUrl');
    }
    final json = _decode(res.body);
    if (res.statusCode >= 400) {
      throw ApiException(
        json['error'] as String? ?? '伺服器錯誤 ${res.statusCode}',
        statusCode: res.statusCode,
        code: json['code'] as String?,
      );
    }
    me = RemoteUser.fromJson(json);
    return me!;
  }

  Future<void> deleteAvatar() async {
    final json = await _send('DELETE', '/me/avatar');
    me = RemoteUser.fromJson(json);
  }

  // ---------- 好友分類／圈子（私人，跟帳號同步）----------

  Future<List<Map<String, dynamic>>> listGroups() async {
    final json = await _send('GET', '/me/groups');
    return (json['groups'] as List? ?? const []).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> putGroup(
    String id, {
    required String name,
    required List<String> memberIds,
    required int updatedAt,
    String? rulesJson,
  }) =>
      _send('PUT', '/me/groups/$id', body: {
        'name': name,
        'memberIds': memberIds,
        'updatedAt': updatedAt,
        'rulesJson': rulesJson,
      });

  Future<void> deleteRemoteGroup(String id) async {
    await _send('DELETE', '/me/groups/$id');
  }

  // ---------- 自訂快捷玩法 ----------

  Future<List<Map<String, dynamic>>> listRulesPresets() async {
    final json = await _send('GET', '/me/rules-presets');
    return (json['presets'] as List? ?? const []).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> putRulesPreset(
    String id, {
    required String name,
    required String rulesJson,
    required int updatedAt,
  }) =>
      _send('PUT', '/me/rules-presets/$id', body: {
        'name': name,
        'rulesJson': rulesJson,
        'updatedAt': updatedAt,
      });

  Future<void> deleteRemoteRulesPreset(String id) async {
    await _send('DELETE', '/me/rules-presets/$id');
  }

  // ---------- 全日局（私人，跟帳號同步）----------

  Future<List<Map<String, dynamic>>> listDaySessions() async {
    final json = await _send('GET', '/me/day-sessions');
    return (json['daySessions'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> putDaySession(
    String id,
    Map<String, dynamic> body,
  ) =>
      _send('PUT', '/me/day-sessions/$id', body: body);

  Future<void> deleteRemoteDaySession(String id) async {
    await _send('DELETE', '/me/day-sessions/$id');
  }

  // ---------- 港麻讀牌 AI 訓練紀錄（私人，跟帳號雲端同步）----------

  Future<List<Map<String, dynamic>>> listTrainerSessions() async {
    final json = await _send('GET', '/me/trainer-sessions');
    return (json['trainerSessions'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> putTrainerSession(
    String id,
    Map<String, dynamic> body,
  ) =>
      _send('PUT', '/me/trainer-sessions/$id', body: body);

  Future<void> deleteRemoteTrainerSession(String id) async {
    await _send('DELETE', '/me/trainer-sessions/$id');
  }
  // ---------- guild 聊天／共享快捷／統計 ----------

  Future<List<Map<String, dynamic>>> listGroupMessages(
    String groupId, {
    int after = 0,
    int limit = 50,
  }) async {
    final json = await _send(
      'GET',
      '/me/groups/$groupId/messages?after=$after&limit=$limit',
    );
    return (json['messages'] as List? ?? const []).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> postGroupMessage(
    String groupId, {
    required String body,
    String? id,
  }) =>
      _send('POST', '/me/groups/$groupId/messages', body: {
        'body': body,
        if (id != null) 'id': id,
      });

  Future<void> deleteGroupMessage(String groupId, String messageId) async {
    await _send('DELETE', '/me/groups/$groupId/messages/$messageId');
  }

  Future<List<Map<String, dynamic>>> listGroupPresets(String groupId) async {
    final json = await _send('GET', '/me/groups/$groupId/presets');
    return (json['presets'] as List? ?? const []).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> putGroupPreset(
    String groupId,
    String presetId, {
    required String name,
    required String rulesJson,
    required int updatedAt,
  }) =>
      _send('PUT', '/me/groups/$groupId/presets/$presetId', body: {
        'name': name,
        'rulesJson': rulesJson,
        'updatedAt': updatedAt,
      });

  Future<void> deleteGroupPreset(String groupId, String presetId) async {
    await _send('DELETE', '/me/groups/$groupId/presets/$presetId');
  }

  Future<Map<String, dynamic>> groupStats(String groupId) => _send(
        'GET',
        '/me/groups/$groupId/stats',
        query: {'tzOffset': '${DateTime.now().timeZoneOffset.inMinutes}'},
      );

  Future<Map<String, dynamic>> uploadGroupIcon(
      String id, Uint8List bytes) async {
    _requireServer();
    late http.Response res;
    try {
      res = await http
          .post(
            _u('/me/groups/$id/icon'),
            headers: {
              'content-type': 'image/jpeg',
              ..._authHeaders,
            },
            body: bytes,
          )
          .timeout(timeout);
    } catch (_) {
      throw ApiException('連唔到伺服器 $baseUrl');
    }
    final json = _decode(res.body);
    if (res.statusCode >= 400) {
      throw ApiException(
        json['error'] as String? ?? '伺服器錯誤 ${res.statusCode}',
        statusCode: res.statusCode,
        code: json['code'] as String?,
      );
    }
    return json;
  }

  Future<Map<String, dynamic>> deleteGroupIcon(String id) async =>
      _send('DELETE', '/me/groups/$id/icon');

  Future<Uint8List?> fetchGroupIcon(String id) async {
    _requireServer();
    late http.Response res;
    try {
      res = await http
          .get(_u('/me/groups/$id/icon'), headers: _headers)
          .timeout(timeout);
    } catch (_) {
      throw ApiException('連唔到伺服器 $baseUrl');
    }
    if (res.statusCode == 404) return null;
    if (res.statusCode >= 400) {
      throw ApiException('攞唔到分類圖示', statusCode: res.statusCode);
    }
    return res.bodyBytes;
  }

  // ---------- 管理後台（伺服器逐個請求查角色）----------

  /// /admin/* 請求。
  Future<Map<String, dynamic>> admin(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) {
    if (!path.startsWith('/admin/')) {
      throw ArgumentError.value(path, 'path', '只限 /admin/');
    }
    return _send(method, path, body: body, query: query);
  }

  /// 下載管理後台檔案（備份）。
  Future<Uint8List> adminDownload(String path) async {
    if (!path.startsWith('/admin/')) {
      throw ArgumentError.value(path, 'path', '只限 /admin/');
    }
    _requireServer();
    late http.Response res;
    try {
      res = await http
          .get(_u(path), headers: _headers)
          .timeout(const Duration(minutes: 2));
    } catch (_) {
      throw ApiException('連唔到伺服器 $baseUrl');
    }
    if (res.statusCode >= 400) {
      final j = _decode(res.body);
      throw ApiException(j['error'] as String? ?? '下載唔到',
          statusCode: res.statusCode, code: j['code'] as String?, data: j);
    }
    return res.bodyBytes;
  }

  /// 攞某個用戶嘅頭像；冇相回 null。
  Future<Uint8List?> fetchAvatar(String userId) async {
    _requireServer();
    late http.Response res;
    try {
      res = await http
          .get(_u('/users/$userId/avatar'), headers: _headers)
          .timeout(timeout);
    } catch (_) {
      throw ApiException('連唔到伺服器 $baseUrl');
    }
    if (res.statusCode == 404) return null;
    if (res.statusCode >= 400) {
      throw ApiException('攞唔到頭像', statusCode: res.statusCode);
    }
    return res.bodyBytes;
  }

  // ---------- 電郵同密碼 ----------

  /// 網上功能嘅帳號條件：有伺服器 + 登入 + 已驗證電郵（Premium 另計）。
  bool get onlineAccount => hasServer && me != null && me!.emailVerified;

  /// 登入咗但未驗證電郵（要去驗證先用得網上功能）。
  bool get needsEmailVerification =>
      hasServer && me != null && !me!.emailVerified;

  Future<RemoteUser> _takeUser(Map<String, dynamic> json) async {
    final user = json['user'];
    if (user is Map<String, dynamic> && user['id'] != null) {
      me = RemoteUser.fromJson(user);
      await _cacheMe(me);
    }
    return me!;
  }

  /// 加／改電郵：寄驗證碼去新地址（驗證咗先生效）。
  Future<RemoteUser> requestEmail(String email) async => _takeUser(await _send(
      'POST', '/me/email',
      body: {'email': email.trim()}, requestTimeout: authTimeout));

  /// 再寄驗證碼（60 秒冷卻；429 有 [ApiException.retryAfterSeconds]）。
  Future<RemoteUser> resendEmailCode() async => _takeUser(await _send(
      'POST', '/me/email/resend',
      requestTimeout: authTimeout));

  Future<RemoteUser> verifyEmail(String code) async => _takeUser(
      await _send('POST', '/me/email/verify', body: {'code': code.trim()}));

  /// 忘記密碼：有呢個電郵嘅帳號就寄碼（回應唔透露有冇）。
  Future<void> forgotPassword(String email) => _send(
      'POST', '/auth/password/forgot',
      body: {'email': email.trim()}, requestTimeout: authTimeout);

  /// 驗證重設碼 → 一次性 resetToken。
  Future<String> verifyResetCode(String email, String code) async {
    final json = await _send('POST', '/auth/password/verify',
        body: {'email': email.trim(), 'code': code.trim()});
    return json['resetToken'] as String;
  }

  /// 設定新密碼：其他裝置全部登出，呢部機用新 token 登入。
  /// 有「記住我」就換埋記低嘅密碼。
  Future<RemoteUser> resetPassword({
    required String email,
    required String resetToken,
    required String password,
  }) async {
    final json = await _send(
      'POST',
      '/auth/password/reset',
      body: {
        'email': email.trim(),
        'resetToken': resetToken,
        'password': password,
      },
      requestTimeout: authTimeout,
    );
    await _saveToken(json['token'] as String);
    sessionExpired = false;
    final user = await _takeUser(json);
    final r = await rememberedLogin();
    if (r.remember) {
      await setRemembered(true, username: r.username, password: password);
    }
    return user;
  }

  // ---------- 牌局同步 ----------

  /// 邊啲帳號（自己同好友）喺進行中牌局。
  Future<Set<String>> liveStatus(Iterable<String> userIds) async {
    final ids = userIds.toSet().toList();
    if (ids.isEmpty) return {};
    final json = await _send('POST', '/users/live-status', body: {'ids': ids});
    return {
      for (final id in (json['busy'] as List? ?? const []))
        if (id is String) id,
    };
  }

  /// 枱主刪除牌局（伺服器放返座位）。
  Future<void> deleteSession(String id) => _send('DELETE', '/sessions/$id');

  Future<Map<String, dynamic>> putSession(
          String id, Map<String, dynamic> payload) =>
      _send('PUT', '/sessions/$id', body: payload);

  /// 用房間碼入進行中牌局（Premium 網上功能）。
  Future<Map<String, dynamic>> joinByCode(String code) =>
      _send('POST', '/sessions/join',
          body: {'code': code.trim().toUpperCase()});

  /// 枱主重設進行中牌局嘅房間碼（舊碼即時失效）。
  Future<String?> regenerateJoinCode(String sessionId) async {
    final j = await _send('POST', '/sessions/$sessionId/room-code/regenerate');
    return j['joinCode'] as String?;
  }

  /// 枱主撤銷進行中牌局嘅房間碼（即時失效）。
  Future<void> revokeJoinCode(String sessionId) async {
    await _send('DELETE', '/sessions/$sessionId/room-code');
  }

  /// 伺服器健康檢查時限（判斷要唔要轉本機）。
  static const healthTimeout = Duration(seconds: 3);

  /// `GET /health`：3 秒內回 200 先當連到。唔會 throw。
  Future<bool> health() async {
    if (!hasServer) return false;
    try {
      final res = await http.get(_u('/health'),
          headers: const {'accept': 'application/json'}).timeout(healthTimeout);
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// 我有份、由第二個人記緊嘅進行中牌局。
  /// 我有份嘅進行中牌局（連埋轉咗俾我做枱主、本機未有嘅）。
  Future<List<Map<String, dynamic>>> liveSessions() async {
    final json = await _send('GET', '/me/live-sessions?includeOwn=1');
    return (json['sessions'] as List).cast<Map<String, dynamic>>();
  }

  /// 枱主將呢場轉俾 [userId]（呢場有份嘅帳號）。伺服器驗證同記錄。
  Future<void> transferHost(String sessionId, String userId) =>
      _send('POST', '/sessions/$sessionId/host', body: {'userId': userId});

  /// §33 poker append-only action（client_id 去重）。回傳含 server `seq`。
  Future<Map<String, dynamic>> postPokerAction(
    String sessionId,
    Map<String, dynamic> action,
  ) =>
      _send('POST', '/sessions/$sessionId/poker/actions', body: {
        'clientId': action['client_id'] ?? action['clientId'],
        'playerId': action['player_id'] ?? action['playerId'],
        'seq': action['seq'] ?? 0,
        'type': action['type'],
        'action': action,
      });

  /// actions + latestSeq（server 單調）。
  Future<({List<Map<String, dynamic>> actions, int latestSeq})>
      pokerActionsDetailed(
    String sessionId, {
    int after = 0,
  }) async {
    final json = await _send(
      'GET',
      '/sessions/$sessionId/poker/actions',
      query: {'after': '$after'},
    );
    return (
      actions: [
        for (final a in (json['actions'] as List? ?? const []))
          a as Map<String, dynamic>,
      ],
      latestSeq: (json['latestSeq'] as num?)?.toInt() ?? 0,
    );
  }

  Future<List<Map<String, dynamic>>> pokerActions(
    String sessionId, {
    int after = 0,
  }) async {
    final r = await pokerActionsDetailed(sessionId, after: after);
    return r.actions;
  }

  /// 一場牌局（有份先睇到）：連逐鋪資料（`game`）。
  Future<Map<String, dynamic>> session(String id) =>
      _send('GET', '/sessions/$id');

  // ---------- G-P1-02 更正申請 ----------

  Future<Map<String, dynamic>> createSessionCorrection(
    String sessionId, {
    required Map<String, dynamic> proposed,
    String? reason,
  }) =>
      _send('POST', '/sessions/$sessionId/corrections', body: {
        'proposed': proposed,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });

  Future<List<Map<String, dynamic>>> listSessionCorrections(
      String sessionId) async {
    final json = await _send('GET', '/sessions/$sessionId/corrections');
    return (json['corrections'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> getSessionCorrection(
          String sessionId, String correctionId) =>
      _send('GET', '/sessions/$sessionId/corrections/$correctionId');

  Future<Map<String, dynamic>> decideSessionCorrection(
    String sessionId,
    String correctionId, {
    required String decision,
    String? note,
  }) =>
      _send('POST', '/sessions/$sessionId/corrections/$correctionId/decide',
          body: {
            'decision': decision,
            if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
          });

  Future<Map<String, dynamic>> cancelSessionCorrection(
          String sessionId, String correctionId) =>
      _send('POST', '/sessions/$sessionId/corrections/$correctionId/cancel');

  Future<List<Map<String, dynamic>>> listSessionAudit(
    String sessionId, {
    int limit = 50,
    int offset = 0,
  }) async {
    final json = await _send(
      'GET',
      '/sessions/$sessionId/audit',
      query: {'limit': '$limit', 'offset': '$offset'},
    );
    return (json['entries'] as List? ?? json['audit'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
  }

  /// 刪除帳號（伺服器刪資料；共同牌局變返普通名）。成功就登出。
  /// 回傳：仲有冇商店訂閱要自己去取消。
  Future<bool> deleteAccount() async {
    final json = await _send('DELETE', '/me');
    await setRemembered(false);
    await _clearSession();
    return json['manageSubscriptionInStore'] == true;
  }

  Future<List<Map<String, dynamic>>> mySessions({String? mode}) async {
    final json = await _send(
      'GET',
      '/me/sessions',
      query: mode == null ? null : {'mode': mode},
    );
    return [
      for (final s in json['sessions'] as List) s as Map<String, dynamic>,
    ];
  }

  Future<Map<String, dynamic>> headToHead(String userId, {String? mode}) =>
      _send(
        'GET',
        '/users/$userId/head-to-head',
        query: mode == null ? null : {'mode': mode},
      );

  /// 雀魂風戰績：任何登入用戶都可睇（唔使係好友）。
  Future<Map<String, dynamic>> userPlayStyle(String userId, {String? mode}) =>
      _send(
        'GET',
        '/users/$userId/play-style',
        query: mode == null ? null : {'mode': mode},
      );

  Map<String, dynamic> _decode(String body) {
    if (body.isEmpty) return {};
    try {
      return jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<bool> ping() async {
    if (!hasServer) return false;
    try {
      await _send('GET', '/health');
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// 超過呢個大小（字元）嘅 JSON 回應用 compute() 解。
const isolateDecodeThreshold = 64 * 1024;

Map<String, dynamic> _decodeMap(String body) =>
    jsonDecode(body) as Map<String, dynamic>;
