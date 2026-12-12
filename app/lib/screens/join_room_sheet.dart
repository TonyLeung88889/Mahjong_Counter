import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../widgets/premium_lock.dart';
import 'live_game_screen.dart';

/// 用房間碼入進行中牌局（Premium 網上功能）。
Future<void> showJoinRoomSheet(
  BuildContext context, {
  required ApiClient api,
  GameRepository? repo,
}) async {
  if (!await ensureOnlineFeature(context, api)) return;
  if (!context.mounted) return;
  final code = await showDialog<String>(
    context: context,
    builder: (ctx) => const _JoinRoomDialog(),
  );
  if (code == null || code.isEmpty || !context.mounted) return;
  try {
    final res = await api.joinByCode(code);
    final id = res['id'] as String?;
    if (id == null) throw ApiException('入房失敗');
    final jc = res['joinCode'] as String?;
    if (jc != null && repo != null) await repo.saveJoinCode(id, jc);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LiveGameScreen(
          api: api,
          repo: repo,
          sessionId: id,
        ),
      ),
    );
  } on ApiException catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.message)));
  }
}

class _JoinRoomDialog extends StatefulWidget {
  const _JoinRoomDialog();

  @override
  State<_JoinRoomDialog> createState() => _JoinRoomDialogState();
}

class _JoinRoomDialogState extends State<_JoinRoomDialog> {
  final _c = TextEditingController();
  String? _error;

  static final _codeRe = RegExp(r'^[A-Z0-9]{4,8}$');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _c.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() => _error = '請輸入房間碼');
      return;
    }
    if (!_codeRe.hasMatch(code)) {
      setState(() => _error = '房間碼只接受 4–8 位英文字母或數字');
      return;
    }
    Navigator.pop(context, code);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('用房間碼入房'),
      content: TextField(
        key: const Key('join-code-field'),
        controller: _c,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: [
          LengthLimitingTextInputFormatter(16),
        ],
        decoration: InputDecoration(
          labelText: '房間碼',
          hintText: '例如 A3K7M2',
          errorText: _error,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          key: const Key('join-code-submit'),
          onPressed: _submit,
          child: const Text('入房'),
        ),
      ],
    );
  }
}
