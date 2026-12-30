import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import '../../billing/entitlement_service.dart';
import 'admin_common.dart';

/// 一鍵開關全站 Premium 要求（關閉後一般用戶免 Premium 即可用所有非管理員功能）。
class PremiumRequiredToggleCard extends StatefulWidget {
  const PremiumRequiredToggleCard({
    super.key,
    required this.service,
    required this.value,
    this.onChanged,
  });

  final AdminService service;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  State<PremiumRequiredToggleCard> createState() =>
      _PremiumRequiredToggleCardState();
}

class _PremiumRequiredToggleCardState extends State<PremiumRequiredToggleCard> {
  late bool _value = widget.value;
  bool _busy = false;

  @override
  void didUpdateWidget(covariant PremiumRequiredToggleCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_busy) {
      _value = widget.value;
    }
  }

  Future<void> _toggle(bool next) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.service.setPremiumRequired(next);
      if (!mounted) return;
      setState(() => _value = updated);
      widget.onChanged?.call(updated);
      // 同步刷新本機 Premium 狀態，確保目前畫面即時生效
      PremiumScope.maybeOf(context)?.refresh();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            updated
                ? '已開啟 Premium 要求'
                : '已關閉 Premium 要求：所有非管理員功能免費開放',
          ),
        ),
      );
    } on AdminReauthCanceled {
      // 取消再驗證
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('更新失敗：$e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: SwitchListTile(
        key: const Key('admin-premium-required-switch'),
        secondary: Icon(
          _value ? Icons.lock_outline : Icons.lock_open_outlined,
          color: _value ? null : Theme.of(context).colorScheme.primary,
        ),
        title: const Text(
          '要求 Premium 訂閱',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          _value
              ? '已開啟：網上功能需要 Premium（不含管理後台）'
              : '已關閉：所有用戶免 Premium 可用全部功能（不含管理後台）',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        value: _value,
        onChanged: _busy ? null : _toggle,
      ),
    );
  }
}

class AdminOverviewPage extends StatefulWidget {
  const AdminOverviewPage({super.key, required this.service});
  final AdminService service;

  @override
  State<AdminOverviewPage> createState() => _AdminOverviewPageState();
}

class _AdminOverviewPageState extends State<AdminOverviewPage> {
  bool? _premiumRequiredOverride;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('總覽')),
        body: AdminLoader<Map<String, dynamic>>(
          load: () async {
            _premiumRequiredOverride = null;
            return widget.service.overview();
          },
          builder: (context, o, _) {
            final h = (o['health'] as Map?) ?? const {};
            final b = (o['backlog'] as Map?) ?? const {};
            String yes(Object? v) => v == true ? '✓' : '✗';
            final up = (h['uptimeSeconds'] as int? ?? 0) ~/ 3600;
            final premiumRequired =
                _premiumRequiredOverride ?? (o['premiumRequired'] == true);
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                PremiumRequiredToggleCard(
                  service: widget.service,
                  value: premiumRequired,
                  onChanged: (v) =>
                      setState(() => _premiumRequiredOverride = v),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, c) {
                    final w = (c.maxWidth - 8) / 2;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (label, v) in [
                          ('用戶', o['users']),
                          ('已驗證', o['verified']),
                          ('Premium', o['premium']),
                          ('圈子', o['groups']),
                          ('進行中牌局', o['liveGames']),
                          ('今日牌局', o['gamesToday']),
                          ('停用', o['disabled']),
                        ])
                          SizedBox(width: w, child: StatTile(label, '$v')),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                Text('伺服器', style: Theme.of(context).textTheme.titleMedium),
                InfoRow('狀態', h['ok'] == true ? '正常' : '有問題'),
                InfoRow('運行', '$up 小時'),
                InfoRow('資料庫', fmtBytes(h['dbBytes'])),
                InfoRow('SQLite', '${h['sqlite'] ?? '—'}'),
                InfoRow('寄信', yes(h['mail'])),
                InfoRow('Google Play', yes(h['playStore'])),
                InfoRow('App Store', yes(h['appStore'])),
                InfoRow('要訂閱', premiumRequired ? '要' : '免費開放'),
                const SizedBox(height: 12),
                Text('積壓', style: Theme.of(context).textTheme.titleMedium),
                InfoRow('過時座位', '${b['staleLiveSeats']}'),
                InfoRow('等驗證碼', '${b['pendingCodes']}'),
                InfoRow('已刪牌局', '${b['deletedSessions']}'),
              ],
            );
          },
        ),
      );
}
