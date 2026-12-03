import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import '../../net/api_client.dart';
import 'admin_audit_page.dart';
import 'admin_common.dart';
import 'admin_db_pages.dart';
import 'admin_entitlements_page.dart';
import 'admin_groups_pages.dart';
import 'admin_overview_page.dart';
import 'admin_sessions_pages.dart';
import 'admin_users_pages.dart';

/// 「管理後台」入口標籤。
const adminPortalLabel = '管理後台';

/// 管理後台主頁：七個部分。
class AdminPortalScreen extends StatefulWidget {
  const AdminPortalScreen({super.key, required this.service});

  /// 由 [ApiClient] 砌：`AdminPortalScreen.forApi(api)`。
  factory AdminPortalScreen.forApi(ApiClient api, {Key? key}) =>
      AdminPortalScreen(
        key: key,
        service:
            AdminService(ApiAdminBackend(api), askPassword: () async => null),
      );

  final AdminService service;

  @override
  State<AdminPortalScreen> createState() => _AdminPortalScreenState();
}

class _AdminPortalScreenState extends State<AdminPortalScreen> {
  @override
  void initState() {
    super.initState();
    // 敏感操作彈密碼框（用最上面嗰個 context）
    widget.service.askPassword = () => askAdminPassword(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final sections = <(String, IconData, Widget Function())>[
      ('總覽', Icons.dashboard_outlined, () => AdminOverviewPage(service: s)),
      ('用戶', Icons.people_outline, () => AdminUsersPage(service: s)),
      ('圈子', Icons.groups_outlined, () => AdminGroupsPage(service: s)),
      ('牌局', Icons.grid_view, () => AdminSessionsPage(service: s)),
      (
        'Premium／訂閱',
        Icons.workspace_premium_outlined,
        () => AdminEntitlementsPage(service: s)
      ),
      ('資料庫', Icons.storage_outlined, () => AdminDatabasePage(service: s)),
      ('紀錄', Icons.history, () => AdminAuditPage(service: s)),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text(adminPortalLabel)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final (label, icon, page) in sections)
            ListTile(
              key: Key('admin-section-$label'),
              leading: Icon(icon),
              title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => page())),
            ),
        ],
      ),
    );
  }
}
