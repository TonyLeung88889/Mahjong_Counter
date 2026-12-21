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
