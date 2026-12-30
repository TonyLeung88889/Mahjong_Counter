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
    final hasPending = sync.pending > 0;
    return Semantics(
      button: true,
      label: '$label，撳一下即刻同步',
      child: ActionChip(
        key: const Key('sync-chip'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        backgroundColor: hasPending
            ? AppColors.lacquer.withValues(alpha: 0.12)
            : Colors.white,
        side: BorderSide(
          color: hasPending
              ? AppColors.lacquer
              : AppColors.felt.withValues(alpha: 0.5),
          width: hasPending ? 1.4 : 1.2,
        ),
        avatar: syncing
            ? const SizedBox.square(
                key: busySpinnerKey,
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                icon,
                size: 16,
                color: hasPending ? AppColors.lacquer : AppColors.felt,
              ),
        label: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            color: hasPending ? AppColors.lacquerDark : AppColors.ink,
            fontWeight: FontWeight.w700,
          ),
        ),
        tooltip: '同步',
        onPressed: syncing
            ? null
            : () async {
                HapticFeedback.selectionClick();
                await sync.syncNow();
                if (!context.mounted) return;
                final messenger = ScaffoldMessenger.maybeOf(context);
                if (messenger == null) return;
                messenger.hideCurrentSnackBar();
                if (sync.pending == 0 && sync.state == SyncState.idle) {
                  messenger.showSnackBar(
                    const SnackBar(
                      behavior: SnackBarBehavior.floating,
                      content: Text('已同步完成 ✓'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                } else if (sync.lastError != null) {
                  messenger.showSnackBar(
                    SnackBar(
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 4),
                      content: Text(
                        sync.pending > 0
                            ? '未同步 ${sync.pending}：${sync.lastError}'
                            : sync.lastError!,
                      ),
                      action: SnackBarAction(
                        label: '重試',
                        onPressed: () => sync.syncNow(),
                      ),
                    ),
                  );
                } else if (sync.pending > 0) {
                  messenger.showSnackBar(
                    SnackBar(
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 4),
                      content: Text('仍有 ${sync.pending} 項待同步，稍後會自動重試'),
                    ),
                  );
                }
              },
      ),
    );
  }
}
