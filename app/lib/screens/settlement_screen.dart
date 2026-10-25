import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../sync/sync_controller.dart';
import '../main.dart';
import '../widgets/avatar.dart';
import '../widgets/busy_button.dart';

class SettlementScreen extends StatelessWidget {
  const SettlementScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final game = GameScope.of(context);
    final transfers = game.settlement();
    final standings = game.standings.values.toList()
      ..sort((a, b) => b.net.compareTo(a.net));
    final text = game.settlementText();

    String name(String id) => game.session.playerById(id).name;
    final seated = game.players.map((p) => p.id).toSet();
    String? role(String id) {
      if (!seated.contains(id)) {
        final out = game.swaps.lastWhere((w) => w.outgoing.id == id);
        return '第${out.afterHand}鋪後離場';
      }
      final into = game.session.swapInto(id);
      return into == null
          ? null
          : '第${into.afterHand}鋪後入替 ${into.outgoing.name}';
    }

    return Scaffold(
      appBar: AppBar(title: const Text('找數')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text('淨勝負', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final s in standings)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: PlayerAvatar(
                name: s.player.name,
                bytes: game.avatars[s.player.id],
                size: 36,
              ),
              title: Text(s.player.name),
              subtitle: Text(
                [
                  '糊 ${s.hu}  ·  銃 ${s.chong}  ·  摸 ${s.zimo}',
                  if (role(s.player.id) != null) role(s.player.id)!,
                ].join('\n'),
              ),
              trailing: Text(
                s.net >= 0 ? '+\$${s.net}' : '-\$${s.net.abs()}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: s.net >= 0
                      ? const Color(0xFF1B7A4A)
                      : const Color(0xFFB42318),
                ),
              ),
            ),
          const Divider(height: 32),
          Text('精簡轉帳（最少筆數）', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (transfers.isEmpty)
            const Text('打和，冇人要轉帳。')
          else
            for (final t in transfers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.south_east),
                title: Text('${name(t.fromId)} → ${name(t.toId)}'),
                trailing: Text('\$${t.amount}'),
              ),
          const SizedBox(height: 16),
          if (!game.locked)
            BusyButton(
              key: const Key('confirm-settle'),
              onPressed: () async {
                try {
                  await game.markSettled();
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('找數失敗：$e')),
                    );
                  }
                  return;
                }
                // 已寫入本機；有伺服器就背景上傳（離線會排隊）
                if (context.mounted) SyncScope.read(context)?.kick().ignore();
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('已鎖定並寫入對帳')));
                }
              },
              label: const Text('確認找數並寫入對帳'),
            )
          else
            const Text('已找數'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已複製找數，可貼去 WhatsApp')),
                );
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('複製找數'),
          ),
          const SizedBox(height: 16),
          SelectableText(text),
        ],
      ),
    );
  }
}
