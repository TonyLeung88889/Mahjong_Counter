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

enum _BalancePeriodMode { all, yearly, monthly }

class _FriendBalancesScreenState extends State<FriendBalancesScreen> {
  bool _loading = true;
  String? _meId;
  List<SessionRecord> _records = [];
  late ModeFilter _mode = widget.initialMode;
  _BalancePeriodMode _periodMode = _BalancePeriodMode.all;
  int? _selectedYear;
  int? _selectedMonth;

  List<SessionRecord> get _modeRecords => filterByMode(_records, _mode);

  List<int> get _availableYears {
    if (_meId == null) return const [];
    final ys = <int>{};
    for (final r in _modeRecords) {
      if (r.includes(_meId!)) ys.add(r.startedAt.toLocal().year);
    }
    return ys.toList()..sort((a, b) => b.compareTo(a));
  }

  List<int> _availableMonthsFor(int year) {
    if (_meId == null) return const [];
    final ms = <int>{};
    for (final r in _modeRecords) {
      if (!r.includes(_meId!)) continue;
      final d = r.startedAt.toLocal();
      if (d.year == year) ms.add(d.month);
    }
    return ms.toList()..sort((a, b) => b.compareTo(a));
  }

  List<SessionRecord> get _scopedRecords {
    final base = _modeRecords;
    return switch (_periodMode) {
      _BalancePeriodMode.all => base,
      _BalancePeriodMode.yearly => filterByPeriod(base, year: _selectedYear),
      _BalancePeriodMode.monthly => filterByPeriod(
          base,
          year: _selectedYear,
          month: _selectedMonth,
        ),
    };
  }

  List<FriendBalance> get _rows => _meId == null
      ? const []
      : friendBalances(_meId!, _scopedRecords);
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

  void _switchPeriodMode(_BalancePeriodMode next) {
    setState(() {
      _periodMode = next;
      final years = _availableYears;
      if (next == _BalancePeriodMode.all) {
        _selectedYear = null;
        _selectedMonth = null;
      } else if (next == _BalancePeriodMode.yearly) {
        _selectedMonth = null;
        if (_selectedYear == null || !years.contains(_selectedYear)) {
          _selectedYear = years.isNotEmpty ? years.first : null;
        }
      } else {
        if (_selectedYear == null || !years.contains(_selectedYear)) {
          _selectedYear = years.isNotEmpty ? years.first : null;
        }
        final months = _selectedYear == null
            ? const <int>[]
            : _availableMonthsFor(_selectedYear!);
        if (_selectedMonth == null || !months.contains(_selectedMonth)) {
          _selectedMonth = months.isNotEmpty ? months.first : null;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final lostRows = _rows.where((r) => r.net < 0);
    final wonRows = _rows.where((r) => r.net > 0);
    final lostCount = lostRows.length;
    final wonCount = wonRows.length;
    final lost = lostRows.fold<num>(0, (s, r) => s + r.net);
    final won = wonRows.fold<num>(0, (s, r) => s + r.net);
    final years = _availableYears;
    final months = _selectedYear == null
        ? const <int>[]
        : _availableMonthsFor(_selectedYear!);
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
                  onChanged: (m) => setState(() {
                    _mode = m;
                    if (_periodMode != _BalancePeriodMode.all) {
                      _switchPeriodMode(_periodMode);
                    }
                  }),
                ),
                const SizedBox(height: 10),
                SegmentedButton<_BalancePeriodMode>(
                  key: const Key('friend-balances-period-mode'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: _BalancePeriodMode.all,
                      label: Text('全部'),
                    ),
                    ButtonSegment(
                      value: _BalancePeriodMode.yearly,
                      label: Text('每年'),
                    ),
                    ButtonSegment(
                      value: _BalancePeriodMode.monthly,
                      label: Text('每年每月'),
                    ),
                  ],
                  selected: {_periodMode},
                  onSelectionChanged: (s) => _switchPeriodMode(s.first),
                ),
                if (_periodMode != _BalancePeriodMode.all &&
                    years.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final y in years)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('$y年'),
                              selected: _selectedYear == y,
                              onSelected: (_) => setState(() {
                                _selectedYear = y;
                                if (_periodMode == _BalancePeriodMode.monthly) {
                                  final ms = _availableMonthsFor(y);
                                  _selectedMonth =
                                      ms.isNotEmpty ? ms.first : null;
                                }
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (_periodMode == _BalancePeriodMode.monthly &&
                    months.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final m in months)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('$m月'),
                              selected: _selectedMonth == m,
                              onSelected: (_) =>
                                  setState(() => _selectedMonth = m),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (_meId == null || _rows.isEmpty)
                  const PaperCard(child: Text('未有已找數嘅牌局'))
                else ...[
                  PaperCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                '按牌友累計淨額統計',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xB31C140E),
                                ),
                              ),
                            ),
                            IconButton(
                              key: const Key('friend-balances-help'),
                              tooltip: '點樣計',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                              icon: const Icon(Icons.help_outline, size: 18),
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('頂部總數點樣計？'),
                                  content: const Text(
                                    '每場先按贏家佔該場總贏嘅比例分拆各牌友之間嘅輸贏，'
                                    '再將你同每個牌友打過嘅所有場加總成「累計淨額」。\n\n'
                                    '・淨輸俾人：下方名單入面，累計淨額為負數嘅牌友合計。\n'
                                    '・淨贏緊人：下方名單入面，累計淨額為正數嘅牌友合計。\n\n'
                                    '呢度係按「人頭累計淨額」分開加總，唔係逐場累計；'
                                    '就算單場贏過錢，只要對每個牌友累計都係負數，「淨贏緊人」就會顯示 \$0。',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      child: const Text('知道'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Expanded(
                              child: _Total(
                                label: '淨輸俾人（$lostCount人）',
                                value: lost,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _Total(
                                label: '淨贏緊人（$wonCount人）',
                                value: won,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: _Total(label: '總淨額', value: lost + won),
                            ),
                          ],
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
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            maxLines: 1,
            style: const TextStyle(fontSize: 12, color: Color(0x991C140E)),
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: MoneyText(value, size: 18),
        ),
      ],
    );
  }
}
