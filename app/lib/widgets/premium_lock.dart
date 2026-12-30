import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../billing/entitlement_service.dart';
import '../net/api_client.dart';
import '../screens/email_screens.dart';
import '../screens/paywall_screen.dart';
import '../sync/sync_controller.dart';
import '../theme.dart';

/// 開網上功能：未驗證電郵就先驗證；有 Premium 就開 [builder]；
/// 冇就即刻開 Premium 頁，買完（伺服器確認）自動繼續開 [builder]，取消就算。
/// 呢度只係 UI：真正把關係伺服器每個 API 嘅 402。
Future<void> openOnlineFeature(
  BuildContext context, {
  required ApiClient api,
  required WidgetBuilder builder,
}) async {
  if (!await ensureOnlineFeature(context, api)) return;
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: builder));
}

/// 做網上動作之前：驗證電郵 + Premium（冇就開 Premium 頁）。true = 可以繼續。
Future<bool> ensureOnlineFeature(BuildContext context, ApiClient api) async {
  if (api.needsEmailVerification) {
    final ok = await ensureVerifiedEmail(context, api);
    if (!ok || !context.mounted) return false;
    PremiumScope.maybeOf(context)?.accountChanged();
    SyncScope.read(context)?.kick();
  }
  if (!context.mounted) return false;
  if (PremiumScope.unlocked(context)) return true;
  final ok = await openPaywall(context, api);
  if (ok && context.mounted) SyncScope.read(context)?.kick();
  return ok;
}

/// 免費用戶見到嘅「解鎖 Premium」（有 Premium／冇伺服器就唔顯示）。
class UnlockPremiumButton extends StatelessWidget {
  const UnlockPremiumButton({super.key, required this.api});
  final ApiClient api;

  @override
  Widget build(BuildContext context) {
    final ent = PremiumScope.maybeOf(context);
    if (ent == null || ent.isPremium || !api.hasServer) {
      return const SizedBox.shrink();
    }
    return ActionChip(
      key: const Key('unlock-premium'),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      avatar: const Icon(Icons.lock_open, size: 16, color: AppColors.lacquer),
      label: const Text(
        unlockPremiumLabel,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13),
      ),
      onPressed: () {
        HapticFeedback.lightImpact();
        openPaywall(context, api);
      },
    );
  }
}

const unlockPremiumLabel = '解鎖 Premium';

/// 網上功能按鈕：鎖住時顯示 🔒。
class OnlineFeatureButton extends StatelessWidget {
  const OnlineFeatureButton({
    super.key,
    required this.api,
    required this.icon,
    required this.label,
    required this.builder,
  });

  final ApiClient api;
  final IconData icon;
  final String label;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final unlocked =
        PremiumScope.unlocked(context) && !api.needsEmailVerification;
    return OutlinedButton.icon(
      onPressed: () {
        HapticFeedback.selectionClick();
        openOnlineFeature(context, api: api, builder: builder);
      },
      icon: Icon(unlocked ? icon : Icons.lock_outline),
      label: Text(label),
    );
  }
}
