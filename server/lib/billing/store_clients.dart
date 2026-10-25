/// Google Play／App Store 訂閱查詢。伺服器只信「由商店 API 直接攞返嚟」嘅狀態：
/// App 送嚟嘅 token、webhook 送嚟嘅通知都只係「提示去查」，唔會直接信內容。
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;

/// 呼叫商店 API 嘅時限。
const storeApiTimeout = Duration(seconds: 10);

/// 商店 API 用嘅 access token／JWT 有效期（Apple 上限 60 分鐘）。
const storeJwtLifetime = Duration(minutes: 20);

enum SubscriptionStatus { active, grace, onHold, canceled, expired, revoked }

class StoreSubscription {
  const StoreSubscription({
    required this.platform,
    required this.productId,
    required this.originalTransactionId,
    required this.expiresAt,
    required this.status,
    this.purchaseToken,
    this.accountToken,
    this.autoRenew = false,
  });

  /// `google` 或 `apple`。
  final String platform;
  final String productId;

  /// 一個訂閱嘅永久 id（Apple originalTransactionId；Google 用 purchaseToken
  /// 鏈嘅第一個 token），用嚟保證一個訂閱只綁一個帳號。
  final String originalTransactionId;
  final String? purchaseToken;
  final DateTime expiresAt;
  final SubscriptionStatus status;

  /// 買嗰陣 App 傳入嘅帳號識別（Play obfuscatedAccountId／Apple appAccountToken）。
  final String? accountToken;
  final bool autoRenew;
}

class StoreException implements Exception {
  StoreException(this.message, {this.notFound = false});
  final String message;
  final bool notFound;
  @override
  String toString() => 'StoreException: $message';
}

/// 未設定商店憑證：明確拒絕（503 BILLING_NOT_CONFIGURED），唔會假裝成功。
class BillingNotConfigured implements Exception {
  BillingNotConfigured(this.platform);
  final String platform;
  @override
  String toString() => '$platform 收費未設定（缺環境變數）';
}

abstract interface class PlayStoreClient {
  bool get configured;
  Future<StoreSubscription> fetch(String purchaseToken);
}

abstract interface class AppStoreClient {
  bool get configured;
  Future<StoreSubscription> fetchTransaction(String transactionId);
  Future<StoreSubscription> fetchStatus(String originalTransactionId);
}

/// 冇設定：所有查詢都 throw [BillingNotConfigured]。
class UnconfiguredPlayStore implements PlayStoreClient {
  const UnconfiguredPlayStore();
  @override
  bool get configured => false;
  @override
  Future<StoreSubscription> fetch(String purchaseToken) =>
      throw BillingNotConfigured('google');
}

class UnconfiguredAppStore implements AppStoreClient {
  const UnconfiguredAppStore();
  @override
  bool get configured => false;
  @override
  Future<StoreSubscription> fetchTransaction(String id) =>
      throw BillingNotConfigured('apple');
  @override
  Future<StoreSubscription> fetchStatus(String id) =>
      throw BillingNotConfigured('apple');
}

/// Google Play Developer API：purchases.subscriptionsv2.get。
/// 用 service account（GOOGLE_SERVICE_ACCOUNT_JSON）換 OAuth access token。
class GooglePlayApiClient implements PlayStoreClient {
  GooglePlayApiClient({
    required this.packageName,
    required Map<String, dynamic> serviceAccount,
    http.Client? client,
    DateTime Function()? clock,
  })  : _account = serviceAccount,
        _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  static const _scope = 'https://www.googleapis.com/auth/androidpublisher';
  final String packageName;
  final Map<String, dynamic> _account;
  final http.Client _client;
  final DateTime Function() _clock;
  String? _accessToken;
  DateTime? _accessExpiry;

  @override
  bool get configured => true;

