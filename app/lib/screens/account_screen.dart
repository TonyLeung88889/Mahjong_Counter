import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/social_sign_in.dart';
import '../billing/entitlement_service.dart';
import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/premium_lock.dart';
import '../widgets/server_picker.dart';
import '../widgets/ui.dart';
import 'email_screens.dart';
import 'friends_screen.dart';
import 'linked_accounts_card.dart';
import 'login_screen.dart';
import '../push/push_scope.dart';
import '../tutorial/tutorial_content.dart';
import 'paywall_screen.dart';
import 'web_gate.dart';
import '../widgets/busy_button.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.api,
    required this.repo,
    this.social,
  });
  final ApiClient api;
  final GameRepository repo;
  final SocialSignIn? social;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

/// 電郵：未驗證就顯示「未驗證」，撳入去驗證／改。
class _EmailRow extends StatelessWidget {
  const _EmailRow({required this.user, required this.onTap});
  final RemoteUser user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final email =
        user.emailVerified ? user.email : (user.pendingEmail ?? user.email);
    return ListTile(
      key: const Key('account-email'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.mail_outline),
      title: Text(
        email ?? '未有電郵',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: user.emailVerified
          ? const Text('更改')
          : const Text(
              '未驗證',
              key: Key('email-unverified'),
              style: TextStyle(color: AppColors.lacquer),
            ),
      onTap: onTap,
    );
  }
}

