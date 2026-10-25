import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import '../../net/api_client.dart';
import '../../theme.dart';
import '../../widgets/format.dart';

/// 時間（本機時區）。
String fmtAdminTime(Object? ms) {
  if (ms is! int) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${fmtDate(d)} ${two(d.hour)}:${two(d.minute)}';
}

String fmtBytes(Object? n) {
  if (n is! int) return '—';
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
}

String prettyJson(Object? v) => const JsonEncoder.withIndent('  ').convert(v);

/// 再輸入密碼（敏感操作）。
Future<String?> askAdminPassword(BuildContext context) {
  final ctl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('再輸入密碼'),
      content: TextField(
        key: const Key('admin-reauth-field'),
        controller: ctl,
        obscureText: true,
        autofocus: true,
        decoration: const InputDecoration(labelText: '密碼'),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          key: const Key('admin-reauth-ok'),
          onPressed: () => Navigator.pop(ctx, ctl.text),
          child: const Text('確認'),
        ),
      ],
    ),
  );
}

/// 危險操作確認（紅色掣）。
Future<bool> confirmDanger(BuildContext context, String title,
    {String action = '確認'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      actions: [
        TextButton(
          key: const Key('danger-cancel'),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('danger-ok'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.lacquer),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

/// 要打指定字先確認（寫入 SQL）。回打咗嘅字；取消 = null。
Future<String?> typedConfirm(BuildContext context, String word) {
  final ctl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('確認執行？'),
        content: TextField(
          key: const Key('typed-confirm-field'),
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(labelText: '輸入「$word」'),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            key: const Key('typed-confirm-ok'),
            style: FilledButton.styleFrom(backgroundColor: AppColors.lacquer),
            onPressed:
                ctl.text.trim() == word ? () => Navigator.pop(ctx, word) : null,
            child: const Text('執行'),
          ),
        ],
      ),
    ),
  );
}

/// 做一個管理操作：成功顯示 [done]；出錯顯示錯誤；取消再驗證就靜靜地停。
/// 回 true = 成功。
Future<bool> runAdmin(BuildContext context, Future<void> Function() fn,
    {String done = '已完成'}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await fn();
    messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } on AdminReauthCanceled {
    return false;
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return false;
  }
}

/// 載入資料 + 錯誤重試 + 下拉更新。
class AdminLoader<T> extends StatefulWidget {
  const AdminLoader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload)
      builder;

  @override
  State<AdminLoader<T>> createState() => AdminLoaderState<T>();
}

class AdminLoaderState<T> extends State<AdminLoader<T>> {
  late Future<T> _future = widget.load();

  void reload() {
    if (!mounted) return;
    setState(() {
      _future = widget.load();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            final e = snap.error;
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(e is ApiException ? e.message : '載入失敗'),
                  TextButton(onPressed: reload, child: const Text('再試')),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => reload(),
            child: widget.builder(context, snap.data as T, reload),
          );
        },
      );
}

/// 一行「標籤：值」。
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 88,
              child: Text(label,
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ),
            Expanded(child: SelectableText(value)),
          ],
        ),
      );
}

/// 數字卡（總覽）。
class StatTile extends StatelessWidget {
  const StatTile(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value,
                  style: Theme.of(context).textTheme.headlineSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      );
}

/// 搜尋框（打完撳 Enter）。
class AdminSearchField extends StatelessWidget {
  const AdminSearchField(
      {super.key, required this.onSearch, this.label = '搜尋'});
  final ValueChanged<String> onSearch;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: TextField(
          key: const Key('admin-search'),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: label,
            prefixIcon: const Icon(Icons.search),
            isDense: true,
          ),
          onSubmitted: (v) => onSearch(v.trim()),
        ),
      );
}