  Future<String> _token() async {
    if (_accessToken != null && _clock().isBefore(_accessExpiry!)) {
      return _accessToken!;
    }
    final tokenUri = (_account['token_uri'] as String?) ??
        'https://oauth2.googleapis.com/token';
    final assertion = JWT({
      'iss': _account['client_email'],
      'scope': _scope,
      'aud': tokenUri,
    }).sign(
      RSAPrivateKey(_account['private_key'] as String),
      algorithm: JWTAlgorithm.RS256,
      expiresIn: storeJwtLifetime,
    );
    final res = await _client.post(Uri.parse(tokenUri), body: {
      'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      'assertion': assertion,
    }).timeout(storeApiTimeout);
    if (res.statusCode != 200) {
      throw StoreException('Google OAuth ${res.statusCode}');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    _accessToken = j['access_token'] as String;
    final secs = (j['expires_in'] as num?)?.toInt() ?? 3600;
    _accessExpiry = _clock().add(Duration(seconds: secs - 60));
    return _accessToken!;
  }

  @override
  Future<StoreSubscription> fetch(String purchaseToken) async {
    final uri = Uri.https(
      'androidpublisher.googleapis.com',
      '/androidpublisher/v3/applications/$packageName'
          '/purchases/subscriptionsv2/tokens/$purchaseToken',
    );
    final res = await _client.get(uri, headers: {
      'authorization': 'Bearer ${await _token()}',
    }).timeout(storeApiTimeout);
    if (res.statusCode == 404 || res.statusCode == 410) {
      throw StoreException('Play 搵唔到呢個購買', notFound: true);
    }
    if (res.statusCode != 200) throw StoreException('Play ${res.statusCode}');
    return parsePlaySubscription(
      jsonDecode(res.body) as Map<String, dynamic>,
      purchaseToken,
    );
  }
}

/// subscriptionsv2 回應 → [StoreSubscription]。純函數（測試用）。
StoreSubscription parsePlaySubscription(
  Map<String, dynamic> j,
  String purchaseToken,
) {
  final items =
      (j['lineItems'] as List? ?? const []).cast<Map<String, dynamic>>();
  if (items.isEmpty) throw StoreException('Play 回應冇 lineItems');
  final item = items.first;
  final status = switch (j['subscriptionState']) {
    'SUBSCRIPTION_STATE_ACTIVE' => SubscriptionStatus.active,
    'SUBSCRIPTION_STATE_IN_GRACE_PERIOD' => SubscriptionStatus.grace,
    'SUBSCRIPTION_STATE_ON_HOLD' ||
    'SUBSCRIPTION_STATE_PAUSED' =>
      SubscriptionStatus.onHold,
    'SUBSCRIPTION_STATE_CANCELED' => SubscriptionStatus.canceled,
    _ => SubscriptionStatus.expired,
  };
  final ids = j['externalAccountIdentifiers'] as Map<String, dynamic>?;
  return StoreSubscription(
    platform: 'google',
    productId: item['productId'] as String,
    // 升級／續訂會出新 token 並指返舊嘅（linkedPurchaseToken）；用最早嗰個做永久 id
    originalTransactionId:
        (j['linkedPurchaseToken'] as String?) ?? purchaseToken,
    purchaseToken: purchaseToken,
    expiresAt: DateTime.parse(item['expiryTime'] as String),
    status: status,
    accountToken: ids?['obfuscatedExternalAccountId'] as String?,
    autoRenew: (item['autoRenewingPlan'] as Map?)?['autoRenewEnabled'] == true,
  );
}

/// App Store Server API。用 App Store Connect 嘅 In-App Purchase key（ES256）
/// 簽 JWT。回應係經 HTTPS 由 Apple 直接返嚟，所以入面嘅 signedTransactionInfo
/// 可以直接解（唔使再驗 x5c 證書鏈）。
class AppStoreServerApiClient implements AppStoreClient {
  AppStoreServerApiClient({
    required this.issuerId,
    required this.keyId,
    required this.privateKeyPem,
    required this.bundleId,
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const _hosts = [
    'api.storekit.itunes.apple.com',
    'api.storekit-sandbox.itunes.apple.com',
  ];
  final String issuerId;
  final String keyId;
  final String privateKeyPem;
  final String bundleId;
  final http.Client _client;

  @override
  bool get configured => true;

  String _jwt() => JWT(
        {'iss': issuerId, 'aud': 'appstoreconnect-v1', 'bid': bundleId},
        header: {'kid': keyId, 'typ': 'JWT'},
      ).sign(
        ECPrivateKey(privateKeyPem),
        algorithm: JWTAlgorithm.ES256,
        expiresIn: storeJwtLifetime,
      );

  /// 先試正式環境，404 再試 sandbox（TestFlight／沙盒測試員）。
  Future<Map<String, dynamic>> _get(String path) async {
    for (final host in _hosts) {
      final res = await _client.get(Uri.https(host, path), headers: {
        'authorization': 'Bearer ${_jwt()}',
      }).timeout(storeApiTimeout);
      if (res.statusCode == 404) continue;
      if (res.statusCode != 200) {
        throw StoreException('App Store ${res.statusCode}');
      }
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw StoreException('App Store 搵唔到', notFound: true);
  }

  @override
  Future<StoreSubscription> fetchTransaction(String transactionId) async {
    final j = await _get('/inApps/v1/transactions/$transactionId');
    return parseAppleTransaction(
      decodeJwsPayload(j['signedTransactionInfo'] as String),
    );
  }

  @override
  Future<StoreSubscription> fetchStatus(String originalTransactionId) async {
    final j = await _get('/inApps/v1/subscriptions/$originalTransactionId');
    for (final group in (j['data'] as List? ?? const [])) {
      for (final t
          in ((group as Map)['lastTransactions'] as List? ?? const [])) {
        final m = t as Map<String, dynamic>;
        return parseAppleTransaction(
          decodeJwsPayload(m['signedTransactionInfo'] as String),
          statusCode: (m['status'] as num?)?.toInt(),
          renewal: m['signedRenewalInfo'] is String
              ? decodeJwsPayload(m['signedRenewalInfo'] as String)
              : null,
        );
      }
    }
    throw StoreException('App Store 冇訂閱狀態', notFound: true);
  }
}

/// 解 JWS 嘅 payload（唔驗簽：只用喺由 Apple API 經 HTTPS 直接返嚟嘅資料，
/// 或者 webhook 入面「攞 id 再去 API 查」嘅情況）。
Map<String, dynamic> decodeJwsPayload(String jws) {
  final parts = jws.split('.');
  if (parts.length != 3) throw StoreException('JWS 格式唔啱');
  return jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
      as Map<String, dynamic>;
}

/// Apple JWSTransactionDecodedPayload → [StoreSubscription]。
/// [statusCode]：App Store Server API 狀態（1 有效、2 過期、3 扣款重試、
/// 4 寬限期、5 撤銷）。
StoreSubscription parseAppleTransaction(
  Map<String, dynamic> t, {
  int? statusCode,
  Map<String, dynamic>? renewal,
}) {
  final expires = DateTime.fromMillisecondsSinceEpoch(
    (t['expiresDate'] as num? ?? 0).toInt(),
    isUtc: true,
  );
  final revoked = t['revocationDate'] != null;
  final status = revoked || statusCode == 5
      ? SubscriptionStatus.revoked
      : switch (statusCode) {
          1 => SubscriptionStatus.active,
          3 => SubscriptionStatus.onHold,
          4 => SubscriptionStatus.grace,
          2 => SubscriptionStatus.expired,
          _ => SubscriptionStatus.active, // 單一交易：靠 expiresAt 判斷
        };
  return StoreSubscription(
    platform: 'apple',
    productId: t['productId'] as String,
    originalTransactionId: '${t['originalTransactionId']}',
    purchaseToken: '${t['transactionId']}',
    expiresAt: expires,
    status: status,
    accountToken: t['appAccountToken'] as String?,
    autoRenew: renewal?['autoRenewStatus'] == 1,
  );
}
