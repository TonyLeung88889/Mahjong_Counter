import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../sync/sync_controller.dart';
import '../main.dart';
import '../widgets/avatar.dart';
import '../widgets/busy_button.dart';
import '../widgets/confirm_settle.dart';
import '../theme.dart';
import '../widgets/legal_notice.dart';
import '../widgets/ui.dart';
import 'correction_sheet.dart';
import 'technical_analysis_screen.dart';
import '../widgets/format.dart';

class SettlementScreen extends StatefulWidget {
  const SettlementScreen({super.key});

  @override
  State<SettlementScreen> createState() => _SettlementScreenState();
}

class _SettlementScreenState extends State<SettlementScreen> {
  /// 1 = 原數；0.5 = ÷2 等。
  double _scale = 1;
  final _capCtrl = TextEditingController();
  bool _useCap = false;

  /// G-P1-01：精簡（最少筆）／原貌（逐鋪）。
  bool _originalMode = false;

  @override
  void dispose() {
    _capCtrl.dispose();
    super.dispose();
  }

  int? get _capAbs {
    if (!_useCap) return null;
    final v = int.tryParse(_capCtrl.text.trim());
    if (v == null || v <= 0) return null;
    return v;
  }

  Map<String, double> _adjustedNets(Map<String, int> raw) =>
      adjustSessionNetsDecimal(raw, scale: _scale, capAbs: _capAbs);

  List<DecimalTransfer> _transfers(dynamic game, Map<String, double> nets) {
    if (_originalMode) {
      // 原貌跟流水；調整倍率／上限只作用於精簡確認路徑嘅 nets 顯示時，
      // 原貌仍按未調整流水對數（AC：加總＝各人場淨額）。
      try {
        return [
          for (final t in game.session.originalSettlement() as List<Transfer>)
            DecimalTransfer(
              fromId: t.fromId,
              toId: t.toId,
              amount: t.amount.toDouble(),
            ),
        ];
      } on StateError {
        return settleDecimal(nets);
      }
    }
    return settleDecimal(nets);
  }

  String _text(
    dynamic game,
    Map<String, double> nets,
    List<DecimalTransfer> transfers,
  ) =>
      formatDecimalSettlementText(
        title: '今晚找數（${game.session.title}）',
        players: game.session.participants,
        transfers: transfers,
      );

