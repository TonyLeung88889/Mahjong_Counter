import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import '../../net/api_client.dart';
import '../../theme.dart';
import '../../widgets/busy_button.dart';
import '../../platform/save_file.dart';
import 'admin_common.dart';

/// 伺服器遮住嘅值（唔可以改）。
const _redacted = '［已遮］';

class AdminDatabasePage extends StatelessWidget {
  const AdminDatabasePage({super.key, required this.service});
  final AdminService service;

  @override
  Widget build(BuildContext context) {
    void go(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    return Scaffold(
      appBar: AppBar(title: const Text('資料庫')),
      body: AdminLoader<List<Map<String, dynamic>>>(
        load: service.tables,
        builder: (context, tables, _) => ListView(
          children: [
            ListTile(
              key: const Key('admin-sql'),
              leading: const Icon(Icons.terminal),
              title: const Text('SQL'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => go(AdminSqlPage(service: service)),
            ),
            ListTile(
              key: const Key('admin-backups'),
              leading: const Icon(Icons.backup_outlined),
              title: const Text('備份'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => go(AdminBackupsPage(service: service)),
            ),
            const Divider(),
            for (final t in tables)
              ListTile(
                key: Key('admin-table-${t['name']}'),
                leading: Icon(t['protected'] == true
                    ? Icons.lock_outline
                    : Icons.table_chart_outlined),
                title: Text('${t['name']}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Text('${t['rows']}'),
                onTap: () => go(AdminTablePage(
                    service: service,
                    table: t['name'] as String,
                    readOnly: t['protected'] == true)),
              ),
          ],
        ),
      ),
    );
  }
}

class AdminTablePage extends StatefulWidget {
  const AdminTablePage(
      {super.key,
      required this.service,
      required this.table,
      this.readOnly = false});
  final AdminService service;
  final String table;
  final bool readOnly;

  @override
  State<AdminTablePage> createState() => _AdminTablePageState();
}

class _AdminTablePageState extends State<AdminTablePage> {
  static const _page = 50;
  int _offset = 0;
  String _q = '';
  final _loader = GlobalKey<AdminLoaderState<Map<String, dynamic>>>();

  void _go(int offset) {
    setState(() => _offset = offset < 0 ? 0 : offset);
    _loader.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.table)),
        body: Column(
          children: [
            AdminSearchField(onSearch: (q) {
              _q = q;
              _go(0);
            }),
            Expanded(
              child: AdminLoader<Map<String, dynamic>>(
                key: _loader,
                load: () =>
                    widget.service.rows(widget.table, offset: _offset, q: _q),
                builder: (context, r, reload) {
                  final cols = (r['columns'] as List).cast<String>();
                  final rows = (r['rows'] as List).cast<Map>();
                  final total = r['total'] as int? ?? 0;
                  return ListView(
                    children: [
                      for (final row in rows)
                        ListTile(
                          dense: true,
                          title: Text(
                            cols
                                .skip(1)
                                .take(3)
                                .map((c) => '${row[c] ?? '∅'}')
                                .join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('#${row['_rowid']}'),
                          onTap: () async {
                            await Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => AdminRowPage(
                                    service: widget.service,
                                    table: widget.table,
                                    rowid: row['_rowid'] as int,
                                    readOnly: widget.readOnly)));
                            reload();
                          },
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.chevron_left),
                            onPressed: _offset == 0
                                ? null
                                : () => _go(_offset - _page),
                          ),
                          Flexible(
                            child: Text(
                              total == 0
                                  ? '0'
                                  : '${_offset + 1}–${_offset + rows.length} / $total',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.chevron_right),
                            onPressed: _offset + rows.length >= total
                                ? null
                                : () => _go(_offset + _page),
                          ),
                        ],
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

class AdminRowPage extends StatefulWidget {
  const AdminRowPage({
    super.key,
    required this.service,
    required this.table,
    required this.rowid,
    this.readOnly = false,
  });
  final AdminService service;
  final String table;
  final int rowid;
  final bool readOnly;

  @override
  State<AdminRowPage> createState() => _AdminRowPageState();
}

class _AdminRowPageState extends State<AdminRowPage> {
  final _loader = GlobalKey<AdminLoaderState<Map<String, dynamic>>>();

  /// 文字轉返原本類型：數字就數字，「∅」= NULL。
  static Object? _parse(String v, Object? old) {
    if (v == '∅') return null;
    if (old is int) return int.tryParse(v) ?? v;
    if (old is double) return double.tryParse(v) ?? v;
    return v;
  }

  Future<void> _edit(String col, Object? old) async {
    final ctl = TextEditingController(text: old == null ? '∅' : '$old');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(col),
        content: TextField(
          key: const Key('admin-cell-field'),
          controller: ctl,
          maxLines: null,
          autofocus: true,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              key: const Key('admin-cell-save'),
              onPressed: () => Navigator.pop(ctx, ctl.text),
              child: const Text('儲存')),
        ],
      ),
    );
    if (v == null || !mounted) return;
    if (!await confirmDanger(context, '改 $col？', action: '改')) return;
    if (!mounted) return;
    if (await runAdmin(
        context,
        () => widget.service
            .updateRow(widget.table, widget.rowid, {col: _parse(v, old)}),
        done: '已儲存')) {
      _loader.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('${widget.table} #${widget.rowid}')),
        body: AdminLoader<Map<String, dynamic>>(
          key: _loader,
          load: () => widget.service.row(widget.table, widget.rowid),
          builder: (context, row, _) => ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              for (final e in row.entries.where((e) => e.key != '_rowid'))
                ListTile(
                  dense: true,
                  title:
                      Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: SelectableText('${e.value ?? '∅'}'),
                  trailing: widget.readOnly || e.value == _redacted
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _edit(e.key, e.value),
                        ),
                ),
              if (!widget.readOnly)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: BusyButton(
                    key: const Key('admin-delete-row'),
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.lacquer),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('刪除呢行'),
                    confirm: () =>
                        confirmDanger(context, '刪除呢行？', action: '刪除'),
                    onPressed: () async {
                      final nav = Navigator.of(context);
                      if (await runAdmin(
                          context,
                          () => widget.service
                              .deleteRow(widget.table, widget.rowid),
                          done: '已刪除')) {
                        nav.pop();
                      }
                    },
                  ),
                ),
            ],
          ),
        ),
      );
}

