import 'dart:async';

import 'package:flutter/widgets.dart';

import '../billing/entitlement_service.dart';
import '../data/game_repository.dart';
import '../net/api_client.dart';
import 'sync_service.dart';

enum SyncState {
  /// 本機模式／未登入：唔同步，唔顯示。
  disabled,
  idle,
  syncing,

  /// 連唔到伺服器，會自動再試。
  offline,
}

/// 背景自動同步（好似 Word 自動儲存）：記分永遠即刻寫本機，
/// 之後自動推上伺服器，唔使手動。
///
/// 幾時推：每次有改動（記鋪／改鋪／刪鋪、換人、槓／追豬、開枱／找數、
/// 改個人資料／頭像／圈子名）之後延遲 [debounce]；開 App（第一格畫面之後）；
/// 返回前景；App 轉去背景前即刻推；失敗後按退避時間自動再試
/// （網絡返嚟之後最遲一個退避週期就會上傳）。手動「同步」只係後備。
/// 上傳用 `PUT /sessions/<id>`（按 id 覆蓋），重試唔會重複。
class SyncController extends ChangeNotifier with WidgetsBindingObserver {
  SyncController(
    this.repo,
    this.api, {
    this.attemptTimeout = const Duration(seconds: 20),
    this.healthyRecheck = const Duration(minutes: 10),
    this.debounce = const Duration(milliseconds: 1500),
    this.entitlements,
  }) {
    entitlements?.addListener(_onEntitlement);
  }

  /// Premium 權益（null = 唔使訂閱，例如自架免費伺服器／測試）。
  final EntitlementService? entitlements;
  bool _wasAllowed = false;

  void _onEntitlement() {
    final now = enabled;
    // 再訂閱／恢復：即刻推返離線期間嘅改動
    if (now && !_wasAllowed) kick();
    if (!now && state != SyncState.disabled) {
      state = SyncState.disabled;
      _notify();
    }
    _wasAllowed = now;
  }

  final GameRepository repo;
  final ApiClient api;
  final Duration attemptTimeout;

  /// 上傳成功但仲有上唔到嘅（例如對方未加好友 403）：隔耐啲先再試。
  final Duration healthyRecheck;

  /// 改動之後等幾耐先推（連續記幾鋪就一次過推）。
  final Duration debounce;
  Timer? _debounceTimer;
  StreamSubscription<void>? _changesSub;

  SyncState state = SyncState.disabled;

  /// 最近一次 `/health` 有冇回應（false = 伺服器斷咗，行本機）。
  /// 只喺 [enabled] 時有意義；網上功能（例如進行中牌局）跟呢個收埋。
  bool serverReachable = false;

  /// 網上功能而家用唔用得：登入 + Premium + 伺服器連到。
  bool get online => enabled && serverReachable && state != SyncState.offline;

  int pending = 0;
  int failures = 0;
  DateTime? lastSyncedAt;
  Timer? _retry;
  bool _running = false;
  bool _again = false;
  bool _observing = false;
  bool _disposed = false;

  /// 退避：30 秒、1 分、2 分、4 分，最多 5 分鐘。
  static Duration retryDelay(int failures) {
    final secs = 30 * (1 << (failures - 1).clamp(0, 4));
    return Duration(seconds: secs.clamp(30, 300));
  }

  /// 網上同步：有伺服器 + 登入 + 已驗證電郵 + Premium。
  bool get enabled => api.onlineAccount && (entitlements?.isPremium ?? true);

  /// 上唔到嘅進行中牌局：牌局 id → 喺另一場嘅帳號 id（顯示「牌局中」）。
  Map<String, Set<String>> liveConflicts = const {};
  Set<String> remotelyDeleted = const {};

  /// 呢場有邊啲帳號因為喺另一場而上唔到。
  Set<String> busyAccountsIn(String sessionId) =>
      liveConflicts[sessionId] ?? const {};

  /// 開始：聽前景／背景，排第一次同步（唔會阻住畫面）。
  void start() {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _changesSub ??= repo.changes.listen((_) => _onLocalChange());
    kick();
  }

