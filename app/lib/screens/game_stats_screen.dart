import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../theme.dart';
import '../widgets/format.dart';
import '../widgets/technical_analysis_view.dart';
import '../widgets/ui.dart';

/// 牌局統計：每人食糊／自摸／出銃同淨額（換人前後各計自己坐嗰啲鋪；
/// 一砲多響每個贏家各一次食糊、出銃者計一次），並整合「技術分析 & 上家」。純本機計，免費版都有。
class GameStatsScreen extends StatelessWidget {
  const GameStatsScreen({
    super.key,
    required this.session,
    this.mePlayerId,
    this.settledDecimalNets,
    this.benchPlayers = const [],
  });
  final GameSession session;
  final String? mePlayerId;
  final Map<String, double>? settledDecimalNets;
  final List<Player> benchPlayers;

  double _netOf(PlayerGameStats p) =>
      settledDecimalNets?[p.player.id] ?? p.net.toDouble();

  @override
  Widget build(BuildContext context) {
    final stats = computeGameStats(session);
    final existingIds = {for (final p in stats.players) p.player.id};
    final benchOnly = [
      for (final p in benchPlayers)
        if (existingIds.add(p.id)) p,
    ];
    final benchIds = {for (final p in benchOnly) p.id};
    final rows = [
      ...[...stats.players]..sort((a, b) => _netOf(b).compareTo(_netOf(a))),
      for (final p in benchOnly)
        PlayerGameStats(
          player: p,
          hu: 0,
          zimo: 0,
          chong: 0,
          beZimo: 0,
          kongs: 0,
          net: 0,
          handsPlayed: 0,
          swappedIn: false,
          swappedOut: false,
        ),
    ];
    final techReport = analyzeSessions([session]);
    final pokerReport =
        session.rules.isPoker ? analyzePokerSessions([session]) : null;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.paper,
        appBar: AppBar(
          title: Text('統計 · ${session.title}'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '基本統計'),
              Tab(text: '技術分析 & 上家'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    _Pill('${stats.hands} 鋪'),
                    if (stats.draws > 0) _Pill('流局 ${stats.draws}'),
                    if (stats.falseHus > 0) _Pill('炸糊 ${stats.falseHus}'),
                  ],
                ),
                const SizedBox(height: 12),
                const _HeaderRow(),
                const Divider(height: 1),
                for (final p in rows)
                  _StatRow(
                    p,
                    net: _netOf(p),
                    isSelf: mePlayerId != null && p.player.id == mePlayerId,
                    isBench: benchIds.contains(p.player.id),
                  ),
              ],
            ),
            TechnicalAnalysisView(
              report: techReport,
              pokerReport: pokerReport,
              settledDecimalNets: settledDecimalNets,
              benchPlayers: benchPlayers,
            ),
          ],
        ),
      ),
    );
  }
}

/// 數字欄闊度隨字大細放大，名就用剩低嘅位（窄機唔爆）。
double _numWidth(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(36);
double _netWidth(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(64);

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: Color(0x991C140E),
    );
    Widget num(String t, double w) => SizedBox(
          width: w,
          child: Text(t, textAlign: TextAlign.end, style: style, maxLines: 1),
        );
    final n = _numWidth(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        children: [
          const Expanded(child: Text('玩家', style: style, maxLines: 1)),
          num('食糊', n),
          num('自摸', n),
          num('出銃', n),
          num('淨額', _netWidth(context)),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow(
    this.p, {
    required this.net,
    this.isSelf = false,
    this.isBench = false,
  });
  final PlayerGameStats p;
  final double net;
  final bool isSelf;
  final bool isBench;

  @override
  Widget build(BuildContext context) {
    Widget num(int v, double w, {TextStyle? style}) => SizedBox(
          width: w,
          child: FittedBox(
            alignment: Alignment.centerRight,
            fit: BoxFit.scaleDown,
            child: Text('$v', style: style),
          ),
        );
    final n = _numWidth(context);
    final tag = isBench
        ? '候補'
        : p.swappedIn && p.swappedOut
            ? '中途入、離場'
            : p.swappedIn
                ? '中途入'
                : p.swappedOut
                    ? '離場'
                    : null;
    return Container(
      key: Key('stats-${p.player.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x1A1C140E))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        p.player.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (isSelf) ...[
                      const SizedBox(width: 4),
                      const SelfBadge(compact: true),
                    ],
                  ],
                ),
                if (tag != null)
                  Text(
                    tag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0x991C140E),
                    ),
                  ),
              ],
            ),
          ),
          num(p.hu, n),
          num(p.zimo, n),
          num(p.chong, n),
          SizedBox(
            width: _netWidth(context),
            child: FittedBox(
              alignment: Alignment.centerRight,
              fit: BoxFit.scaleDown,
              child: Text(
                signedMoney(net),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: net > 0
                      ? AppColors.gain
                      : (net < 0 ? AppColors.loss : AppColors.ink),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0x14123D32),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(text, style: const TextStyle(fontSize: 13)),
      );
}

/// 由牌枱／流水打開。
void openGameStats(
  BuildContext context,
  GameSession session, {
  String? mePlayerId,
  Map<String, double>? settledDecimalNets,
  List<Player> benchPlayers = const [],
}) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => GameStatsScreen(
        session: session,
        mePlayerId: mePlayerId,
        settledDecimalNets: settledDecimalNets,
        benchPlayers: benchPlayers,
      ),
    ),
  );
}
