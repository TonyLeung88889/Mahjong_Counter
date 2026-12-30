part of '../api.dart';

/// 訂閱驗證同商店通知。商店 API 係唯一真相：App 同 webhook 只係「提示去查」。
extension BillingRoutes on Api {
  bool isPremium(String userId) {
    if (!isPremiumRequired) return true;
    if (premiumTestUsers.isNotEmpty) {
      final rows =
          db.select('SELECT username FROM users WHERE id = ?', [userId]);
      if (rows.isNotEmpty &&
          premiumTestUsers.contains(rows.first['username'] as String)) {
        return true;
      }
    }
    return entitlements.active(userId) != null;
  }

  /// 包住要 Premium 嘅 handler：未登入照交俾 handler（佢會回 401）；
  /// 登入咗但冇權益就回 402 PREMIUM_REQUIRED。
  Function premium(Function handler) =>
      (Request request, [String? a, String? b]) {
        final uid = _userId(request);
        if (uid != null && !isPremium(uid)) {
          return _json(
            {'error': '呢個功能要 Premium', 'code': 'PREMIUM_REQUIRED'},
            status: 402,
          );
        }
        return Function.apply(
            handler, [request, if (a != null) a, if (b != null) b]);
      };

  Map<String, dynamic> _billingStatus(String uid) {
    final e = entitlements.active(uid);
    return {
      'premium': isPremium(uid),
      // false = 伺服器關咗 Premium 要求（REQUIRE_PREMIUM=false 或管理後台關閉）：全部人免費開放
      'required': isPremiumRequired,
      'productId': premiumProductId,
      'accountToken': entitlements.ensureAccountToken(uid),
      if (e != null) 'entitlement': e.toJson(),
      'graceDays': premiumGrace.inDays,
    };
  }

  Future<Response> _billingStatusRoute(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    return _json(_billingStatus(uid));
  }

  /// POST /billing/verify
  /// {platform: google, purchaseToken} 或 {platform: apple, transactionId}
  Future<Response> _verifyPurchase(Request request) async {
    final uid = _userId(request);
    if (uid == null) return _json({'error': '未登入'}, status: 401);
    final body = _body(request, await request.readAsString());
    if (body == null) return _json({'error': 'JSON 無效'}, status: 400);
    final platform = body['platform'];
    final StoreSubscription sub;
    try {
      sub = switch (platform) {
        'google' => await playStore.fetch(_required(body, 'purchaseToken')),
        'apple' => await _appleLatest(_required(body, 'transactionId')),
        _ => throw const FormatException('platform'),
      };
    } on FormatException {
      return _json({'error': '參數唔啱'}, status: 400);
    } on BillingNotConfigured {
      stderr.writeln('購買驗證未開放：$platform 收費未設定（user $uid）');
      return _json(
        {
          'error': billingNotConfiguredMessage,
          'code': 'BILLING_NOT_CONFIGURED'
        },
        status: 503,
      );
    } on StoreException catch (e) {
      return e.notFound
          ? _json({'error': '搵唔到呢個購買', 'code': 'PURCHASE_NOT_FOUND'},
              status: 404)
          : _json({'error': '暫時驗證唔到', 'code': 'STORE_UNAVAILABLE'},
              status: 502);
    }
    if (sub.productId != premiumProductId) {
      return _json({'error': '產品唔啱'}, status: 400);
    }
    final token = entitlements.ensureAccountToken(uid);
    if (sub.accountToken != null && sub.accountToken != token) {
      return _json(
        {'error': '呢個訂閱屬於另一個帳號', 'code': 'ACCOUNT_MISMATCH'},
        status: 409,
      );
    }
    try {
      entitlements.save(uid, sub);
    } on EntitlementConflict {
      return _json(
        {'error': '呢個訂閱已經連結咗另一個帳號', 'code': 'ALREADY_LINKED'},
        status: 409,
      );
    }
    return _json(_billingStatus(uid));
  }

  /// 交易 → 用 originalTransactionId 再攞最新狀態（續訂、取消）。
  Future<StoreSubscription> _appleLatest(String transactionId) async {
    final t = await appStore.fetchTransaction(transactionId);
    try {
      return await appStore.fetchStatus(t.originalTransactionId);
    } on StoreException {
      return t;
    }
  }

