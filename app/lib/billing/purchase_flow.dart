/// 訂閱流程：商店買 → 伺服器驗證 → 更新權益 → 完成交易。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../net/api_client.dart';
import 'billing_service.dart';
import 'entitlement_service.dart';

/// 最近一次購買嘅結果（Premium 頁用嚟自動返回）。
enum PurchaseOutcome { verified, canceled, failed }

class PurchaseFlow extends ChangeNotifier {
  PurchaseFlow({
    required this.billing,
    required this.api,
    required this.entitlements,
  }) {
    _sub = billing.purchases.listen(_onPurchase, onError: (_) {});
  }

  final BillingService billing;
  final ApiClient api;
  final EntitlementService entitlements;
  StreamSubscription<StorePurchase>? _sub;

  StoreProduct? product;
  bool loading = false;
  bool busy = false;
  String? error;
  PurchaseOutcome? outcome;
  bool _disposed = false;

  Future<void> loadProduct() async {
    loading = true;
    _notify();
    try {
      product = await billing.product();
    } catch (_) {
      product = null;
    }
    loading = false;
    _notify();
  }

  /// 要登入先買得（訂閱綁帳號）。
  Future<void> subscribe() async {
    final p = product;
    if (p == null || api.me == null) return;
    _start();
    try {
      var token = entitlements.status?.accountToken;
      token ??= (await api.billingStatus()).accountToken;
      await billing.buy(p, accountToken: token!);
    } on ApiException catch (e) {
      _fail(e.isOffline ? '連唔到伺服器' : e.message);
    } catch (_) {
      _fail('開唔到商店');
    }
  }

  Future<void> restore() async {
    if (api.me == null) return;
    _start();
    try {
      await billing.restore();
      // 冇購買可以恢復嘅話商店唔會回應：問一次伺服器（可能喺第二部機買咗）
      await entitlements.refresh();
    } catch (_) {
      _fail('恢復唔到');
      return;
    }
    busy = false;
    _notify();
  }

  Future<void> _onPurchase(StorePurchase p) async {
    switch (p.state) {
      case StorePurchaseState.pending:
        busy = true;
      case StorePurchaseState.canceled:
        busy = false;
        outcome = PurchaseOutcome.canceled;
      case StorePurchaseState.error:
        _fail(p.error ?? '購買失敗');
        return;
      case StorePurchaseState.purchased:
        await _verify(p);
        return;
    }
    _notify();
  }

  Future<void> _verify(StorePurchase p) async {
    final v = p.verifiable;
    if (v == null || v.id.isEmpty) return _fail('購買資料唔齊');
    try {
      await entitlements.apply(await api.verifyPurchase(v));
      // 伺服器確認咗先完成交易；失敗就唔完成，下次開 App 商店會再送
      await billing.complete(p);
      busy = false;
      error = null;
      outcome = PurchaseOutcome.verified;
      _notify();
    } on ApiException catch (e) {
      _fail(e.isOffline ? '連唔到伺服器，稍後再試「恢復購買」' : e.message);
    }
  }

  void _start() {
    busy = true;
    error = null;
    outcome = null;
    _notify();
  }

  void _fail(String message) {
    busy = false;
    error = message;
    outcome = PurchaseOutcome.failed;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    super.dispose();
  }
}
