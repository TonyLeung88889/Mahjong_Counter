import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../live/live_feed.dart';
import '../net/api_client.dart';
import '../screens/live_game_screen.dart';
import '../sync/sync_controller.dart';
import '../theme.dart';
import 'format.dart';
import 'ui.dart';

/// 主頁頂「進行中牌局」：朋友記緊、我有份嘅牌局。
/// 本機模式、未 Premium、伺服器斷咗：成個唔顯示。
class LiveGamesSection extends StatefulWidget {
  const LiveGamesSection({
    super.key,
    required this.api,
    this.repo,
    this.searchQuery = '',
    this.selectedGroupId,
    this.selectedGroupName,
    this.ungroupedOnly = false,
    this.selectedMode,
    this.refreshToken = 0,
  });
  final ApiClient api;

  /// 有就可以接手（轉咗俾我做枱主）同剔走本機已有嘅牌局。
  final GameRepository? repo;

  /// 主頁搜尋關鍵字：有填時同步過濾「朋友記緊」區塊。
  final String searchQuery;

  /// 主頁已選圈子 ID / 名稱：有選時同步過濾「朋友記緊」區塊。
  final String? selectedGroupId;
  final String? selectedGroupName;
  final bool ungroupedOnly;

  /// 主頁已選玩法模式：有選時同步過濾「朋友記緊」區塊。
  final GameMode? selectedMode;

  /// 主頁重新載入時遞增，觸發即時牌局列表刷新。
  final int refreshToken;

  @override
  State<LiveGamesSection> createState() => _LiveGamesSectionState();
}

class _LiveGamesSectionState extends State<LiveGamesSection> {
  late final LiveGamesFeed feed = LiveGamesFeed(
    widget.api,
    localIds: widget.repo?.liveSessionIds,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sync = SyncScope.maybeOf(context);
    feed.setActive(sync?.online ?? false);
  }

  @override
  void didUpdateWidget(covariant LiveGamesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken && feed.active) {
      feed.refresh();
    }
  }

  @override
  void dispose() {
    feed.dispose();
    super.dispose();
  }

  bool _matchesFilters(LiveGameSummary g) {
    if (widget.selectedMode != null && g.mode != widget.selectedMode) {
      return false;
    }
    if (widget.ungroupedOnly) {
      final hasGid = g.groupId != null && g.groupId!.trim().isNotEmpty;
      final hasGname = g.groupName != null && g.groupName!.trim().isNotEmpty;
      if (hasGid || hasGname) return false;
    } else if (widget.selectedGroupId != null) {
      final matchId = g.groupId != null && g.groupId == widget.selectedGroupId;
      final selName = widget.selectedGroupName?.trim().toLowerCase();
      final gName = g.groupName?.trim().toLowerCase();
      final matchName =
          selName != null && selName.isNotEmpty && gName == selName;
      if (!matchId && !matchName) return false;
    }
    final q = widget.searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      final matchText = g.title.toLowerCase().contains(q) ||
          g.ownerName.toLowerCase().contains(q) ||
          (g.groupName?.toLowerCase().contains(q) ?? false) ||
          g.nets.any((e) => e.$1.toLowerCase().contains(q));
      if (!matchText) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // 訂閱同步器（online 變就重新判斷）
    SyncScope.maybeOf(context);
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        if (!feed.active || feed.items.isEmpty) return const SizedBox.shrink();
        final items = [
          for (final g in feed.items)
            if (_matchesFilters(g)) g,
        ];
        if (items.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            key: const Key('live-games'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 6, bottom: 6),
                child: Text(
                  '朋友記緊',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              for (final g in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: PaperCard(
                    key: Key('live-${g.id}'),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => LiveGameScreen(
                          api: widget.api,
                          repo: widget.repo,
                          sessionId: g.id,
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.sensors, color: AppColors.lacquer),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                g.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                [
                                  if (g.ownerId != null &&
                                      g.ownerId == widget.api.me?.id)
                                    '你係枱主 · 撳入去接手'
                                  else if (g.ownerName.isNotEmpty)
                                    g.ownerName,
                                  for (final (n, v) in g.nets)
                                    '$n ${signedMoney(v)}',
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0x991C140E),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