  static String _required(Map<String, dynamic> body, String key) {
    final v = body[key];
    if (v is! String || v.isEmpty) throw FormatException(key);
    return v;
  }

  /// 搵訂閱屬於邊個：已有紀錄 → 嗰個用戶；否則用買嗰陣傳入嘅帳號識別。
  String? _ownerFor(StoreSubscription s, [String? token]) =>
      entitlements.ownerOf(s.platform, s.originalTransactionId) ??
      (token == null ? null : entitlements.byPurchaseToken(token)?.userId) ??
      (s.accountToken == null
          ? null
          : entitlements.userForAccountToken(s.accountToken!));

  void _applyNotification(StoreSubscription s, [String? token]) {
    final owner = _ownerFor(s, token);
    if (owner == null) return; // 未綁任何帳號：等 App 嚟 verify
    try {
      entitlements.save(owner, s);
    } on EntitlementConflict {
      // 唔會發生（owner 就係由紀錄攞）；保險起見唔改
    }
  }

  /// Google Play RTDN（Pub/Sub push）。網址要帶 ?token=RTDN_PUSH_TOKEN。
  Future<Response> _playRtdn(Request request) async {
    final auth = rtdnAuth;
    final push = rtdnPushToken;
    if (auth == null && push == null) {
      return _json({'code': 'BILLING_NOT_CONFIGURED'}, status: 503);
    }
    // 有設定 OIDC 就一定要 Google 簽嘅 JWT；?token= 只係額外一層
    if (auth != null && !await auth.check(request.headers['authorization'])) {
      return _json({'error': 'forbidden'}, status: 403);
    }
    if (push != null &&
        !constantTimeEquals(
            utf8.encode(request.url.queryParameters['token'] ?? ''),
            utf8.encode(push))) {
      return _json({'error': 'forbidden'}, status: 403);
    }
    final body = _body(request, await request.readAsString());
    final data = (body?['message'] as Map?)?['data'];
    if (data is! String) return _json({'error': '格式唔啱'}, status: 400);
    final Map<String, dynamic> n;
    try {
      n = jsonDecode(utf8.decode(base64.decode(data))) as Map<String, dynamic>;
    } on FormatException {
      return _json({'error': '格式唔啱'}, status: 400);
    }
    final token =
        (n['subscriptionNotification'] as Map?)?['purchaseToken'] as String?;
    if (token == null) return _json({'ok': true}); // testNotification 等
    try {
      _applyNotification(await playStore.fetch(token), token);
    } on BillingNotConfigured {
      return _json({'code': 'BILLING_NOT_CONFIGURED'}, status: 503);
    } on StoreException catch (e) {
      if (!e.notFound) return _json({'error': 'retry'}, status: 502);
    }
    return _json({'ok': true});
  }

  /// App Store Server Notifications v2。先驗 JWS（x5c 鏈到 Apple Root CA G3），
  /// 再由通知攞 originalTransactionId，狀態一律再向 App Store Server API 查。
  Future<Response> _appleNotification(Request request) async {
    final body = _body(request, await request.readAsString());
    final signed = body?['signedPayload'];
    if (signed is! String) return _json({'error': '格式唔啱'}, status: 400);
    final String original;
    try {
      final payload = appleNotifications.verify(signed);
      final info = (payload['data'] as Map?)?['signedTransactionInfo'];
      if (info is! String) return _json({'ok': true}); // TEST 等
      original = '${appleNotifications.verify(info)['originalTransactionId']}';
    } on JwsVerificationException {
      return _json({'error': 'forbidden'}, status: 403);
    } on Object {
      return _json({'error': '格式唔啱'}, status: 400);
    }
    try {
      _applyNotification(await appStore.fetchStatus(original));
    } on BillingNotConfigured {
      return _json({'code': 'BILLING_NOT_CONFIGURED'}, status: 503);
    } on StoreException catch (e) {
      if (!e.notFound) return _json({'error': 'retry'}, status: 502);
    }
    return _json({'ok': true});
  }
}
