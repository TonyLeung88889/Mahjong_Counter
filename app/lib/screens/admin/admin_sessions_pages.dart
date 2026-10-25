import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import '../../theme.dart';
import '../../widgets/busy_button.dart';
import '../../widgets/format.dart';
import 'admin_common.dart';

class AdminSessionsPage extends StatefulWidget {
  const AdminSessionsPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminSessionsPage> createState() => _AdminSessionsPageState();
}

class _AdminSessionsPageState extends State<AdminSessionsPage> {
  String? _status;
  String _q = '';
  final _loader = GlobalKey<AdminLoaderState<List<Map<String, dynamic>>>>();

  void _reload() => _loader.currentState?.reload();

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('牌局')),
        body: Column(
          children: [
            AdminSearchField(
                label: '名／id／枱主',
                onSearch: (q) {
                  _q = q;
                  _reload();
                }),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(spacing: 8, children: [
                for (final (v, label) in [
                  (null, '全部'),
                  ('live', '進行中'),
                  ('finished', '完場'),
                ])
                  ChoiceChip(
                    key: Key('admin-sessions-${v ?? 'all'}'),
                    label: Text(label),
                    selected: _status == v,
                    onSelected: (_) {
                      setState(() => _status = v);
                      _reload();
                    },
                  ),
              ]),
            ),
            Expanded(
              child: AdminLoader<List<Map<String, dynamic>>>(
                key: _loader,
                load: () => widget.service.sessions(status: _status, q: _q),
                builder: (context, list, reload) => ListView(
                  children: [
                    if (list.isEmpty) const ListTile(title: Text('冇結果')),
                    for (final g in list)
                      ListTile(
                        title: Text('${g['title']}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '@${g['owner']} · ${fmtAdminTime(g['startedAt'])}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: g['live'] == true
                            ? const Icon(Icons.lock_clock,
                                color: AppColors.lacquer)
                            : g['settledAt'] == null
                                ? null
                                : const Icon(Icons.check, size: 18),
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => AdminSessionPage(
                                  service: widget.service,
                                  sessionId: g['id'] as String)));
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

class AdminSessionPage extends StatefulWidget {
  const AdminSessionPage(
      {super.key, required this.service, required this.sessionId});
  final AdminService service;
  final String sessionId;

  @override
  State<AdminSessionPage> createState() => _AdminSessionPageState();
}

class _AdminSessionPageState extends State<AdminSessionPage> {
  final _loader = GlobalKey<AdminLoaderState<Map<String, dynamic>>>();

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final id = widget.sessionId;
    return Scaffold(
      appBar: AppBar(title: const Text('牌局')),
      body: AdminLoader<Map<String, dynamic>>(
        key: _loader,
        load: () => s.session(id),
        builder: (context, g, _) {
          final p = (g['payload'] as Map?) ?? const {};
          final players = (p['players'] as List? ?? const []).cast<Map>();
          final game = p['game'] as Map?;
          final hands = (game?['hands'] as List? ?? const []).cast<Map>();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              InfoRow('名', '${g['title']}'),
              InfoRow('id', id),
              InfoRow('枱主', '@${g['owner']}'),
              InfoRow('開始', fmtAdminTime(g['startedAt'])),
              InfoRow('完場', fmtAdminTime(g['settledAt'])),
              InfoRow('玩法', '${p['mode'] ?? '—'}'),
              InfoRow('鎖', g['live'] == true ? '進行中' : '—'),
              const Divider(height: 24),
              Text('分數', style: Theme.of(context).textTheme.titleMedium),
              for (final pl in players)
                ListTile(
                  dense: true,
                  title: Text('${pl['name']}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: pl['userId'] == null
                      ? null
                      : Text('${pl['userId']}',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Text(signedMoney((pl['net'] as num? ?? 0).toInt())),
                ),
              if (hands.isNotEmpty) ...[
                const Divider(height: 24),
                Text('${hands.length} 鋪',
                    style: Theme.of(context).textTheme.titleMedium),
                for (final h in hands)
                  ListTile(
                    dense: true,
                    title: Text('#${h['i']} ${h['t']} · ${h['f'] ?? 0} 番',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                        '${(h['w'] as List? ?? const []).join('、')}'
                        '${h['d'] == null ? '' : ' ← ${h['d']}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
              ],
              const Divider(height: 24),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (g['live'] == true)
                  BusyButton(
                    key: const Key('admin-release-lock'),
                    kind: BusyKind.outlined,
                    icon: const Icon(Icons.lock_open),
                    label: const Text('放返鎖'),
                    onPressed: () async {
                      if (await runAdmin(context, () => s.releaseLock(id),
                          done: '已放返')) {
                        _loader.currentState?.reload();
                      }
                    },
                  ),
                BusyButton(
                  key: const Key('admin-delete-session'),
                  style: FilledButton.styleFrom(
                      backgroundColor: AppColors.lacquer),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('刪除牌局'),
                  confirm: () => confirmDanger(context, '刪除牌局？', action: '刪除'),
                  onPressed: () async {
                    final nav = Navigator.of(context);
                    if (await runAdmin(context, () => s.deleteSession(id),
                        done: '已刪除')) {
                      nav.pop();
                    }
                  },
                ),
              ]),
            ],
          );
        },
      ),
    );
  }
}
