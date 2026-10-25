import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../billing/entitlement_service.dart';
import '../billing/purchase_flow.dart';
import '../config/app_config.dart';
import '../net/api_client.dart';
import '../theme.dart';
import '../widgets/busy_button.dart';
import '../widgets/format.dart';
import '../widgets/ui.dart';
import 'login_screen.dart';

/// Premium 包括嘅網上功能（同伺服器 `online()` 把關嘅 API 一一對應）。
/// 免費版：本機記分、流水、找數、統計全部照用。
const premiumBenefits = [
  (Icons.cloud_sync_outlined, '同朋友線上同步牌局'),
  (Icons.visibility_outlined, '朋友部機即時睇分數'),
  (Icons.devices_outlined, '多機備份同步'),
  (Icons.people_outline, '好友、搜尋同「你可能認識」'),
  (Icons.query_stats, '朋友輸贏統計同對賽紀錄'),
  (Icons.account_circle_outlined, '頭像同步'),
];

/// 開 Premium 頁。返回 true = 而家有 Premium（例如啱啱買咗、伺服器確認咗）。
Future<bool> openPaywall(BuildContext context, ApiClient api) async {
  final ok = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => PaywallScreen(api: api)),
  );
  if (!context.mounted) return false;
  return ok == true || PremiumScope.unlocked(context);
}

/// 俾畫面攞到購買流程（Play／App Store 版先有）。
class PurchaseScope extends InheritedNotifier<PurchaseFlow> {
  const PurchaseScope({
    super.key,
    required PurchaseFlow flow,
    required super.child,
  }) : super(notifier: flow);

  static PurchaseFlow? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PurchaseScope>()?.notifier;
}

/// 伺服器用 9999 年代表「永久」（管理員手動俾）。
const permanentPremiumYear = 9000;

class PaywallScreen extends StatefulWidget {
  const PaywallScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<PaywallScreen> {
  bool _loaded = false;
  bool? _wasPremium;
  bool _closing = false;
  bool _buying = false;

  /// 喺呢頁開始買：伺服器確認咗就自動返回（繼續撳嗰樣功能）；取消就靜靜雞返回。
  Future<void> _subscribe(PurchaseFlow flow) async {
    _buying = true;
    await flow.subscribe();
  }

  void _watch(EntitlementService? ent, PurchaseFlow? flow) {
    if (_closing) return;
    final premium = ent?.isPremium ?? false;
    _wasPremium ??= premium;
    bool? result;
    if (premium && _wasPremium == false) result = true;
    if (_buying && flow?.outcome == PurchaseOutcome.canceled) result = false;
    if (result == null) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop(result);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final flow = PurchaseScope.maybeOf(context);
    // 唔可以喺 build 期間 notify：下一個 microtask 先載入
    if (flow != null && flow.product == null && !flow.loading) {
      Future.microtask(flow.loadProduct);
    }
  }

  Future<void> _login() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => LoginScreen(
          api: widget.api,
          onDone: () => Navigator.pop(ctx),
        ),
      ),
    );
    if (!mounted) return;
    await PremiumScope.maybeOf(context)?.refresh();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ent = PremiumScope.maybeOf(context);
    final flow = PurchaseScope.maybeOf(context);
    final premium = ent?.isPremium ?? false;
    final loggedIn = widget.api.me != null;
    final product = flow?.product;
    // 管理員俾嘅永久 Premium（9999 年）唔顯示續期日
    final rawExpires = ent?.status?.expiresAt;
    final expires =
        rawExpires == null || rawExpires.year >= permanentPremiumYear
            ? null
            : rawExpires;
    _watch(ent, flow);
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('Premium')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          PaperCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (icon, text) in premiumBenefits)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(icon, color: AppColors.felt),
                        const SizedBox(width: 12),
                        Expanded(child: Text(text)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (premium)
            PaperCard(
              child: Row(
                children: [
                  const Icon(Icons.verified, color: AppColors.gain),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      ent?.freeForAll ?? false
                          ? '免費開放中'
                          : expires == null
                              ? '已訂閱'
                              : '已訂閱 · 續期 ${fmtDate(expires)}',
                      key: const Key('premium-status'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            if (!kIsWeb)
              Center(
                child: Text(
                  '${product?.price ?? '—'} / 月',
                  key: const Key('paywall-price'),
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (!loggedIn)
              BusyButton(
                key: const Key('paywall-login'),
                style: _bigButton,
                onPressed: widget.api.hasServer ? _login : null,
                label: const Text('登入後訂閱'),
              )
            else if (!kIsWeb)
              BusyButton(
                key: const Key('paywall-subscribe'),
                style: _bigButton,
                busy: flow?.busy ?? false,
                onPressed: flow == null || product == null
                    ? null
                    : () => _subscribe(flow),
                icon: flow?.busy ?? false
                    ? const SizedBox.square(
                        key: busySpinnerKey,
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.workspace_premium),
                label: Text(
                  product == null ? '訂閱' : '訂閱 ${product.price} / 月',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (flow == null)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  kIsWeb ? webSubscribeText : '要用 Google Play／App Store 版先可以訂閱',
                  key: Key('paywall-no-store'),
                  textAlign: TextAlign.center,
                ),
              ),
            if (kIsWeb && loggedIn)
              BusyButton(
                key: const Key('paywall-refresh'),
                kind: BusyKind.tonal,
                icon: const Icon(Icons.refresh),
                label: const Text('重新檢查 Premium'),
                onPressed: () async {
                  await ent?.refresh();
                  if (mounted) setState(() {});
                },
              ),
          ],
          if (flow?.error case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                e,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.lacquer),
              ),
            ),
          if (!kIsWeb)
            BusyButton(
              key: const Key('paywall-restore'),
              kind: BusyKind.text,
              busy: flow?.busy ?? false,
              onPressed: flow == null || !loggedIn ? null : flow.restore,
              label: const Text('恢復購買'),
            ),
          const SizedBox(height: 8),
          // App Store 規定：自動續訂說明 + 條款／私隱連結
          if (!kIsWeb)
            const Text(
              '每月自動續訂，可隨時喺 Google Play／App Store 取消。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
            ),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              TextButton(
                onPressed: () => launchUrl(Uri.parse(termsUrl)),
                child: const Text('使用條款'),
              ),
              TextButton(
                onPressed: () => launchUrl(Uri.parse(privacyUrl)),
                child: const Text('私隱政策'),
              ),
            ],
          ),
          if (kDebugMode && ent != null)
            SwitchListTile(
              key: const Key('debug-premium'),
              contentPadding: EdgeInsets.zero,
              title: const Text('測試：當 Premium（debug）'),
              value: ent.debugPremium,
              onChanged: (v) => ent.debugPremium = v,
            ),
        ],
      ),
    );
  }
}

final _bigButton = FilledButton.styleFrom(
  minimumSize: const Size.fromHeight(52),
  textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
);

/// 網頁版冇商店收費：去 Android App 訂閱，同一個帳號網頁版自動解鎖。
const webSubscribeText =
    '網頁版唔可以喺度訂閱。Premium 跟帳號：喺 Android App 用同一個帳號訂閱，或者搵管理員開通，之後撳「重新檢查 Premium」就解鎖。';
