import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../widgets/csv_export_sheet.dart';
import '../stats/csv_export.dart';
import '../stats/session_stats.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/format.dart';
import '../widgets/mode_filter_bar.dart';
import '../widgets/ui.dart';
import 'friend_profile_screen.dart';

/// 輸俾每個朋友幾多錢：以場計，金額由每鋪實際邊個俾錢邊個推算。
class FriendBalancesScreen extends StatefulWidget {
  const FriendBalancesScreen({
    super.key,
    required this.repo,
    required this.api,
    this.initialMode = ModeFilter.all,
  });

  final GameRepository repo;
  final ApiClient api;
  final ModeFilter initialMode;

  @override
  State<FriendBalancesScreen> createState() => _FriendBalancesScreenState();
}

class _FriendBalancesScreenState extends State<FriendBalancesScreen> {
  bool _loading = true;
  String? _meId;
  List<SessionRecord> _records = [];
  late ModeFilter _mode = widget.initialMode;
  List<FriendBalance> get _rows => _meId == null
      ? const []
      : friendBalances(_meId!, filterByMode(_records, _mode));
  Map<String, Uint8List> _avatars = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final data = await loadMyRecords(widget.repo, widget.api);
    final rows = data.meId == null
        ? <FriendBalance>[]
        : friendBalances(data.meId!, data.records);
    // 頭像按全部牌友攞，轉篩選唔使再讀
    final avatars = await widget.repo.avatarsFor(rows.map((r) => r.otherId));
    if (!mounted) return;
    setState(() {
      _meId = data.meId;
      _records = data.records;
      _avatars = avatars;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final lost =
        _rows.where((r) => r.net < 0).fold<num>(0, (s, r) => s + r.net);
    final won = _rows.where((r) => r.net > 0).fold<num>(0, (s, r) => s + r.net);
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('同朋友嘅輸贏'),
        actions: [
          if (!_loading && _rows.isNotEmpty)
            IconButton(
              key: const Key('export-friends-csv'),
              tooltip: '匯出好友 CSV',
              icon: const Icon(Icons.download_outlined),
              onPressed: () => exportCsvWithPreview(
                context,
                filename: '麻雀好友輸贏.csv',
                csv: friendBalancesToCsv(_rows),
                toastLabel: '已匯出好友 CSV',
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
              children: [
                ModeFilterBar(
                  value: _mode,
                  onChanged: (m) => setState(() => _mode = m),
                ),
                const SizedBox(height: 12),
                if (_meId == null || _rows.isEmpty)
                  const PaperCard(child: Text('未有已找數嘅牌局'))
                else ...[
                  PaperCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: _Total(label: '你總共輸咗俾人', value: lost),
                        ),
                        Expanded(
                          child: _Total(label: '你總共贏人', value: won),
                        ),
                        Expanded(
                          child: _Total(label: '對數淨額', value: lost + won),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  ...(() {
                    final nameCounts = <String, int>{};
                    for (final row in _rows) {
                      nameCounts[row.name] = (nameCounts[row.name] ?? 0) + 1;
                    }
                    return [
                      for (final r in _rows)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: PaperCard(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            onTap: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => FriendProfileScreen(
                                    repo: widget.repo,
                                    api: widget.api,
                                    otherId: r.otherId,
                                    name: r.name,
                                  ),
                                ),
                              );
                              await _load();
                            },
                            child: Row(
                              children: [
                                PlayerAvatar(
                                  name: r.name,
                                  bytes: _avatars[r.otherId],
                                  size: 44,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (nameCounts[r.name] ?? 0) > 1 &&
                                                r.latestSessionTitle != null
                                            ? '${r.name}（${r.latestSessionTitle}）'
                                            : r.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16,
                                        ),
                                      ),
                                      Text(
                                        '已找數 · 一齊打咗 ${r.games} 場'
                                        '${r.lastPlayed == null ? '' : ' · 最近 ${fmtDate(r.lastPlayed!)}'}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0x991C140E),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            // 銀碼大都唔爆：縮細嚟塞
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      r.net < 0
                                          ? '你輸咗俾佢'
                                          : (r.net > 0 ? '佢輸咗俾你' : '兩清'),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0x991C140E),
                                      ),
                                    ),
                                    MoneyText(r.net, size: 18),
                                  ],
                                ),
                              ),
                            ),
                            const Icon(Icons.chevron_right, size: 18),
                          ],
                        ),
                      ),
                    ),
                    ];
                  })(),
                ],
              ],
            ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total({required this.label, required this.value});
  final String label;
  final num value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
        ),
        MoneyText(value, size: 18),
      ],
    );
  }
}