class AdminSqlPage extends StatefulWidget {
  const AdminSqlPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminSqlPage> createState() => _AdminSqlPageState();
}

class _AdminSqlPageState extends State<AdminSqlPage> {
  final _sql = TextEditingController();
  Map<String, dynamic>? _result;
  String? _error;
  String? _done;

  Future<void> _read() async {
    setState(() => _error = _done = null);
    try {
      final r = await widget.service.query(_sql.text);
      if (mounted) setState(() => _result = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  String? _word;

  /// 打字確認（喺轉圈之前）。
  Future<bool> _confirmWrite() async {
    setState(() => _error = _done = null);
    _word = await typedConfirm(context, adminSqlConfirmText);
    return _word != null;
  }

  Future<void> _write() async {
    final word = _word;
    if (word == null) return;
    try {
      final r = await widget.service.execute(_sql.text, word);
      if (mounted) {
        setState(() {
          _result = null;
          _done = '已執行：${r['changes']} 行 · 備份 ${r['backup']}';
        });
      }
    } on AdminReauthCanceled {
      return;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final cols = (r?['columns'] as List?)?.cast<String>() ?? const [];
    final rows = (r?['rows'] as List?)?.cast<List>() ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('SQL')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const Key('admin-sql-field'),
            controller: _sql,
            minLines: 3,
            maxLines: 8,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: const InputDecoration(labelText: 'SQL'),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            BusyButton(
              key: const Key('admin-sql-read'),
              icon: const Icon(Icons.play_arrow),
              label: const Text('查詢'),
              onPressed: _read,
            ),
            BusyButton(
              key: const Key('admin-sql-write'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.lacquer),
              icon: const Icon(Icons.warning_amber),
              label: const Text('寫入'),
              confirm: _confirmWrite,
              onPressed: _write,
            ),
          ]),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child:
                  Text(_error!, style: const TextStyle(color: AppColors.loss)),
            ),
          if (_done != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_done!),
            ),
          if (r != null) ...[
            const SizedBox(height: 12),
            Text('${rows.length} 行${r['truncated'] == true ? '（已截）' : ''}'),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: [for (final c in cols) DataColumn(label: Text(c))],
                rows: [
                  for (final row in rows)
                    DataRow(cells: [
                      for (final v in row)
                        DataCell(ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: Text('${v ?? '∅'}',
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                        )),
                    ]),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class AdminBackupsPage extends StatefulWidget {
  const AdminBackupsPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminBackupsPage> createState() => _AdminBackupsPageState();
}

class _AdminBackupsPageState extends State<AdminBackupsPage> {
  final _loader = GlobalKey<AdminLoaderState<List<Map<String, dynamic>>>>();

  Future<void> _download(String name) async {
    await runAdmin(context, () async {
      final bytes = await widget.service.downloadBackup(name);
      await saveDownloadedFile(name, bytes);
    }, done: '已下載');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('備份')),
        body: AdminLoader<List<Map<String, dynamic>>>(
          key: _loader,
          load: widget.service.backups,
          builder: (context, list, reload) => ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: BusyButton(
                  key: const Key('admin-backup-now'),
                  icon: const Icon(Icons.backup),
                  label: const Text('即刻備份'),
                  onPressed: () async {
                    if (await runAdmin(context, widget.service.createBackup,
                        done: '已備份')) {
                      reload();
                    }
                  },
                ),
              ),
              if (list.isEmpty) const ListTile(title: Text('未有備份')),
              for (final b in list)
                ListTile(
                  title: Text('${b['name']}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      '${fmtBytes(b['bytes'])} · ${fmtAdminTime(b['at'])}'),
                  trailing: BusyIconButton(
                    icon: const Icon(Icons.download),
                    onPressed: () => _download(b['name'] as String),
                  ),
                ),
            ],
          ),
        ),
      );
}
