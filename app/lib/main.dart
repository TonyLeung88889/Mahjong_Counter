import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'billing/billing_service.dart';
import 'billing/entitlement_service.dart';
import 'billing/purchase_flow.dart';
import 'data/app_database.dart';
import 'data/game_repository.dart';
import 'net/api_client.dart';
import 'push/push_router.dart';
import 'push/push_scope.dart';
import 'push/push_service.dart';
import 'screens/home_screen.dart';
import 'screens/paywall_screen.dart';
import 'screens/web_gate.dart';
import 'state/game_controller.dart';
import 'sync/sync_controller.dart';
import 'theme.dart';

/// 開機：即刻 runApp（唔會卡喺 splash），慢嘅嘢喺 App 入面做，
/// 每步有時限；出錯就顯示錯誤畫面，唔會一片空白。
void main() {
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      StartupErrors.report(details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      StartupErrors.report(error, stack);
      return true;
    };
    runApp(const AppRoot());
  }, StartupErrors.report);
}

/// 開機期間嘅未處理錯誤：未入到主頁就轉去錯誤畫面；入咗主頁之後只記低。
class StartupErrors {
  static final latest = ValueNotifier<(Object, StackTrace?)?>(null);

  static void report(Object error, StackTrace? stack) {
    debugPrint('未處理錯誤：$error\n$stack');
    latest.value = (error, stack);
  }
}

class AppRoot extends StatefulWidget {
  const AppRoot({
    super.key,
    this.openDb,
    this.makeApi,
    this.makeBilling = defaultBilling,
    this.dbTimeout = const Duration(seconds: 12),
    this.apiLoadTimeout = const Duration(seconds: 5),
    this.onlineTimeout = const Duration(seconds: 15),
    this.requireLogin = kIsWeb,
  });

  /// true（網頁版）= 未登入兼驗證電郵之前乜都唔顯示，只有登入閘。
  final bool requireLogin;

  /// 測試可以換走（例如用記憶體資料庫）。
  final Future<AppDatabase> Function()? openDb;
  final ApiClient Function()? makeApi;

  /// 商店收費（只有 Android／iOS；測試／網頁 = null）。
  final BillingService? Function() makeBilling;

  static BillingService? defaultBilling() =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS)
          ? StoreBillingService()
          : null;
  final Duration dbTimeout;
  final Duration apiLoadTimeout;
  final Duration onlineTimeout;

  @override
  State<AppRoot> createState() => AppRootState();
}

class AppRootState extends State<AppRoot> {
  GameRepository? repo;
  ApiClient? api;
  SyncController? sync;
  EntitlementService? entitlements;
  PurchaseFlow? purchases;
  PushService? push;
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  (Object, StackTrace?)? error;

  @override
  void initState() {
    super.initState();
    StartupErrors.latest.addListener(_onError);
    unawaited(NewYearSkin.load());
    _init();
  }

  @override
  void dispose() {
    StartupErrors.latest.removeListener(_onError);
    sync?.dispose();
    purchases?.dispose();
    entitlements?.dispose();
    push?.dispose();
    super.dispose();
  }

  void _onError() {
    final e = StartupErrors.latest.value;
    if (e == null || !mounted) return;
    // 主頁出咗就唔好成個 App 換做錯誤畫面
    if (repo == null) setState(() => error = e);
  }

