/// Premium 權益：本機快取（有到期日）+ 定時同伺服器再確認。
///
/// 伺服器先係真相：每個 Premium API 都喺伺服器查權益，冇就回 402。
/// 呢度嘅快取只係決定 UI 顯示鎖定定開放（改咗本機快取都用唔到網上功能），
/// 同埋過期時轉返本機模式（本機資料一律保留）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../net/api_client.dart';

class EntitlementService extends ChangeNotifier {
  EntitlementService(this.api, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final ApiClient api;
  final DateTime Function() _clock;

  static const cacheKey = 'premium_cache';

  /// 快取幾耐冇再問伺服器就重新確認（返到前景／定時）。
  static const revalidateAfter = Duration(minutes: 15);

  /// 快取太舊（例如長時間離線）就唔再當 Premium，等伺服器確認。
  static const cacheMaxAge = Duration(days: 3);

  /// 問伺服器嘅時限（唔阻住畫面）。
  static const checkTimeout = Duration(seconds: 5);

  BillingStatus? _status;
  String? _statusUser;
  DateTime? _checkedAt;
  bool _debugPremium = false;

  BillingStatus? get status => _statusUser == api.me?.id ? _status : null;

  /// 只喺 debug build 有效（release 一律 false，編譯時會剷走）。
  bool get debugPremium => kDebugMode && _debugPremium;
  set debugPremium(bool v) {
    if (!kDebugMode) return;
    _debugPremium = v;
    notifyListeners();
  }

  /// 有冇 Premium（到期 + 寬限期內都算）。
  bool get isPremium {
    if (debugPremium) return true;
    final s = status;
    if (s == null || !s.premium) return false;
    final checked = _checkedAt;
    if (checked == null || _clock().difference(checked) > cacheMaxAge) {
      return false;
    }
    final exp = s.expiresAt;
    if (exp == null) return true;
    return _clock().isBefore(exp.add(Duration(days: s.graceDays)));
  }

  /// 伺服器設定咗全部人免費（REQUIRE_PREMIUM=false）。
  bool get freeForAll => isPremium && status?.required == false;

  /// 網上功能（好友、同步、即時睇牌）開唔開。
  bool get onlineAllowed => api.onlineAccount && isPremium;

  /// 帳號狀態變咗（例如驗證咗電郵）：通知同步同網上功能重新判斷。
  void accountChanged() => notifyListeners();

  bool get needsRevalidate =>
      _checkedAt == null || _clock().difference(_checkedAt!) >= revalidateAfter;

  /// 讀本機快取（開機用，唔連網）。
  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(cacheKey);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _statusUser = j['user'] as String?;
      _status = BillingStatus.fromJson(j['status'] as Map<String, dynamic>);
      _checkedAt = DateTime.fromMillisecondsSinceEpoch(
        (j['checkedAt'] as num).toInt(),
      );
      notifyListeners();
    } catch (_) {
      // 快取壞咗：當未訂閱，等伺服器確認
    }
  }

  /// 用伺服器結果更新（/me 帶返嚟、verify 之後、定時再確認）。
  Future<void> apply(BillingStatus s) async {
    final user = api.me?.id;
    if (user == null) return;
    _status = s;
    _statusUser = user;
    _checkedAt = _clock();
    await _save();
    notifyListeners();
  }

  Timer? _timer;
  _Lifecycle? _lifecycle;

  /// 開始定時再確認（前景每 [revalidateAfter]，返到前景亦會問）。
  void startRevalidation() {
    if (_lifecycle != null) return;
    _lifecycle = _Lifecycle(() {
      if (needsRevalidate) refresh();
    });
    WidgetsBinding.instance.addObserver(_lifecycle!);
    _timer = Timer.periodic(revalidateAfter, (_) => refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_lifecycle != null) WidgetsBinding.instance.removeObserver(_lifecycle!);
    super.dispose();
  }

  /// 同伺服器確認；離線就用返快取。
  Future<void> refresh() async {
    if (!api.hasServer || api.me == null) return;
    final fromMe = api.lastBilling;
    if (fromMe != null) {
      api.lastBilling = null;
      await apply(fromMe);
      return;
    }
    try {
      await apply(await api.billingStatus().timeout(checkTimeout));
    } on ApiException catch (e) {
      if (!e.isOffline && e.statusCode != 401) await lapse();
    } catch (_) {}
  }

  /// 伺服器回 402：過期／未訂閱 → 轉返本機（資料照留喺手機）。
  Future<void> lapse() async {
    final s = status;
    await apply(BillingStatus(
      premium: false,
      accountToken: s?.accountToken,
      graceDays: s?.graceDays ?? 3,
    ));
  }

  /// 登出／切換帳號時清走本機快取，避免殘留舊帳號嘅訂閱狀態。
  Future<void> clear() async {
    _status = null;
    _statusUser = null;
    _checkedAt = null;
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(cacheKey);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        cacheKey,
        jsonEncode({
          'user': _statusUser,
          'status': _status?.toJson(),
          'checkedAt': _checkedAt?.millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }
}

/// 俾畫面攞到權益。冇 scope（例如單獨測試某個畫面）就當開放：
/// 真正把關喺伺服器（402）。
class PremiumScope extends InheritedNotifier<EntitlementService> {
  const PremiumScope({
    super.key,
    required EntitlementService service,
    required super.child,
  }) : super(notifier: service);

  static EntitlementService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PremiumScope>()?.notifier;

  /// 網上功能開唔開（冇 scope = 開）。
  static bool unlocked(BuildContext context) =>
      maybeOf(context)?.isPremium ?? true;
}

class _Lifecycle with WidgetsBindingObserver {
  _Lifecycle(this.onResume);
  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}
