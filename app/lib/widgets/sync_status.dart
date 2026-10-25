import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../sync/sync_controller.dart';
import '../theme.dart';
import 'busy_button.dart';

/// 狀態字：已同步 ✓／同步中…／離線（本機）。伺服器斷咗時自動行本機。
(IconData, String) syncStatusLabel(SyncState state, int pending) =>
    switch (state) {
      SyncState.syncing => (Icons.sync, '同步中…'),
      SyncState.offline => (
          Icons.cloud_off,
          pending > 0 ? '離線（本機）· 未同步 $pending' : '離線（本機）',
        ),
      _ => pending > 0
          ? (Icons.cloud_upload_outlined, '未同步 $pending')
          : (Icons.cloud_done_outlined, '已同步 ✓'),
    };

/// 細細粒嘅自動同步狀態；撳一下即刻同步（後備，平時唔使撳）。
/// 本機模式／未登入時唔顯示。
class SyncStatusChip extends StatelessWidget {
  const SyncStatusChip({super.key});

  @override
  Widget build(BuildContext context) {
    final sync = SyncScope.maybeOf(context);
    if (sync == null || sync.state == SyncState.disabled) {
      return const SizedBox.shrink();
    }
    final (icon, label) = syncStatusLabel(sync.state, sync.pending);
    final syncing = sync.state == SyncState.syncing;
    return Semantics(
      button: true,
      label: '$label，撳一下即刻同步',
      child: ActionChip(
        key: const Key('sync-chip'),
        visualDensity: VisualDensity.compact,
        avatar: syncing
            ? const SizedBox.square(
                key: busySpinnerKey,
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon, size: 16, color: AppColors.felt),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        tooltip: '同步',
        onPressed: syncing
            ? null
            : () {
                HapticFeedback.selectionClick();
                sync.syncNow();
              },
      ),
    );
  }
}
