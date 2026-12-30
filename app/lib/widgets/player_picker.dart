import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../theme.dart';
import 'avatar.dart';

/// 帳號喺另一場進行中牌局。
const busyLabel = '牌局中';

/// 展開所有分類／圈子嘅可搜尋選擇面板（主頁與玩家選擇器共用）。
Future<({bool picked, String? value})> showGroupPickerSheet(
  BuildContext context, {
  required List<SavedGroup> groups,
  required String? selectedGroupId,
  bool includeUngrouped = false,
  String ungroupedValue = '__ungrouped__',
  String allLabel = '全部',
}) async {
  final result = await showModalBottomSheet<({String? value})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final ctrl = TextEditingController();
      return StatefulBuilder(
        builder: (ctx, setSheet) {
          final q = ctrl.text.trim().toLowerCase();
          final filtered = q.isEmpty
              ? groups
              : [
                  for (final g in groups)
                    if (g.name.toLowerCase().contains(q)) g,
                ];
          final maxH = MediaQuery.sizeOf(ctx).height * 0.7;
          return Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '揀選分類（共 ${groups.length} 個）',
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('group-picker-search'),
                    controller: ctrl,
                    onChanged: (_) => setSheet(() {}),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 18),
                      hintText: '搜尋分類名稱…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        if (q.isEmpty)
                          ListTile(
                            dense: true,
                            title: Text(allLabel),
                            trailing: selectedGroupId == null
                                ? const Icon(Icons.check,
                                    color: AppColors.lacquer)
                                : null,
                            onTap: () => Navigator.pop(ctx, (value: null)),
                          ),
                        if (q.isEmpty && includeUngrouped)
                          ListTile(
                            dense: true,
                            title: const Text('未分類'),
                            trailing: selectedGroupId == ungroupedValue
                                ? const Icon(Icons.check,
                                    color: AppColors.lacquer)
                                : null,
                            onTap: () =>
                                Navigator.pop(ctx, (value: ungroupedValue)),
                          ),
                        for (final g in filtered)
                          ListTile(
                            dense: true,
                            title: Text(g.name),
                            trailing: selectedGroupId == g.id
                                ? const Icon(Icons.check,
                                    color: AppColors.lacquer)
                                : null,
                            onTap: () => Navigator.pop(ctx, (value: g.id)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
  if (result == null) return (picked: false, value: null);
  return (picked: true, value: result.value);
}

/// 搜尋框 + 分類篩選 chips。開枱（多個位共用）同換人都用。
class PickerFilterBar extends StatelessWidget {
  const PickerFilterBar({
    super.key,
    required this.groups,
    required this.query,
    required this.filterGroupId,
    required this.onQuery,
    required this.onFilter,
  });

  final List<SavedGroup> groups;
  final TextEditingController query;
  final String? filterGroupId;
  final ValueChanged<String> onQuery;
  final ValueChanged<String?> onFilter;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: query,
          onChanged: onQuery,
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search, size: 20),
            hintText: '搜尋名或分類',
            suffixIcon: query.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除搜尋',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      query.clear();
                      onQuery('');
                    },
                  ),
          ),
        ),
        if (groups.isNotEmpty) ...[
          const SizedBox(height: 6),
          Builder(
            builder: (ctx) {
              final q = query.text.trim().toLowerCase();
              final visibleGroups = q.isEmpty
                  ? groups
                  : [
                      for (final g in groups)
                        if (g.id == filterGroupId ||
                            g.name.toLowerCase().contains(q))
                          g,
                    ];
              final ordered = [
                for (final g in visibleGroups)
                  if (g.id == filterGroupId) g,
                for (final g in visibleGroups)
                  if (g.id != filterGroupId) g,
              ];
              final shown = ordered.length > 3
                  ? ordered.take(2).toList()
                  : ordered;
              return Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChoiceChip(
                    label: Text(
                      '全部',
                      style: TextStyle(
                        color: filterGroupId == null
                            ? Colors.white
                            : AppColors.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    selected: filterGroupId == null,
                    selectedColor: AppColors.lacquer,
                    backgroundColor: Colors.white,
                    checkmarkColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onFilter(null),
                  ),
                  for (final g in shown)
                    ChoiceChip(
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 140),
                        child: Text(
                          g.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: filterGroupId == g.id
                                ? Colors.white
                                : AppColors.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      selected: filterGroupId == g.id,
                      selectedColor: AppColors.lacquer,
                      backgroundColor: Colors.white,
                      checkmarkColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) => onFilter(v ? g.id : null),
                    ),
                  if (groups.length > 3)
                    ActionChip(
                      key: const Key('picker-groups-more'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      avatar: const Icon(Icons.expand_more, size: 16),
                      label: Text(
                        '全部(${groups.length})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      onPressed: () async {
                        final res = await showGroupPickerSheet(
                          ctx,
                          groups: groups,
                          selectedGroupId: filterGroupId,
                        );
                        if (res.picked) onFilter(res.value);
                      },
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

/// 開枱冇候選人：短標籤 + 去「好友」頁（加朋友／推薦唔喺開枱）。
class NoFriendsRow extends StatelessWidget {
  const NoFriendsRow({super.key, this.onAdd});

  /// null = 冇伺服器，唔顯示加朋友掣。
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const ValueKey('no-friends'),
      children: [
        const Icon(Icons.people_outline, size: 20, color: Color(0xFF6B5B4B)),
        const SizedBox(width: 8),
        const Expanded(
          child: Text(noFriendsLabel,
              maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (onAdd != null)
          TextButton.icon(
            key: const ValueKey('setup-add-friend'),
            onPressed: onAdd,
            icon: const Icon(Icons.person_add_alt_1, size: 18),
            label: const Text(addFriendLabel),
          ),
      ],
    );
  }
}

const noFriendsLabel = '未有朋友';
const addFriendLabel = '去好友';

Widget _chip(
  Candidate c,
  Map<String, Uint8List> avatars,
  Candidate? selected,
  ValueChanged<Candidate> onPick, {
  String? seatedElsewhere,
}) {
  final isSel = selected != null && selected.sameAs(c);
  final lockedElsewhere = seatedElsewhere != null && !c.self && !isSel;
  return ChoiceChip(
    key: c.busy
        ? ValueKey('busy-${c.key}')
        : (c.self ? const ValueKey('pick-self') : null),
    selected: isSel,
    showCheckmark: false,
    visualDensity: VisualDensity.compact,
    avatar: PlayerAvatar(name: c.name, bytes: avatars[c.key], size: 24),
    label: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 120),
          child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (c.handle != null) ...[
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 88),
            child: Text(
              c.handle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Color(0xFF6B5B4B)),
            ),
          ),
        ],
        if (c.friend) ...[
          const SizedBox(width: 3),
          const Icon(Icons.people_alt, size: 12, color: AppColors.felt),
        ],
        if (seatedElsewhere != null && !isSel) ...[
          const SizedBox(width: 4),
          Text(
            seatedElsewhere,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.felt,
            ),
          ),
        ],
        if (c.busy) ...[
          const SizedBox(width: 4),
          const Text(
            busyLabel,
            style: TextStyle(fontSize: 11, color: AppColors.lacquer),
          ),
        ],
      ],
    ),
    // 喺另一場進行中牌局，或已坐其他位（非自己）：鎖定原地唔郁、唔誤換位
    onSelected: (c.busy || lockedElsewhere) ? null : (_) => onPick(c),
  );
}

