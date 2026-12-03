import 'package:flutter/material.dart';

import '../../admin/admin_service.dart';
import 'admin_common.dart';

class AdminOverviewPage extends StatelessWidget {
  const AdminOverviewPage({super.key, required this.service});
  final AdminService service;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('總覽')),
        body: AdminLoader<Map<String, dynamic>>(
          load: service.overview,
          builder: (context, o, _) {
            final h = (o['health'] as Map?) ?? const {};
            final b = (o['backlog'] as Map?) ?? const {};
            String yes(Object? v) => v == true ? '✓' : '✗';
            final up = (h['uptimeSeconds'] as int? ?? 0) ~/ 3600;
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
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
                InfoRow('要訂閱', o['premiumRequired'] == true ? '要' : '免費開放'),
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