  Future<void> _init() async {
    setState(() => error = null);
    final GameRepository r;
    try {
      final db =
          await (widget.openDb ?? AppDatabase.open)().timeout(widget.dbTimeout);
      r = GameRepository(db);
    } catch (e, s) {
      if (mounted) setState(() => error = (e, s));
      return;
    }
    final a = (widget.makeApi ?? ApiClient.new)();
    try {
      // 只讀本機（設定、token、上次個人資料），唔連網
      await a.load(online: false).timeout(widget.apiLoadTimeout);
    } catch (_) {
      // 加密存放／設定讀唔到：今次當本機模式照用
    }
    final ent = EntitlementService(a);
    try {
      // 上次嘅 Premium 狀態（本機快取，唔連網）
      await ent.load().timeout(widget.apiLoadTimeout);
    } catch (_) {}
    if (!mounted) return;
    final sc = SyncController(r, a, entitlements: ent);
    // G-P1-04：token 註冊／深鏈（唔阻塞開機；未登入唔會註冊）
    final push = PushService(
      a,
      onOpen: (route) {
        final ctx = navigatorKey.currentContext;
        if (ctx == null) return;
        openPushRoute(ctx, route: route, api: a, repo: r);
      },
    );
    // 登入／換帳號（例如網頁版登入頁）：即刻再問 Premium，再開同步／即時牌局。
    a.authChanges.addListener(() {
      if (a.me == null) return;
      ent.refresh().then((_) => sc.kick()).ignore();
    });
    PurchaseFlow? flow;
    try {
      final billing = widget.makeBilling();
      if (billing != null) {
        // 一開就聽：商店會補送未完成嘅交易（例如上次驗證失敗）
        flow = PurchaseFlow(billing: billing, api: a, entitlements: ent);
      }
    } catch (_) {}
    setState(() {
      repo = r;
      api = a;
      sync = sc;
      entitlements = ent;
      purchases = flow;
      this.push = push;
    });
    a.pendingPushToken = push.tokens.read;
    // 第一格畫面之後先連網：確認登入、Premium、同步、推播 token。完全唔阻住記分。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_online(a, sc, ent));
      unawaited(push.start());
    });
  }

  Future<void> _online(
    ApiClient a,
    SyncController sc,
    EntitlementService ent,
  ) async {
    try {
      await a.restoreOnline().timeout(widget.onlineTimeout);
      await ent.refresh().timeout(widget.onlineTimeout);
    } catch (_) {}
    if (mounted) {
      sc.start();
      ent.startRevalidation();
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = repo, a = api, sc = sync;
    if (r != null && a != null && sc != null) {
      final app = MahjongApp(
        repo: r,
        api: a,
        sync: sc,
        entitlements: entitlements,
        purchases: purchases,
        push: push,
        navigatorKey: navigatorKey,
      );
      // 網頁版一定要登入（冇離線／訪客模式）；手機 App 照舊唔使登入都記得分
      return widget.requireLogin
          ? WebAuthGate(api: a, repo: r, child: app)
          : app;
    }
    return MaterialApp(
      title: '麻雀發燒友',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'HK'),
      supportedLocales: const [
        Locale('zh', 'HK'),
        Locale('zh', 'TW'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('en'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(),
      home: error == null
          ? const _Loading()
          : StartupErrorScreen(error: error!, onRetry: _init),
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Scaffold(
        backgroundColor: AppColors.paper,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '麻雀發燒友',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 16),
              CircularProgressIndicator(),
            ],
          ),
        ),
      );
}

class StartupErrorScreen extends StatelessWidget {
  const StartupErrorScreen({
    super.key,
    required this.error,
    required this.onRetry,
  });
  final (Object, StackTrace?) error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (e, s) = error;
    final detail = '$e\n${s ?? ''}';
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('開唔到 App')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            '開機時出錯，牌局資料仍然喺手機入面。',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('再試'),
          ),
          const SizedBox(height: 16),
          SelectableText(
            detail.length > 4000 ? detail.substring(0, 4000) : detail,
            style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
          ),
        ],
      ),
    );
  }
}

class MahjongApp extends StatelessWidget {
  const MahjongApp({
    super.key,
    required this.repo,
    required this.api,
    this.sync,
    this.entitlements,
    this.purchases,
    this.push,
    this.navigatorKey,
  });

  final GameRepository repo;
  final ApiClient api;
  final SyncController? sync;
  final EntitlementService? entitlements;
  final PurchaseFlow? purchases;
  final PushService? push;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: '麻雀發燒友',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'HK'),
      supportedLocales: const [
        Locale('zh', 'HK'),
        Locale('zh', 'TW'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('en'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(),
      scrollBehavior: const _AppScrollBehavior(),
      navigatorKey: navigatorKey,
      home: PushEntry(
        push: push,
        repo: repo,
        api: api,
        child: HomeScreen(repo: repo, api: api),
      ),
    );
    Widget root = app;
    if (push case final ps?) root = PushScope(service: ps, child: root);
    if (sync case final sc?) root = SyncScope(controller: sc, child: root);
    if (purchases case final p?) root = PurchaseScope(flow: p, child: root);
    if (entitlements case final e?) {
      root = PremiumScope(service: e, child: root);
    }
    return root;
  }
}

class GameScope extends InheritedNotifier<GameController> {
  const GameScope({
    super.key,
    required GameController controller,
    required super.child,
  }) : super(notifier: controller);

  static GameController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<GameScope>();
    assert(scope != null, 'GameScope not found');
    return scope!.notifier!;
  }
}

/// 冷啟動／resume tap：MahjongApp 起好先食 pending deep link。
class PushEntry extends StatefulWidget {
  const PushEntry({
    super.key,
    required this.child,
    required this.repo,
    required this.api,
    this.push,
  });
  final Widget child;
  final GameRepository repo;
  final ApiClient api;
  final PushService? push;

  @override
  State<PushEntry> createState() => _PushEntryState();
}

class _PushEntryState extends State<PushEntry> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final push = widget.push;
      if (push == null || !mounted) return;
      final e = push.consumePendingOpen();
      if (e != null) {
        openPushRoute(
          context,
          route: e.route,
          api: widget.api,
          repo: widget.repo,
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.push?.syncOptOutFromSystem();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        ...super.dragDevices,
        PointerDeviceKind.mouse,
      };
}
