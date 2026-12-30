import 'package:flutter/material.dart';

import '../theme.dart';
import 'tutorial_content.dart';

/// 全螢幕教學：Skip／Next／Done；可跳過，唔鎖死打牌。
class TutorialScreen extends StatefulWidget {
  const TutorialScreen({super.key, required this.onFinished});

  final Future<void> Function() onFinished;

  @override
  State<TutorialScreen> createState() => _TutorialScreenState();
}

class _TutorialScreenState extends State<TutorialScreen> {
  final _controller = PageController();
  int _index = 0;
  bool _finishing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _last => _index >= tutorialPages.length - 1;

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    try {
      await widget.onFinished();
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  void _next() {
    if (_last) {
      _finish();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _prev() {
    if (_index <= 0) return;
    _controller.previousPage(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  IconData _icon(String key) => switch (key) {
        'waving_hand' => Icons.waving_hand_outlined,
        'home' => Icons.home_outlined,
        'add_circle' => Icons.add_circle_outline,
        'style' => Icons.style_outlined,
        'event_seat' => Icons.event_seat_outlined,
        'edit_note' => Icons.edit_note,
        'receipt_long' => Icons.receipt_long_outlined,
        'payments' => Icons.payments_outlined,
        'balance' => Icons.balance_outlined,
        'bar_chart' => Icons.bar_chart_outlined,
        'manage_accounts' => Icons.manage_accounts_outlined,
        'workspace_premium' => Icons.workspace_premium_outlined,
        'group' => Icons.group_outlined,
        'sensors' => Icons.sensors_outlined,
        'cloud_sync' => Icons.cloud_sync_outlined,
        'folder_shared' => Icons.folder_shared_outlined,
        'devices' => Icons.devices_outlined,
        'check_circle' => Icons.check_circle_outline,
        _ => Icons.help_outline,
      };

  @override
  Widget build(BuildContext context) {
    final pages = tutorialPages;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Row(
                children: [
                  TextButton(
                    key: const Key('tutorial-skip'),
                    onPressed: _finishing ? null : _finish,
                    child: const Text('跳過'),
                  ),
                  const Spacer(),
                  Text(
                    '${_index + 1}／${pages.length}',
                    style: const TextStyle(color: Color(0x991C140E)),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                key: const Key('tutorial-pager'),
                controller: _controller,
                itemCount: pages.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) {
                  final p = pages[i];
                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(28, 8, 28, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 8),
                        Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: AppColors.goldSoft,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Icon(
                            _icon(p.icon),
                            size: 34,
                            color: AppColors.lacquerDark,
                          ),
                        ),
                        const SizedBox(height: 22),
                        Text(
                          p.title,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          p.body,
                          style: const TextStyle(
                            fontSize: 15.5,
                            height: 1.55,
                            color: Color(0xE01C140E),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < pages.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            width: i == _index ? 14 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: i == _index
                                  ? AppColors.lacquer
                                  : const Color(0x331C140E),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (_index > 0) ...[
                        OutlinedButton(
                          key: const Key('tutorial-prev'),
                          onPressed: _finishing ? null : _prev,
                          child: const Text('上一步'),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: FilledButton(
                          key: const Key('tutorial-next'),
                          onPressed: _finishing ? null : _next,
                          child: Text(_last ? '完成' : '下一步'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    appVersionLabel,
                    key: Key('tutorial-version'),
                    style: TextStyle(
                      fontSize: 11,
                      color: Color(0x551C140E),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
