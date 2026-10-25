import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import 'admin_common.dart';

class AdminAuditPage extends StatefulWidget {
  const AdminAuditPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminAuditPage> createState() => _AdminAuditPageState();
}

class _AdminAuditPageState extends State<AdminAuditPage> {
  String _q = '';
  final _loader = GlobalKey<AdminLoaderState<List<Map<String, dynamic>>>>();

  void _show(Map<String, dynamic> e) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('${e['action']}'),
          content: SingleChildScrollView(
            child: SelectableText(prettyJson({
              '管理員': e['admin'],
              '對象': e['target'],
              '時間': fmtAdminTime(e['at']),
              'IP': e['ip'],
              '之前': e['before'],
              '之後': e['after'],
            })),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('關閉')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('紀錄')),
        body: Column(
          children: [
            AdminSearchField(onSearch: (q) {
              _q = q;
              _loader.currentState?.reload();
            }),
            Expanded(
              child: AdminLoader<List<Map<String, dynamic>>>(
                key: _loader,
                load: () => widget.service.audit(q: _q),
                builder: (context, list, _) => ListView(
                  children: [
                    if (list.isEmpty) const ListTile(title: Text('冇紀錄')),
                    for (final e in list)
                      ListTile(
                        dense: true,
                        title: Text('${e['action']}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '@${e['admin']} · ${fmtAdminTime(e['at'])}'
                          '${e['target'] == null ? '' : ' · ${e['target']}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _show(e),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}
