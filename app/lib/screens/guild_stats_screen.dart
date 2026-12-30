import 'package:flutter/material.dart';

import '../data/models.dart';
import '../net/api_client.dart';
import '../theme.dart';
import '../widgets/format.dart';

enum _StatsPeriodMode { all, yearly, monthly }

/// 圈子總場數同成員輸贏金額（guild 統計；支援全部／每年／每年每月）。
class GuildStatsScreen extends StatefulWidget {
  const GuildStatsScreen({
    super.key,
    required this.api,
    required this.group,
  });
  final ApiClient api;
  final SavedGroup group;

  @override
  State<GuildStatsScreen> createState() => _GuildStatsScreenState();
}

class _GuildStatsScreenState extends State<GuildStatsScreen> {
  Map<String, dynamic>? _stats;
  String? _error;
  bool _loading = true;

  _StatsPeriodMode _mode = _StatsPeriodMode.all;
  int? _selectedYear; // null = 全部年份
  String? _selectedMonthKey; // null = 該年各月（或全部月份）

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> get _byYear =>
      (_stats?['byYear'] as List? ?? const []).cast<Map<String, dynamic>>();

  List<Map<String, dynamic>> get _byMonth =>
      (_stats?['byMonth'] as List? ?? const []).cast<Map<String, dynamic>>();

