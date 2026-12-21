import 'package:flutter/material.dart';

import '../theme.dart';

const deleteGameTitle = '刪除牌局？';

/// 刪除牌局確認（危險樣式）。撳「刪除」先回 true。
Future<bool> confirmDeleteGame(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text(deleteGameTitle),
      content: const Text('刪除後呢場牌局會由本機同雲端移除，相關帳目亦會一併重算，無法復原。'),
      actions: [
        TextButton(
          key: const Key('cancel-delete-game'),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('confirm-delete-game'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.lacquer),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('刪除'),
        ),
      ],
    ),
  );
  return ok == true;
}
