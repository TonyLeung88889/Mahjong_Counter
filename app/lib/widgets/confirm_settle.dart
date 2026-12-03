import 'package:flutter/material.dart';

const confirmSettleTitle = '確認找數？';
const confirmSettleBody = '確認後會鎖定本場並寫入對帳，不可還原。';

/// 找數二次確認（FE-T3）。撳「確認找數」先回 true。
Future<bool> confirmSettle(
  BuildContext context, {
  bool adjusted = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('confirm-settle-dialog'),
      title: const Text(confirmSettleTitle),
      content: Text(
        adjusted ? '已套用金額調整。$confirmSettleBody' : confirmSettleBody,
      ),
      actions: [
        TextButton(
          key: const Key('cancel-confirm-settle'),
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('confirm-settle-ok'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(adjusted ? '確認調整並找數' : '確認找數'),
        ),
      ],
    ),
  );
  return ok == true;
}