  List<int> get _availableYears {
    final years = <int>[];
    for (final y in _byYear) {
      final v = (y['year'] as num?)?.toInt();
      if (v != null && !years.contains(v)) years.add(v);
    }
    for (final m in _byMonth) {
      final v = (m['year'] as num?)?.toInt();
      if (v != null && !years.contains(v)) years.add(v);
    }
    years.sort((a, b) => b.compareTo(a));
    return years;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await widget.api.groupStats(widget.group.id);
      if (!mounted) return;
      setState(() {
        _stats = s;
        _loading = false;
        final years = _availableYears;
        if (_selectedYear != null && !years.contains(_selectedYear)) {
          _selectedYear = years.isNotEmpty ? years.first : null;
        }
        if (_selectedMonthKey != null &&
            !_byMonth.any((m) => m['key'] == _selectedMonthKey)) {
          _selectedMonthKey = null;
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  void _switchMode(_StatsPeriodMode next) {
    setState(() {
      _mode = next;
      final years = _availableYears;
      if (next == _StatsPeriodMode.yearly &&
          _selectedYear == null &&
          years.isNotEmpty) {
        _selectedYear = years.first;
      } else if (next == _StatsPeriodMode.monthly) {
        if (_selectedYear == null && years.isNotEmpty) {
          _selectedYear = years.first;
        }
        _selectedMonthKey = null;
      }
    });
  }

  Widget _buildStandingsTable(List<Map<String, dynamic>> members) {
    if (members.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Text(
          '未有已找數牌局',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0x991C140E)),
        ),
      );
    }
    return Column(
      children: [
        const Row(
          children: [
            Expanded(
              child: Text('成員', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            SizedBox(
              width: 52,
              child: Text(
                '場數',
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            SizedBox(
              width: 92,
              child: Text(
                '金額',
                textAlign: TextAlign.right,
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const Divider(height: 16),
        for (final m in members)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          (m['displayName'] as String?)?.isNotEmpty == true
                              ? m['displayName'] as String
                              : (m['username'] as String? ?? '?'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (m['isLocal'] == true) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x141C140E),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            '本機',
                            style: TextStyle(
                              fontSize: 10,
                              color: Color(0xB31C140E),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(
                  width: 52,
                  child: Text(
                    '${m['games'] ?? 0}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(color: Color(0x991C140E)),
                  ),
                ),
                SizedBox(
                  width: 92,
                  child: Text(
                    signedMoney((m['net'] as num?) ?? 0),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: ((m['net'] as num?) ?? 0) >= 0
                          ? const Color(0xFF2E7D4F)
                          : const Color(0xFFB00020),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildPeriodCard({
    required String title,
    required int games,
    required List<Map<String, dynamic>> members,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x1A1C140E)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              Text(
                '共 $games 場',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0x991C140E),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildStandingsTable(members),
        ],
      ),
    );
  }

  Widget _buildYearChips({required bool includeAllOption}) {
    final years = _availableYears;
    if (years.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        if (includeAllOption)
          ChoiceChip(
            label: const Text('全部年份'),
            selected: _selectedYear == null,
            onSelected: (_) => setState(() {
              _selectedYear = null;
              _selectedMonthKey = null;
            }),
          ),
        for (final y in years)
          ChoiceChip(
            label: Text('$y年'),
            selected: _selectedYear == y,
            onSelected: (_) => setState(() {
              _selectedYear = y;
              _selectedMonthKey = null;
            }),
          ),
      ],
    );
  }

  List<Widget> _buildYearlySection() {
    if (_byYear.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.only(top: 24),
          child: Text('未有已找數牌局', textAlign: TextAlign.center),
        ),
      ];
    }
    final rows = _selectedYear == null
        ? _byYear
        : _byYear
            .where((y) => (y['year'] as num?)?.toInt() == _selectedYear)
            .toList();
    return [
      _buildYearChips(includeAllOption: true),
      const SizedBox(height: 12),
      for (final y in rows)
        _buildPeriodCard(
          title: '${y['year']}年',
          games: (y['games'] as num?)?.toInt() ?? 0,
          members:
              (y['members'] as List? ?? const []).cast<Map<String, dynamic>>(),
        ),
    ];
  }

  List<Widget> _buildMonthlySection() {
    if (_byMonth.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.only(top: 24),
          child: Text('未有已找數牌局', textAlign: TextAlign.center),
        ),
      ];
    }
    final monthsInScope = _selectedYear == null
        ? _byMonth
        : _byMonth
            .where((m) => (m['year'] as num?)?.toInt() == _selectedYear)
            .toList();
    final visibleMonths = _selectedMonthKey == null
        ? monthsInScope
        : monthsInScope.where((m) => m['key'] == _selectedMonthKey).toList();

    return [
      _buildYearChips(includeAllOption: true),
      if (_selectedYear != null && monthsInScope.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: const Text('全年各月'),
              selected: _selectedMonthKey == null,
              onSelected: (_) => setState(() => _selectedMonthKey = null),
            ),
            for (final m in monthsInScope)
              ChoiceChip(
                label: Text('${m['month']}月'),
                selected: _selectedMonthKey == m['key'],
                onSelected: (_) =>
                    setState(() => _selectedMonthKey = m['key'] as String?),
              ),
          ],
        ),
      ],
      const SizedBox(height: 12),
      for (final m in visibleMonths)
        _buildPeriodCard(
          title: '${m['year']}年${m['month']}月',
          games: (m['games'] as num?)?.toInt() ?? 0,
          members:
              (m['members'] as List? ?? const []).cast<Map<String, dynamic>>(),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final games = (_stats?['games'] as num?)?.toInt() ?? 0;
    final members =
        (_stats?['members'] as List? ?? const []).cast<Map<String, dynamic>>();
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: Text('${widget.group.name} · 戰績'),
        actions: [
          IconButton(
            tooltip: '重新整理',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      SegmentedButton<_StatsPeriodMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: _StatsPeriodMode.all,
                            label: Text('全部'),
                          ),
                          ButtonSegment(
                            value: _StatsPeriodMode.yearly,
                            label: Text('每年'),
                          ),
                          ButtonSegment(
                            value: _StatsPeriodMode.monthly,
                            label: Text('每年每月'),
                          ),
                        ],
                        selected: {_mode},
                        onSelectionChanged: (s) => _switchMode(s.first),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '金額＝各場場淨額合計（全部已找數局；同對帳，唔係單鋪流水）',
                        style:
                            TextStyle(fontSize: 12, color: Color(0x991C140E)),
                      ),
                      const SizedBox(height: 12),
                      if (_mode == _StatsPeriodMode.all)
                        _buildPeriodCard(
                          title: '累計戰績',
                          games: games,
                          members: members,
                        )
                      else if (_mode == _StatsPeriodMode.yearly)
                        ..._buildYearlySection()
                      else
                        ..._buildMonthlySection(),
                    ],
                  ),
                ),
    );
  }
}
