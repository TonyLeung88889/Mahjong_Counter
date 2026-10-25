import 'package:flutter/material.dart';

import '../net/api_client.dart';
import '../net/server_targets.dart';
import '../theme.dart';
import 'busy_button.dart';

/// 揀／自訂伺服器：只喺 debug build 顯示（`ServerConfig.allowCustom`）。
class ServerPicker extends StatelessWidget {
  const ServerPicker({
    super.key,
    required this.controller,
    required this.api,
    this.onChanged,
  });

  final TextEditingController controller;
  final ApiClient api;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    final current = controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('連去邊部伺服器', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('本機模式'),
              selected: current.isEmpty,
              onSelected: (_) async {
                controller.clear();
                await api.setBaseUrl('');
                onChanged?.call();
              },
            ),
            for (final t in [
              if (api.server.defaultUrl.isNotEmpty)
                ServerTarget(
                  id: 'built-in',
                  label: '內置伺服器',
                  url: api.server.defaultUrl,
                ),
              ...devServerTargets,
            ])
              ChoiceChip(
                label: Text(t.label),
                selected: current == t.url,
                onSelected: (_) {
                  controller.text = t.url;
                  onChanged?.call();
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: '伺服器地址'),
          onChanged: (_) => onChanged?.call(),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: BusyButton(
            kind: BusyKind.text,
            onPressed: () async {
              await api.setBaseUrl(controller.text.trim());
              if (!api.hasServer) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已轉本機模式')),
                );
                onChanged?.call();
                return;
              }
              final ok = await api.ping();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    ok ? '連到 ${api.baseUrl}' : '連唔到 ${api.baseUrl}',
                  ),
                  backgroundColor: ok ? AppColors.felt : AppColors.lacquer,
                ),
              );
            },
            label: const Text('試連接'),
          ),
        ),
      ],
    );
  }
}
