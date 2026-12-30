import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../stats/analytics_service.dart';
import '../theme.dart';
import '../widgets/technical_analysis_view.dart';
import '../widgets/ui.dart';

/// 全局／單場技術分析與上家勝率頁面（支援按全部／清章／跑馬仔／德州及年份篩選，預設僅計已結算場次與年度回顧一致）。
class TechnicalAnalysisScreen extends StatefulWidget {
  const TechnicalAnalysisScreen({
    super.key,
    this.repo,
    this.sessions,
    this.title = '技術分析 & 上家勝率',
    this.initialMode,
  });

  final GameRepository? repo;
  final List<GameSession>? sessions;
  final String title;
  final GameMode? initialMode;

  @override
  State<TechnicalAnalysisScreen> createState() =>
      _TechnicalAnalysisScreenState();
}

class _TechnicalAnalysisScreenState extends State<TechnicalAnalysisScreen> {
  GameMode? _mode;
  int? _year;
  String? _meId;
  bool _myOnly = true;
  List<GameSession>? _sessions;
  Map<String, String> _playerNames = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _load();
  }

  Future<void> _load() async {
    if (widget.sessions != null) {
      final names = widget.repo != null
          ? await AnalyticsService(widget.repo!).loadPlayerNameMap()
          : const <String, String>{};
      if (!mounted) return;
      setState(() {
        _sessions = widget.sessions;
        _playerNames = names;
        _loading = false;
      });
      return;
    }
    if (widget.repo != null) {
      final svc = AnalyticsService(widget.repo!);
      final loaded = await svc.loadAllFullSessions(settledOnly: true);
      final names = await svc.loadPlayerNameMap();
      final meId = await widget.repo!.mePlayerId();
      if (!mounted) return;
      setState(() {
        _sessions = loaded;
        _playerNames = names;
        _meId = meId;
        _myOnly = meId != null;
        _loading = false;
      });
      return;
    }
    setState(() {
      _sessions = const [];
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final rawSessions = _sessions ?? const [];
    final allSessions = (widget.sessions == null && _myOnly && _meId != null)
        ? [
            for (final s in rawSessions)
              if (s.participants.any((p) => p.id == _meId)) s,
          ]
        : rawSessions;
    final years = {
      for (final s in allSessions) s.startedAt.year,
    }.toList()
      ..sort((a, b) => b.compareTo(a));

    final scoped = _year == null
        ? allSessions
        : [
            for (final s in allSessions)
              if (s.startedAt.year == _year) s,
          ];

    final report = analyzeSessions(
      scoped,
      filterMode: _mode,
      playerNames: _playerNames,
    );
    final pokerReport = (_mode == null || _mode == GameMode.poker)
        ? analyzePokerSessions(scoped, playerNames: _playerNames)
        : null;

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text(widget.title)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : DesktopCenteredBody(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (widget.sessions == null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_meId != null) ...[
                            Wrap(
                              spacing: 8,
                              children: [
                                ChoiceChip(
                                  key: const Key('tech-scope-mine'),
                                  label: const Text('只計我參與（同年度回顧）'),
                                  selected: _myOnly,
                                  onSelected: (_) =>
                                      setState(() => _myOnly = true),
                                ),
                                ChoiceChip(
                                  key: const Key('tech-scope-all'),
                                  label: const Text('本機全部已結算'),
                                  selected: !_myOnly,
                                  onSelected: (_) =>
                                      setState(() => _myOnly = false),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                          ],
                          Text(
                            _year == null
                                ? (_myOnly && _meId != null
                                    ? '統計口徑：我參與嘅已結算場次（共 ${scoped.length} 場，與年度回顧一致）'
                                    : '統計口徑：本機所有已結算場次（共 ${scoped.length} 場）')
                                : (_myOnly && _meId != null
                                    ? '統計口徑：$_year 年我參與嘅已結算場次（共 ${scoped.length} 場，與 $_year 年度回顧一致）'
                                    : '統計口徑：$_year 年本機所有已結算場次（共 ${scoped.length} 場）'),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (widget.sessions == null && years.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              key: const Key('tech-year-all'),
                              label: const Text('歷年全部'),
                              selected: _year == null,
                              onSelected: (_) => setState(() => _year = null),
                            ),
                            for (final y in years) ...[
                              const SizedBox(width: 8),
                              ChoiceChip(
                                key: Key('tech-year-$y'),
                                label: Text('$y年'),
                                selected: _year == y,
                                onSelected: (_) => setState(() => _year = y),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (widget.sessions == null || widget.sessions!.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _modeChip(null, '全部'),
                            const SizedBox(width: 8),
                            _modeChip(GameMode.hongKong, '清章'),
                            const SizedBox(width: 8),
                            _modeChip(GameMode.paoma, '跑馬仔'),
                            const SizedBox(width: 8),
                            _modeChip(GameMode.poker, '德州撲克'),
                          ],
                        ),
                      ),
                    ),
                  TechnicalAnalysisView(
                    report: report,
                    pokerReport: pokerReport,
                  ),
                ],
              ),
            ),
    );
  }

  Widget _modeChip(GameMode? mode, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _mode == mode,
      onSelected: (_) => setState(() => _mode = mode),
    );
  }
}
