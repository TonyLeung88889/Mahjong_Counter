import 'dart:convert';

import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import '../../theme.dart';
import '../../widgets/busy_button.dart';
import 'admin_common.dart';

/// 管理後台：全部圈子（唔限管理員係咪成員）。
class AdminGroupsPage extends StatefulWidget {
  const AdminGroupsPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminGroupsPage> createState() => _AdminGroupsPageState();
}

class _AdminGroupsPageState extends State<AdminGroupsPage> {
  String? _status = 'active';
  String _q = '';
  final _loader = GlobalKey<AdminLoaderState<List<Map<String, dynamic>>>>();

  void _reload() => _loader.currentState?.reload();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('圈子')),
        body: Column(
          children: [
            AdminSearchField(
              label: '名／id／擁有者',
              onSearch: (q) {
                _q = q;
                _reload();
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (v, label) in [
                    ('active', '使用中'),
                    ('deleted', '已刪'),
                    (null, '全部'),
                  ])
                    ChoiceChip(
                      key: Key('admin-groups-${v ?? 'all'}'),
                      label: Text(label),
                      selected: _status == v,
                      onSelected: (_) {
                        setState(() => _status = v);
                        _reload();
                      },
                    ),
                ],
              ),
            ),
            Expanded(
              child: AdminLoader<List<Map<String, dynamic>>>(
                key: _loader,
                load: () => widget.service.groups(status: _status, q: _q),
                builder: (context, list, reload) => ListView(
                  children: [
                    if (list.isEmpty) const ListTile(title: Text('冇結果')),
                    for (final g in list)
                      ListTile(
                        key: Key('admin-group-${g['id']}'),
                        title: Text('${g['name']}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '@${g['owner']} · ${g['members']} 人'
                          '${g['deletedAt'] != null ? ' · 已刪' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: g['hasRules'] == true
                            ? const Icon(Icons.rule, size: 18)
                            : null,
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => AdminGroupPage(
                              service: widget.service,
                              groupId: g['id'] as String,
                            ),
                          ));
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

class AdminGroupPage extends StatefulWidget {
  const AdminGroupPage(
      {super.key, required this.service, required this.groupId});
  final AdminService service;
  final String groupId;

  @override
  State<AdminGroupPage> createState() => _AdminGroupPageState();
}

class _AdminGroupPageState extends State<AdminGroupPage> {
  final _loader = GlobalKey<AdminLoaderState<Map<String, dynamic>>>();

  AdminService get s => widget.service;
  String get id => widget.groupId;

  Future<void> _rename(Map<String, dynamic> g) async {
    final ctl = TextEditingController(text: '${g['name'] ?? ''}');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('改名'),
        content: TextField(
          key: const Key('admin-group-name-field'),
          controller: ctl,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(labelText: '圈子名'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            key: const Key('admin-group-name-ok'),
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('儲存'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == g['name']) return;
    if (!mounted) return;
    if (await runAdmin(context, () => s.updateGroup(id, name: name),
        done: '已改名')) {
      _loader.currentState?.reload();
    }
  }

  Future<void> _editMembers(Map<String, dynamic> g) async {
    final current = [
      for (final m in (g['memberIds'] as List? ?? const [])) m.toString()
    ];
    final ctl = TextEditingController(text: current.join('\n'));
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('成員（每行一個用戶 id）'),
        content: SizedBox(
          width: 360,
          child: TextField(
            key: const Key('admin-group-members-field'),
            controller: ctl,
            maxLines: 8,
            decoration: const InputDecoration(
              hintText: '用戶 id，每行一個\n擁有者會自動保留',
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            key: const Key('admin-group-members-ok'),
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: const Text('儲存'),
          ),
        ],
      ),
    );
    if (raw == null) return;
    if (!mounted) return;
    final ids = [
      for (final line in raw.split(RegExp(r'[\s,]+')))
        if (line.trim().isNotEmpty) line.trim()
    ];
    if (await runAdmin(context, () => s.updateGroup(id, memberIds: ids),
        done: '已更新成員')) {
      _loader.currentState?.reload();
    }
  }

  Future<void> _transfer(Map<String, dynamic> g) async {
    final ctl = TextEditingController(text: '${g['ownerId'] ?? ''}');
    final oid = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('轉擁有者'),
        content: TextField(
          key: const Key('admin-group-owner-field'),
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '新擁有者用戶 id'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            key: const Key('admin-group-owner-ok'),
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('轉移'),
          ),
        ],
      ),
    );
    if (oid == null || oid.isEmpty || oid == g['ownerId']) return;
    if (!mounted) return;
    if (!await confirmDanger(context, '將圈子轉俾另一個用戶？', action: '轉移')) {
      return;
    }
    if (!mounted) return;
    if (await runAdmin(context, () => s.updateGroup(id, ownerId: oid),
        done: '已轉移')) {
      _loader.currentState?.reload();
    }
  }

  Future<void> _clearRules() async {
    if (!await confirmDanger(context, '清走圈子預設玩法？', action: '清除')) return;
    if (!mounted) return;
    if (await runAdmin(context, () => s.updateGroup(id, clearRules: true),
        done: '已清除')) {
      _loader.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('圈子詳情')),
        body: AdminLoader<Map<String, dynamic>>(
          key: _loader,
          load: () => s.group(id),
          builder: (context, g, _) {
            final deleted = g['deletedAt'] != null;
            final members = (g['memberUsers'] as List? ?? const []);
            final rules = g['rulesJson'];
            String rulesText;
            if (rules == null) {
              rulesText = '—';
            } else if (rules is String) {
              rulesText = rules;
            } else {
              rulesText = const JsonEncoder.withIndent('  ').convert(rules);
            }
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                InfoRow('名', '${g['name']}'),
                InfoRow('Id', '${g['id']}'),
                InfoRow('擁有者', '@${g['owner']}（${g['ownerId']}）'),
                InfoRow('狀態', deleted ? '已刪除' : '使用中'),
                InfoRow('更新', fmtAdminTime(g['updatedAt'])),
                InfoRow('刪除', fmtAdminTime(g['deletedAt'])),
                InfoRow('圖示版', '${g['iconVersion'] ?? '—'}'),
                InfoRow('成員數', '${g['members']}'),
                const SizedBox(height: 8),
                Text('成員', style: Theme.of(context).textTheme.titleMedium),
                if (members.isEmpty) const InfoRow('—', '冇成員'),
                for (final m in members)
                  InfoRow(
                    '@${(m as Map)['username'] ?? '—'}',
                    '${m['displayName'] ?? ''} · ${m['id']}',
                  ),
                const SizedBox(height: 8),
                Text('預設玩法', style: Theme.of(context).textTheme.titleMedium),
                SelectableText(
                  rulesText,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
                if (!deleted) ...[
                  const Divider(height: 32),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      BusyButton(
                        key: const Key('admin-group-rename'),
                        kind: BusyKind.outlined,
                        label: const Text('改名'),
                        onPressed: () => _rename(g),
                      ),
                      BusyButton(
                        key: const Key('admin-group-members'),
                        kind: BusyKind.outlined,
                        label: const Text('改成員'),
                        onPressed: () => _editMembers(g),
                      ),
                      BusyButton(
                        key: const Key('admin-group-transfer'),
                        kind: BusyKind.outlined,
                        label: const Text('轉擁有者'),
                        onPressed: () => _transfer(g),
                      ),
                      if (g['hasRules'] == true || rules != null)
                        BusyButton(
                          key: const Key('admin-group-clear-rules'),
                          kind: BusyKind.outlined,
                          label: const Text('清預設玩法'),
                          onPressed: _clearRules,
                        ),
                      BusyButton(
                        key: const Key('admin-group-delete'),
                        style: FilledButton.styleFrom(
                            backgroundColor: AppColors.lacquer),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('刪除圈子'),
                        confirm: () => confirmDanger(
                            context, '軟刪圈子？成員會清走；用戶端會見到 tombstone。',
                            action: '刪除'),
                        onPressed: () async {
                          final nav = Navigator.of(context);
                          if (await runAdmin(context, () => s.deleteGroup(id),
                              done: '已刪除')) {
                            nav.pop();
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      );
}
