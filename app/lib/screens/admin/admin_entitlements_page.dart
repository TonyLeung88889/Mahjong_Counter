import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import 'admin_common.dart';
import 'admin_overview_page.dart';

/// 「快到期」= 幾多日內。
const expiringSoonDays = 7;

class AdminEntitlementsPage extends StatefulWidget {
  const AdminEntitlementsPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminEntitlementsPage> createState() => _AdminEntitlementsPageState();
}

class _AdminEntitlementsPageState extends State<AdminEntitlementsPage> {
  String? _source;
  bool _expiring = false;
  bool? _premiumRequiredOverride;
  final _loader = GlobalKey<
      AdminLoaderState<
          ({bool? premiumRequired, List<Map<String, dynamic>> items})>>();

  static const _sources = [
    (null, '全部'),
    ('google', 'Google Play'),
    ('apple', 'App Store'),
    ('admin', '管理員'),
  ];

  void _set(VoidCallback f) {
    setState(f);
    _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Premium／訂閱')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                for (final (v, label) in _sources)
                  ChoiceChip(
                    label: Text(label),
                    selected: _source == v,
                    onSelected: (_) => _set(() => _source = v),
                  ),
                FilterChip(
                  key: const Key('admin-expiring'),
                  label: const Text('快到期'),
                  selected: _expiring,
                  onSelected: (v) => _set(() => _expiring = v),
                ),
              ]),
            ),
            Expanded(
              child: AdminLoader<
                  ({bool? premiumRequired, List<Map<String, dynamic>> items})>(
                key: _loader,
                load: () async {
                  _premiumRequiredOverride = null;
                  return widget.service.entitlementsWithSettings(
                    source: _source,
                    expiringDays: _expiring ? expiringSoonDays : null,
                  );
                },
                builder: (context, data, _) {
                  final list = data.items;
                  final req = _premiumRequiredOverride ?? data.premiumRequired;
                  return ListView(
                    children: [
                      if (req != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                          child: PremiumRequiredToggleCard(
                            service: widget.service,
                            value: req,
                            onChanged: (v) =>
                                setState(() => _premiumRequiredOverride = v),
                          ),
                        ),
                      if (list.isEmpty) const ListTile(title: Text('冇結果')),
                      for (final e in list)
                        ListTile(
                          leading: Icon(e['active'] == true
                              ? Icons.workspace_premium
                              : Icons.workspace_premium_outlined),
                          title: Text('@${e['username'] ?? '—'}',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${e['source']} · ${e['status']} · '
                            '${e['permanent'] == true ? '永久' : fmtAdminTime(e['expiresAt'])}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      );
}