class _AccountScreenState extends State<AccountScreen> {
  /// 刪除帳號（Apple 規定 App 內要做得到）。本機紀錄保留。
  Future<bool> _confirmDeleteAccount() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('刪除帳號？'),
        content: const Text(
          '伺服器會刪除你嘅帳號、登入方式、好友同訂閱連結；'
          '同人一齊打過嘅牌局只保留你個名。本機紀錄唔會刪。\n'
          '$manageSubscriptionNote',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-delete-account'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.lacquer),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('刪除帳號'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteAccount() async {
    try {
      final hadSubscription = await widget.api.deleteAccount();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          hadSubscription ? '帳號已刪除。$manageSubscriptionNote' : '帳號已刪除',
        ),
      ));
      Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) setState(() => _msg = e.isOffline ? '連唔到伺服器' : e.message);
    }
  }

  late final TextEditingController _name;
  late final TextEditingController _url;
  late final SocialSignIn _social = widget.social ?? PlatformSocialSignIn();
  String? _msg;

  @override
  void initState() {
    super.initState();
    final me = widget.api.me;
    _name = TextEditingController(text: me?.displayName ?? '');
    _url = TextEditingController(text: widget.api.baseUrl);
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.api.me;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('帳號')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          // 揀伺服器只係 debug 開發用；release 自動連內置網址
          if (widget.api.server.allowCustom) ...[
            PaperCard(
              child: ServerPicker(
                controller: _url,
                api: widget.api,
                onChanged: () => setState(() {}),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (me == null)
            PaperCard(
              child: Column(
                children: [
                  Text(
                    widget.api.hasServer ? '未登入' : '本機模式',
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => LoginScreen(
                            api: widget.api,
                            social: widget.social,
                            onDone: () => Navigator.pop(context),
                          ),
                        ),
                      );
                      if (!context.mounted) return;
                      if (widget.api.me != null) {
                        final ent = PremiumScope.maybeOf(context);
                        await ent?.refresh();
                        if (ent == null || ent.isPremium) {
                          await SyncService(widget.repo, widget.api).sync();
                        }
                      }
                      if (!mounted) return;
                      _name.text = widget.api.me?.displayName ?? '';
                      setState(() {});
                    },
                    child: const Text('登入 / 註冊'),
                  ),
                ],
              ),
            )
          else ...[
            PaperCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '@${me.username}',
                    style: const TextStyle(color: Color(0x991C140E)),
                  ),
                  _EmailRow(
                    user: me,
                    onTap: () async {
                      final verified = me.emailVerified;
                      final ok = verified
                          ? await Navigator.of(context).push<bool>(
                              MaterialPageRoute(
                                builder: (_) => AddEmailScreen(api: widget.api),
                              ),
                            )
                          : await ensureVerifiedEmail(context, widget.api);
                      if (!context.mounted) return;
                      if (ok == true) {
                        PremiumScope.maybeOf(context)?.accountChanged();
                        SyncScope.read(context)?.kick();
                      }
                      setState(() {});
                    },
                  ),
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: '顯示名稱'),
                  ),
                ],
              ),
            ),
            if (_msg != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_msg!),
              ),
            const SizedBox(height: 12),
            BusyButton(
              key: const Key('save-profile'),
              onPressed: () async {
                try {
                  await widget.api.updateMe(displayName: _name.text);
                  await widget.repo.setKv(profilePendingKey, null);
                  if (!mounted) return;
                  setState(() => _msg = '已儲存到伺服器');
                } on ApiException catch (e) {
                  if (!e.isOffline) {
                    if (mounted) setState(() => _msg = e.message);
                    return;
                  }
                  // 離線：先存本機，連返伺服器自動上傳。
                  await widget.repo.setKv(
                    profilePendingKey,
                    jsonEncode({'displayName': _name.text}),
                  );
                  widget.repo.notifyChanged();
                  if (mounted) {
                    setState(() => _msg = '已存喺本機，連到伺服器自動上傳');
                  }
                }
              },
              label: const Text('儲存資料'),
            ),
            const SizedBox(height: 12),
            _PremiumRow(api: widget.api),
            const SizedBox(height: 12),
            LinkedAccountsCard(api: widget.api, social: _social),
            const SizedBox(height: 12),
            if (PremiumScope.unlocked(context) &&
                !widget.api.needsEmailVerification)
              OnlineFeatureButton(
                api: widget.api,
                icon: Icons.people_outline,
                label: '好友',
                builder: (_) =>
                    FriendsScreen(api: widget.api, repo: widget.repo),
              ),
            // G-P1-04：可關系統通知（AC 共通）
            const NotificationSettingsTile(),
            BusyButton(
              key: const Key('logout'),
              kind: BusyKind.text,
              onPressed: () async {
                await PremiumScope.maybeOf(context)?.clear();
                if (kIsWeb) {
                  await widget.repo.wipeAll();
                  final p = await SharedPreferences.getInstance();
                  await p.remove(WebAuthGate.ownerKey);
                  await widget.api.setRemembered(false);
                }
                await widget.api.logout();
                if (context.mounted) Navigator.pop(context);
              },
              label: const Text('登出'),
            ),
            BusyButton(
              key: const Key('delete-account'),
              kind: BusyKind.text,
              style: TextButton.styleFrom(foregroundColor: AppColors.lacquer),
              confirm: _confirmDeleteAccount,
              onPressed: _deleteAccount,
              label: const Text('刪除帳號'),
            ),
          ],
          const SizedBox(height: 16),
          const Center(
            child: Text(
              '版本 $appVersionLabel',
              key: Key('account-app-version'),
              style: TextStyle(fontSize: 12, color: Color(0x881C140E)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Premium 狀態；撳開「升級 Premium」。
/// 訂閱喺邊度取消（伺服器刪帳號唔會取消商店訂閱）。
const manageSubscriptionNote = '訂閱要喺 Google Play／App Store 自行取消。';

class _PremiumRow extends StatelessWidget {
  const _PremiumRow({required this.api});
  final ApiClient api;

  @override
  Widget build(BuildContext context) {
    final ent = PremiumScope.maybeOf(context);
    if (ent == null) return const SizedBox.shrink();
    final premium = ent.isPremium;
    final exp = ent.status?.expiresAt;
    return PaperCard(
      key: const Key('premium-row'),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PaywallScreen(api: api)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(
            premium ? Icons.verified : Icons.lock_outline,
            color: premium ? AppColors.gain : AppColors.lacquer,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              premium
                  ? (exp == null ? 'Premium' : 'Premium 至 ${fmtDate(exp)}')
                  : '升級 Premium',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const Icon(Icons.chevron_right),
        ],
      ),
    );
  }
}

/// G-P1-04：推播總開關交返 OS（唔做 app 內假開關）。
class NotificationSettingsTile extends StatefulWidget {
  const NotificationSettingsTile({super.key});

  @override
  State<NotificationSettingsTile> createState() =>
      _NotificationSettingsTileState();
}

class _NotificationSettingsTileState extends State<NotificationSettingsTile>
    with WidgetsBindingObserver {
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final push = PushScope.maybeOf(context);
    final on = await push?.messaging.areNotificationsEnabled() ?? true;
    if (mounted) setState(() => _enabled = on);
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: const Key('notification-settings'),
      contentPadding: EdgeInsets.zero,
      leading:
          Icon(_enabled ? Icons.notifications_active : Icons.notifications_off),
      title: const Text('牌局通知'),
      subtitle: Text(
        kIsWeb ? '網頁版由瀏覽器網站設定管理' : (_enabled ? '系統允許緊' : '已喺系統關閉'),
      ),
      trailing: const Icon(Icons.settings),
      onTap: () async {
        if (kIsWeb) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('網頁版請喺瀏覽器網址列旁邊嘅網站設定調整通知權限'),
            ),
          );
          return;
        }
        final push = PushScope.maybeOf(context);
        if (push == null) return;
        if (!_enabled) {
          await push.messaging.openSystemNotificationSettings();
        } else {
          // Android 13+ 未問過先問；已允許就去系統設定俾人關
          await push.messaging.requestPermission();
          await _refresh();
          if (mounted) await push.messaging.openSystemNotificationSettings();
        }
      },
    );
  }
}
