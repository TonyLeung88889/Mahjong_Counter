/// 訂閱相關資料（App 同伺服器之間）。
library;

/// 收費產品 id（Play Console 同 App Store Connect 都用呢個）。
const premiumProductId = 'premium_monthly';

/// 伺服器講嘅訂閱狀態。
class BillingStatus {
  const BillingStatus({
    required this.premium,
    this.expiresAt,
    this.accountToken,
    this.platform,
    this.graceDays = 3,
    this.required = true,
  });

  factory BillingStatus.fromJson(Map<String, dynamic> j) {
    final e = j['entitlement'] as Map<String, dynamic>?;
    return BillingStatus(
      premium: j['premium'] == true,
      accountToken: j['accountToken'] as String?,
      expiresAt: e?['expiresAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (e!['expiresAt'] as num).toInt())
          : null,
      platform: e?['platform'] as String?,
      graceDays: (j['graceDays'] as num?)?.toInt() ?? 3,
      required: j['required'] != false,
    );
  }

  final bool premium;

  /// null = 伺服器測試帳號／自架免費伺服器（冇到期日）。
  final DateTime? expiresAt;

  /// 買嗰陣傳俾商店（Play obfuscatedAccountId／Apple appAccountToken）。
  final String? accountToken;
  final String? platform;
  final int graceDays;

  /// false = 伺服器設定咗唔收費（REQUIRE_PREMIUM=false），全部人開放。
  final bool required;

  Map<String, dynamic> toJson() => {
        'premium': premium,
        'accountToken': accountToken,
        'graceDays': graceDays,
        'required': required,
        if (expiresAt != null)
          'entitlement': {
            'expiresAt': expiresAt!.millisecondsSinceEpoch,
            'platform': platform,
          },
      };
}

/// 交俾伺服器驗證嘅購買。
class VerifiablePurchase {
  const VerifiablePurchase.google(String purchaseToken)
      : platform = 'google',
        id = purchaseToken;
  const VerifiablePurchase.apple(String transactionId)
      : platform = 'apple',
        id = transactionId;

  final String platform;
  final String id;

  Map<String, dynamic> toJson() => platform == 'google'
      ? {'platform': 'google', 'purchaseToken': id}
      : {'platform': 'apple', 'transactionId': id};
}
