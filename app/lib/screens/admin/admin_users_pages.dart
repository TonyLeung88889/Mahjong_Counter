import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import '../../theme.dart';
import '../../widgets/busy_button.dart';
import 'admin_common.dart';

class AdminUsersPage extends StatefulWidget {
  const AdminUsersPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends State<AdminUsersPage> {
  String _q = '';
  final _loader = GlobalKey<AdminLoaderState<List<Map<String, dynamic>>>>();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('用戶')),
        body: Column(
          children: [
            AdminSearchField(
              label: '用戶名／電郵',
              onSearch: (q) {
                _q = q;
                _loader.currentState?.reload();
              },
            ),
            Expanded(
              child: AdminLoader<List<Map<String, dynamic>>>(
                key: _loader,
                load: () => widget.service.users(q: _q),
                builder: (context, users, reload) => users.isEmpty
                    ? ListView(children: const [
                        ListTile(title: Text('冇結果')),
                      ])
                    : ListView(
                        children: [
                          for (final u in users)
                            ListTile(
                              key: Key('admin-user-${u['id']}'),
                              title: Text('@${u['username']}',
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                [
                                  '${u['displayName']}',
                                  if (u['email'] != null) '${u['email']}',
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: Wrap(spacing: 4, children: [
                                if (u['role'] == 'admin')
                                  const Icon(Icons.admin_panel_settings,
                                      size: 18),
                                if (u['premium'] == true)
                                  const Icon(Icons.workspace_premium,
                                      size: 18, color: AppColors.gold),
                                if (u['disabled'] == true)
                                  const Icon(Icons.block,
                                      size: 18, color: AppColors.loss),
                              ]),
                              onLongPress: () async {
                                if (await setPremiumFlow(context,
                                    widget.service, u['id'] as String)) {
                                  reload();
                                }
                              },
                              onTap: () async {
                                await Navigator.of(context).push(
                                    MaterialPageRoute(
                                        builder: (_) => AdminUserPage(
                                            service: widget.service,
                                            userId: u['id'] as String)));
                                reload();
                              },
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      );
}

class AdminUserPage extends StatefulWidget {
  const AdminUserPage({super.key, required this.service, required this.userId});
  final AdminService service;
  final String userId;

  @override
  State<AdminUserPage> createState() => _AdminUserPageState();
}

class _AdminUserPageState extends State<AdminUserPage> {
  final _loader = GlobalKey<AdminLoaderState<Map<String, dynamic>>>();

  AdminService get s => widget.service;
  String get id => widget.userId;

  Future<void> _act(Future<void> Function() fn, String done) async {
    if (await runAdmin(context, fn, done: done)) {
      _loader.currentState?.reload();
    }
  }

  Future<void> _setPremium() async {
    if (await setPremiumFlow(context, s, id)) _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('用戶')),
        body: AdminLoader<Map<String, dynamic>>(
          key: _loader,
          load: () => s.user(id),
          builder: (context, u, _) {
            final e = u['entitlement'] as Map?;
            final premiumText = u['premium'] == true
                ? (e == null
                    ? 'Premium'
                    : '${e['platform']} · ${(e['expiresAt'] as int) > DateTime(9000).millisecondsSinceEpoch ? '永久' : fmtAdminTime(e['expiresAt'])}')
                : '免費';
            final disabled = u['disabled'] == true;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                InfoRow('用戶名', '@${u['username']}'),
                InfoRow('名', '${u['displayName']}'),
                InfoRow('電郵', '${u['email'] ?? u['pendingEmail'] ?? '—'}'),
                InfoRow('驗證', u['emailVerified'] == true ? '已驗證' : '未驗證'),
                InfoRow('角色', '${u['role'] ?? '用戶'}'),
                InfoRow('狀態', disabled ? '已停用' : '正常'),
                InfoRow('Premium', premiumText),
                InfoRow('開戶', fmtAdminTime(u['createdAt'])),
                InfoRow(
                    '登入方式',
                    [
                      if (u['hasPassword'] == true) '密碼',
                      for (final i in (u['identities'] as List? ?? const []))
                        '${(i as Map)['provider']}',
                    ].join('、')),
                InfoRow('登入中裝置', '${(u['devices'] as List?)?.length ?? 0}'),
                InfoRow('牌局', '${u['games']}'),
                InfoRow('朋友', '${u['friends']}'),
                const Divider(height: 32),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const Key('admin-set-premium'),
                      icon: const Icon(Icons.workspace_premium),
                      label: const Text('設定 Premium'),
                      onPressed: _setPremium,
                    ),
                    if (u['emailVerified'] != true)
                      BusyButton(
                        key: const Key('admin-verify-email'),
                        kind: BusyKind.outlined,
                        label: const Text('標記已驗證'),
                        onPressed: () => _act(() => s.verifyEmail(id), '已驗證'),
                      ),
                    BusyButton(
                      key: const Key('admin-logout-all'),
                      kind: BusyKind.outlined,
                      label: const Text('強制登出'),
                      onPressed: () => _act(() => s.logoutAll(id), '已登出'),
                    ),
                    BusyButton(
                      key: const Key('admin-reset-password'),
                      kind: BusyKind.outlined,
                      label: const Text('寄重設碼'),
                      onPressed: () =>
                          _act(() => s.sendPasswordReset(id), '已寄出'),
                    ),
                    BusyButton(
                      key: const Key('admin-disable'),
                      kind: BusyKind.outlined,
                      label: Text(disabled ? '啟用帳號' : '停用帳號'),
                      confirm: disabled
                          ? null
                          : () => confirmDanger(context, '停用帳號？', action: '停用'),
                      onPressed: () => _act(() => s.setDisabled(id, !disabled),
                          disabled ? '已啟用' : '已停用'),
                    ),
                    BusyButton(
                      key: const Key('admin-delete-user'),
                      style: FilledButton.styleFrom(
                          backgroundColor: AppColors.lacquer),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('刪除帳號'),
                      confirm: () => confirmDanger(context,
                          '刪除帳號？會軟刪（保留對戰流水）。商店訂閱要去 Play Console／App Store 取消。',
                          action: '刪除'),
                      onPressed: () async {
                        final nav = Navigator.of(context);
                        if (await runAdmin(context, () => s.deleteUser(id),
                            done: '已刪除')) {
                          nav.pop();
                        }
                      },
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      );
}

/// 「設定 Premium」揀咗乜。
enum PremiumChoice { free, month, quarter, year, forever, date }

const premiumChoiceLabels = {
  PremiumChoice.free: '免費（收返 Premium）',
  PremiumChoice.month: '1 個月',
  PremiumChoice.quarter: '3 個月',
  PremiumChoice.year: '1 年',
  PremiumChoice.forever: '永久',
  PremiumChoice.date: '揀到期日…',
};

/// 一個掣搞掂：揀免費／1 個月／3 個月／1 年／永久／自己揀日期。
/// 管理員手動開（source=admin），商店訂閱唔會蓋過；要 5 分鐘內再輸入密碼。
/// 回 true = 改咗。
Future<bool> setPremiumFlow(
    BuildContext context, AdminService s, String userId) async {
  final choice = await showModalBottomSheet<PremiumChoice>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text('設定 Premium',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          for (final c in PremiumChoice.values)
            ListTile(
              key: Key('premium-choice-${c.name}'),
              leading: Icon(c == PremiumChoice.free
                  ? Icons.remove_circle_outline
                  : c == PremiumChoice.date
                      ? Icons.event
                      : Icons.workspace_premium),
              title: Text(premiumChoiceLabels[c]!),
              onTap: () => Navigator.of(context).pop(c),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return false;
  final now = DateTime.now();
  DateTime endOf(DateTime d) => DateTime(d.year, d.month, d.day, 23, 59);
  DateTime? until;
  switch (choice) {
    case PremiumChoice.free:
      return runAdmin(context, () => s.setPremium(userId, grant: false),
          done: '已收返 Premium');
    case PremiumChoice.forever:
      until = null;
    case PremiumChoice.month:
      until = endOf(DateTime(now.year, now.month + 1, now.day));
    case PremiumChoice.quarter:
      until = endOf(DateTime(now.year, now.month + 3, now.day));
    case PremiumChoice.year:
      until = endOf(DateTime(now.year + 1, now.month, now.day));
    case PremiumChoice.date:
      final d = await showDatePicker(
        context: context,
        helpText: '選擇日期',
        cancelText: '取消',
        confirmText: '確定',
        fieldLabelText: '日期',
        firstDate: now.add(const Duration(days: 1)),
        lastDate: DateTime(now.year + 10),
        initialDate: now.add(const Duration(days: 30)),
      );
      if (d == null || !context.mounted) return false;
      until = endOf(d);
  }
  final exp = until;
  return runAdmin(
      context, () => s.setPremium(userId, grant: true, expiresAt: exp),
      done: exp == null
          ? '已開永久 Premium'
          : '已開 Premium 至 ${fmtAdminTime(exp.millisecondsSinceEpoch)}');
}
