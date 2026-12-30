import 'package:flutter/material.dart';

import '../state/game_controller.dart';
import '../sync/sync_controller.dart';

/// 枱主改牌局名（進行中同已找數都可以改，改完會排隊同步上雲）。
Future<bool> showRenameSessionDialog(
  BuildContext context,
  GameController game,
) async {
  if (game.readOnly) return false;
  final ctrl = TextEditingController(text: game.session.title);
  final next = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('改局名'),
      content: TextField(
        key: const Key('rename-session-input'),
        controller: ctrl,
        autofocus: true,
        maxLength: 40,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(
          hintText: '輸入新局名',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (v) {
          final trimmed = v.trim();
          if (trimmed.isNotEmpty) Navigator.pop(ctx, trimmed);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('confirm-rename-session'),
          onPressed: () {
            final trimmed = ctrl.text.trim();
            if (trimmed.isEmpty) return;
            Navigator.pop(ctx, trimmed);
          },
          child: const Text('儲存'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  if (next == null || !context.mounted) return false;
  final changed = await game.renameTitle(next);
  if (changed && context.mounted) {
    SyncScope.read(context)?.kick().ignore();
  }
  return changed;
}

/// 改單局日期（方便通宵局歸入另一日全日局；唔改分數、鋪數或對帳金額）。
Future<bool> showEditSessionDateDialog(
  BuildContext context, {
  required GameController? game,
  String? sessionId,
  DateTime? initialDate,
  VoidCallback? onChanged,
}) async {
  if (game != null && game.readOnly) return false;
  final current = initialDate ?? game?.session.startedAt ?? DateTime.now();
  final picked = await showDatePicker(
    context: context,
    initialDate: current,
    firstDate: DateTime(2020),
    lastDate: DateTime.now().add(const Duration(days: 365)),
    helpText: '更改牌局日期',
    cancelText: '取消',
    confirmText: '確定',
    fieldLabelText: '日期',
  );
  if (picked == null || !context.mounted) return false;
  final next = DateTime(
    picked.year,
    picked.month,
    picked.day,
    current.hour,
    current.minute,
    current.second,
  );
  if (game != null) {
    await game.updateDate(next);
  } else if (sessionId != null) {
    // 呼叫端自己負責 repo 呼叫；如傳入 game 就直接處理。
    return false;
  }
  if (context.mounted) {
    SyncScope.read(context)?.kick().ignore();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已將日期改為 ${next.year}/${next.month}/${next.day}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
  onChanged?.call();
  return true;
}