  @override
  Widget build(BuildContext context) {
    final game = GameScope.of(context);
    final pendingPool = game.locked ? 0 : game.session.jackpotPool;
    final rawNets = game.session.netsForSettlement();
    final nets = game.locked
        ? (game.settledDecimalNets ??
            {for (final e in rawNets.entries) e.key: e.value.toDouble()})
        : _adjustedNets(rawNets);
    final transfers = _transfers(game, nets);
    // 原貌對數用未調整淨額核對
    // 原貌 transfers 由流水得出，對應 rawNets；精簡對應 nets（可含調整）
    final standings = game.standings.values.toList()
      ..sort((a, b) => (nets[b.player.id] ?? b.net.toDouble())
          .compareTo(nets[a.player.id] ?? a.net.toDouble()));
    final text = _text(game, nets, transfers);
    final adjusted = !game.locked && !_mapsEqual(rawNets, nets);

    String name(String id) => game.session.playerById(id).name;
    final seated = game.players.map((p) => p.id).toSet();
    final standingIds = {for (final s in standings) s.player.id};
    final unusedBench = [
      for (final p in game.offTablePlayers)
        if (!standingIds.contains(p.id)) p,
    ];
    String? role(String id) {
      if (!seated.contains(id)) {
        final out = game.swaps
            .where(
              (w) => w.outgoing.id == id && !game.session.isPartOfExchange(w),
            )
            .lastOrNull;
        return out == null ? '已離場' : '第${out.afterHand}鋪後離場';
      }
      final into = game.session.swapInto(id);
      return into == null
          ? null
          : '第${into.afterHand}鋪後入替 ${into.outgoing.name}';
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('找數'),
        actions: [
          TextButton.icon(
            key: const Key('settlement-tech-analysis'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => TechnicalAnalysisScreen(
                  sessions: [game.session],
                  title: '${game.session.title} · 技術分析',
                ),
              ),
            ),
            icon: const Icon(Icons.analytics_outlined, size: 18),
            label: const Text('本局技術分析'),
          ),
        ],
      ),
      body: ClipRect(
        child: DesktopCenteredBody(
          maxWidth: 880,
          child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
        children: [
          // 茶樓帳單抬頭：左標題、右斜蓋紅印「已結算」
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        game.session.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.plaqueTitle(fontSize: 18),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        game.session.isSettled ? '茶樓結算帳單' : '待結算帳單預覽',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (game.session.isSettled)
                  const SettledDiagonalStamp(label: '已結算'),
              ],
            ),
          ),
          const Divider(height: 16),
          if (!game.locked) ...[
            ExpansionTile(
              key: const Key('settle-adjust'),
              initiallyExpanded: false,
              maintainState: true,
              title: Text('調整金額（少用）',
                  style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(
                adjusted
                    ? (_scale != 1 && _useCap && _capAbs != null
                        ? '已套用倍率 $_scale 同上限 \$$_capAbs'
                        : _scale != 1
                            ? '已套用倍率 $_scale'
                            : '已套用上限 \$$_capAbs')
                    : '倍率／上限；預設原數，主路徑直接確認找數',
                style: TextStyle(
                  color: adjusted
                      ? const Color(0xFF9B1D2E)
                      : const Color(0x991C140E),
                  fontWeight: adjusted ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Text(
                    '可將成場淨額按倍率縮小，或設上限（等比縮放，保留小數零誤差）。確認找數後寫入對帳。',
                    style: TextStyle(fontSize: 12, color: Color(0x991C140E)),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final e in const [
                      (1.0, '原數'),
                      (0.5, '÷2'),
                      (0.2, '÷5'),
                      (0.1, '÷10'),
                    ])
                      ChoiceChip(
                        key: Key('settle-scale-${e.$1}'),
                        label: Text(e.$2),
                        selected: (_scale - e.$1).abs() < 1e-9,
                        onSelected: (_) => setState(() => _scale = e.$1),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('上限金額'),
                  subtitle: const Text('最大贏家淨額唔超過呢個數（其他人同比縮）'),
                  value: _useCap,
                  onChanged: (v) => setState(() => _useCap = v),
                ),
                if (_useCap)
                  TextField(
                    key: const Key('settle-cap-field'),
                    controller: _capCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '上限（例如 100）',
                      prefixText: '\$',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
              ],
            ),
            const Divider(height: 28),
          ],
          if (pendingPool > 0) ...[
            Container(
              key: const Key('settle-jackpot-refund-note'),
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF4E0),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE0B45A)),
              ),
              child: Text(
                '剩餘 Jackpot 獎池 \$$pendingPool 將於確認找數時平均退回在座玩家（以下金額已計入退回）。',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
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
                  if (!game.rules.isPoker)
                    '糊 ${s.hu}  ·  銃 ${s.chong}  ·  摸 ${s.zimo}',
                  if (role(s.player.id) != null) role(s.player.id)!,
                  if (adjusted &&
                      ((rawNets[s.player.id] ?? 0).toDouble() -
                              (nets[s.player.id] ?? 0.0))
                          .abs() >
                          1e-6)
                    '原本 ${signedMoney(rawNets[s.player.id] ?? 0)}',
                ].join('\n'),
              ),
              trailing: Text(
                signedMoney(nets[s.player.id] ?? 0),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: (nets[s.player.id] ?? 0) >= 0
                      ? const Color(0xFF1B7A4A)
                      : const Color(0xFFB42318),
                ),
              ),
            ),
          for (final p in unusedBench)
            ListTile(
              key: Key('settle-unused-bench-${p.id}'),
              contentPadding: EdgeInsets.zero,
              leading: PlayerAvatar(
                name: p.name,
                bytes: game.avatars[p.id],
                size: 36,
              ),
              title: Text(p.name),
              subtitle: const Text('未上場（候補）'),
              trailing: const Text(
                '\$0',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF6B5B4B),
                ),
              ),
            ),
          const Divider(height: 32),
          Text('轉帳方式', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            key: const Key('settle-mode'),
            segments: const [
              ButtonSegment(value: false, label: Text('精簡')),
              ButtonSegment(value: true, label: Text('原貌')),
            ],
            selected: {_originalMode},
            onSelectionChanged: (s) => setState(() => _originalMode = s.first),
          ),
          const SizedBox(height: 6),
          Text(
            _originalMode ? '原貌：按流水逐鋪加總，方便對數' : '精簡：最少筆數轉帳',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          if (transfers.isEmpty)
            const Text('打和，冇人要轉帳。')
          else
            for (final t in transfers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.south_east),
                title: Text('${name(t.fromId)} → ${name(t.toId)}'),
                trailing: Text('\$${formatDecimalAmount(t.amount)}'),
              ),
          if (_originalMode) ...[
            const SizedBox(height: 8),
            Text(
              key: const Key('settle-original-checksum'),
              '原貌核對：各人收付加總＝場淨額（合計 0）',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 16),
          if (game.locked && !game.session.isSettled) ...[
            const Text('進行中（只供預覽，由枱主確認找數）'),
          ] else if (game.locked && game.session.isSettled) ...[
            const Text('已找數'),
            if (game.api != null &&
                game.api!.hasServer &&
                game.api!.me != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('request-correction'),
                onPressed: () => showCorrectionSheet(
                  context,
                  game: game,
                  api: game.api!,
                ),
                icon: const Icon(Icons.edit_note),
                label: const Text('申請更正'),
              ),
            ],
          ],
          const SizedBox(height: 16),
          SelectableText(text),
          const SizedBox(height: 16),
          const LegalNoticeBanner(compact: true),
          const SizedBox(height: 12),
          const SeawaterCliffBorder(),
        ],
      ),
      ),
      ),
      bottomNavigationBar: Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        elevation: 4,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!game.locked) ...[
                  BusyButton(
                    key: const Key('confirm-settle'),
                    onPressed: () async {
                      final ok = await confirmSettle(context, adjusted: adjusted);
                      if (!ok || !context.mounted) return;
                      try {
                        await game.markSettled(scale: _scale, capAbs: _capAbs);
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('找數失敗：$e')),
                          );
                        }
                        return;
                      }
                      if (mounted) {
                        setState(() {
                          _scale = 1;
                          _useCap = false;
                        });
                      }
                      if (context.mounted) SyncScope.read(context)?.kick().ignore();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              adjusted
                                  ? '搞掂！啱啱幫你按調整金額存好並寫入對帳'
                                  : '搞掂！啱啱幫你存好並寫入對帳',
                            ),
                          ),
                        );
                      }
                    },
                    label: Text(adjusted ? '就咁按調整找數' : '就咁找數（寫入對帳）'),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('搞掂，已複製找數，直接貼去 WhatsApp 就得！'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('複製找數'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool _mapsEqual(Map<String, int> a, Map<String, double> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      final bv = b[e.key];
      if (bv == null || (bv - e.value.toDouble()).abs() > 1e-6) return false;
    }
    return true;
  }
}