/// 固定單行橫向捲嘅分段 chips（開枱每個位用）：唔會因點選而撐高或重排版面；
/// 多人時右側提供「更多」掣可一鍵展開全部（包括本機玩家），唔會無提示咁藏喺畫面外。
class RankedChipRow extends StatefulWidget {
  const RankedChipRow({
    super.key,
    required this.sections,
    required this.avatars,
    required this.onPick,
    this.selected,
    this.seatedLabels = const {},
  });

  final List<CandidateSection> sections;
  final Map<String, Uint8List> avatars;
  final ValueChanged<Candidate> onPick;
  final Candidate? selected;

  /// 已坐喺其他位嘅候選人 key → 座位標籤（例如「東」「南」），原地顯示但唔重排。
  final Map<String, String> seatedLabels;

  @override
  State<RankedChipRow> createState() => _RankedChipRowState();
}

class _RankedChipRowState extends State<RankedChipRow> {
  bool _expanded = false;

  void _handlePick(Candidate c) {
    widget.onPick(c);
    if (_expanded) {
      setState(() => _expanded = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = widget.sections;
    if (sections.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('冇符合嘅人', style: TextStyle(fontSize: 12)),
      );
    }
    final totalCount = sections.fold<int>(0, (sum, s) => sum + s.items.length);
    final canExpand = totalCount > 3;
    const collapsedLimit = 3;
    final children = <Widget>[];
    var shown = 0;
    for (final s in sections) {
      if (!_expanded && canExpand && shown >= collapsedLimit) break;
      final items = (!_expanded && canExpand)
          ? s.items.take(collapsedLimit - shown).toList()
          : s.items;
      if (items.isEmpty) continue;
      children.add(
        Text(
          s.kind == SectionKind.sameGroup ? s.title : '${s.title}：',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: s.kind == SectionKind.sameGroup
                ? AppColors.lacquer
                : const Color(0xFF6B5B4B),
          ),
        ),
      );
      for (final c in items) {
        children.add(
          _chip(
            c,
            widget.avatars,
            widget.selected,
            _handlePick,
            seatedElsewhere: widget.seatedLabels[c.key],
          ),
        );
        shown++;
      }
    }
    if (canExpand) {
      children.add(
        ActionChip(
          key: Key(_expanded ? 'ranked-chip-less' : 'ranked-chip-more'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          avatar: Icon(
            _expanded ? Icons.expand_less : Icons.expand_more,
            size: 16,
          ),
          label: Text(
            _expanded ? '收起' : '更多($totalCount)',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          onPressed: () => setState(() => _expanded = !_expanded),
        ),
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
  }
}

/// 直排分段（換人用）：每段一個標題，下面 Wrap。
class RankedSections extends StatelessWidget {
  const RankedSections({
    super.key,
    required this.sections,
    required this.avatars,
    required this.onPick,
    this.selected,
  });

  final List<CandidateSection> sections;
  final Map<String, Uint8List> avatars;
  final ValueChanged<Candidate> onPick;
  final Candidate? selected;

  @override
  Widget build(BuildContext context) {
    if (sections.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('冇符合嘅人'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final s in sections) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Row(
              children: [
                if (s.kind == SectionKind.sameGroup)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Icon(Icons.auto_awesome,
                        size: 14, color: AppColors.lacquer),
                  ),
                Text(
                  s.title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: s.kind == SectionKind.sameGroup
                        ? AppColors.lacquer
                        : const Color(0xFF6B5B4B),
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final c in s.items) _chip(c, avatars, selected, onPick),
            ],
          ),
        ],
      ],
    );
  }
}