  void _onLocalChange() {
    if (_disposed) return;
    _refreshCount();
    if (!enabled) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounce, () {
      _debounceTimer = null;
      kick();
    });
  }

  /// 本機一改即刻更新「未同步 N」（唔使等上傳）。
  Future<void> _refreshCount() async {
    final n = await _safeCount();
    if (n != pending) {
      pending = n;
      _notify();
    }
  }

  /// 仲有改動未推（或者等緊延遲推）。
  bool get hasUnpushed => pending > 0 || _debounceTimer != null;

  /// 即刻推，唔等延遲（例如 App 去背景）。
  Future<void> flush() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    return kick();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        kick();
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        // 轉去背景前盡量推埋未推嘅（系統畀幾多時間就幾多）。
        if (hasUnpushed) flush();
      case AppLifecycleState.detached:
        break;
    }
  }

  /// 手動「同步」：同一個 frame 就顯示「同步中…」，唔使等網絡。
  Future<void> syncNow() {
    if (!_disposed && enabled && state != SyncState.syncing) {
      state = SyncState.syncing;
      _notify();
    }
    return kick();
  }

  /// 試同步一次（同一時間只會有一個；做緊就排多一次）。
  Future<void> kick() async {
    if (_disposed) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    _retry?.cancel();
    try {
      do {
        _again = false;
        await _attempt();
      } while (_again && !_disposed);
    } finally {
      _running = false;
    }
  }

  Future<void> _attempt() async {
    pending = await _safeCount();
    _wasAllowed = enabled;
    if (!enabled) {
      state = SyncState.disabled;
      _notify();
      return;
    }
    // 伺服器斷咗就自動轉本機（記分照記），退避再試，返嚟自動轉返。
    serverReachable = await api.health();
    if (!serverReachable) {
      failures += 1;
      state = SyncState.offline;
      pending = await _safeCount();
      _schedule(retryDelay(failures));
      _notify();
      return;
    }
    state = SyncState.syncing;
    _notify();
    SyncOutcome outcome;
    try {
      outcome =
          await SyncService(repo, api).syncDetailed().timeout(attemptTimeout);
    } catch (_) {
      outcome = const SyncOutcome(uploaded: 0, offline: true);
    }
    pending = await _safeCount();
    liveConflicts = outcome.liveConflicts;
    if (outcome.remotelyDeleted.isNotEmpty) {
      remotelyDeleted = {...remotelyDeleted, ...outcome.remotelyDeleted};
    }
    if (outcome.emailUnverified) {
      // 伺服器話未驗證：更新帳號狀態，停同步（本機照記）
      state = SyncState.disabled;
      try {
        await api.fetchMe();
      } catch (_) {}
      _notify();
      return;
    }
    if (outcome.premiumRequired) {
      state = SyncState.disabled;
      _notify();
      await entitlements?.lapse();
      return;
    }
    if (outcome.skipped) {
      state = SyncState.disabled;
    } else if (outcome.offline) {
      serverReachable = false;
      failures += 1;
      state = SyncState.offline;
      _schedule(retryDelay(failures));
    } else {
      failures = 0;
      lastSyncedAt = DateTime.now();
      state = SyncState.idle;
      // 拉返其他機／雲端舊局，主頁先有嘢睇
      try {
        await SyncService(repo, api).hydrateLocalSessions();
      } catch (_) {}
      if (pending > 0) _schedule(healthyRecheck);
    }
    _notify();
  }

  Future<int> _safeCount() async {
    try {
      return await repo.pendingSyncCount();
    } catch (_) {
      return pending;
    }
  }

  void _schedule(Duration d) {
    _retry?.cancel();
    if (_disposed) return;
    _retry = Timer(d, kick);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    entitlements?.removeListener(_onEntitlement);
    _retry?.cancel();
    _debounceTimer?.cancel();
    _changesSub?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// 俾深層畫面（例如找數）攞到同步器。
class SyncScope extends InheritedNotifier<SyncController> {
  const SyncScope({
    super.key,
    required SyncController controller,
    required super.child,
  }) : super(notifier: controller);

  static SyncController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SyncScope>()?.notifier;

  /// 唔訂閱變化（initState／callback 入面用）。
  static SyncController? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SyncScope>()?.notifier;
}
