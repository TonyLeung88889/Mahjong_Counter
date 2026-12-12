import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../stats/analytics_service.dart';
import '../widgets/technical_analysis_view.dart';

/// 全局／單場技術分析與上家勝率頁面（支援按全部／清章／跑馬仔／德州篩選）。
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
  List<GameSession>? _sessions;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _load();
  }

  Future<void> _load() async {
    if (widget.sessions != null) {
      setState(() {
        _sessions = widget.sessions;
        _loading = false;
      });
      return;
    }
    if (widget.repo != null) {
      final loaded = await AnalyticsService(widget.repo!).loadAllFullSessions();
      if (!mounted) return;
      setState(() {
        _sessions = loaded;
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
    final sessions = _sessions ?? const [];
    final report = analyzeSessions(sessions, filterMode: _mode);
    final pokerReport =
        (_mode == null || _mode == GameMode.poker)
            ? analyzePokerSessions(sessions)
            : null;

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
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
