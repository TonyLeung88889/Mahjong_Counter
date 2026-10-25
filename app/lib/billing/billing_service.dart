/// 商店收費（Google Play Billing／StoreKit）。用 interface 包住，測試可以換假嘅。
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:in_app_purchase/in_app_purchase.dart';

import 'billing_models.dart';

class StoreProduct {
  const StoreProduct({required this.id, required this.price, this.title});
  final String id;

  /// 商店格式化好嘅價錢（例如「HK$18.00」）；價錢喺商店後台改。
  final String price;
  final String? title;
}

enum StorePurchaseState { pending, purchased, error, canceled }

class StorePurchase {
  const StorePurchase({
    required this.state,
    this.verifiable,
    this.error,
    this.raw,
  });
  final StorePurchaseState state;
  final VerifiablePurchase? verifiable;
  final String? error;

  /// 原始 plugin 物件（complete 時用）。
  final Object? raw;
}

abstract interface class BillingService {
  /// 商店用唔用到（Play 版／App Store 版先有）。
  Future<bool> available();
  Future<StoreProduct?> product();

  /// [accountToken]：伺服器派嘅帳號識別，綁定訂閱同帳號。
  Future<void> buy(StoreProduct product, {required String accountToken});
  Future<void> restore();
  Stream<StorePurchase> get purchases;

  /// 伺服器驗證完先完成（Android = acknowledge，唔做 3 日後會自動退款）。
  Future<void> complete(StorePurchase purchase);
}

class StoreBillingService implements BillingService {
  StoreBillingService({InAppPurchase? iap})
      : _iap = iap ?? InAppPurchase.instance;
  final InAppPurchase _iap;
  ProductDetails? _details;

  @override
  Future<bool> available() async {
    try {
      return await _iap.isAvailable();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<StoreProduct?> product() async {
    if (!await available()) return null;
    final res = await _iap.queryProductDetails({premiumProductId});
    if (res.productDetails.isEmpty) return null;
    final d = _details = res.productDetails.first;
    return StoreProduct(id: d.id, price: d.price, title: d.title);
  }

  @override
  Future<void> buy(StoreProduct product, {required String accountToken}) async {
    final d = _details;
    if (d == null) throw StateError('未載入產品');
    // in_app_purchase 會將 applicationUserName 傳做
    // Play obfuscatedAccountId／StoreKit appAccountToken（要 UUID 格式）。
    await _iap.buyNonConsumable(
      purchaseParam: PurchaseParam(
        productDetails: d,
        applicationUserName: accountToken,
      ),
    );
  }

  @override
  Future<void> restore() => _iap.restorePurchases();

  @override
  Stream<StorePurchase> get purchases => _iap.purchaseStream
      .expand((list) => list)
      .where((p) => p.productID == premiumProductId)
      .map(_map);

  StorePurchase _map(PurchaseDetails p) => switch (p.status) {
        PurchaseStatus.pending =>
          StorePurchase(state: StorePurchaseState.pending, raw: p),
        PurchaseStatus.purchased || PurchaseStatus.restored => StorePurchase(
            state: StorePurchaseState.purchased,
            verifiable: Platform.isIOS || Platform.isMacOS
                ? VerifiablePurchase.apple(p.purchaseID ?? '')
                : VerifiablePurchase.google(
                    p.verificationData.serverVerificationData,
                  ),
            raw: p,
          ),
        PurchaseStatus.canceled =>
          StorePurchase(state: StorePurchaseState.canceled, raw: p),
        PurchaseStatus.error => StorePurchase(
            state: StorePurchaseState.error,
            error: p.error?.message,
            raw: p,
          ),
      };

  @override
  Future<void> complete(StorePurchase purchase) async {
    final raw = purchase.raw;
    if (raw is PurchaseDetails && raw.pendingCompletePurchase) {
      await _iap.completePurchase(raw);
    }
  }
}
