import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../roster/candidates.dart';
import '../roster/ranking.dart';
import '../theme.dart';
import 'avatar.dart';

/// 帳號喺另一場進行中牌局。
const busyLabel = '牌局中';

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
            builder: (_) {
              final q = query.text.trim().toLowerCase();
              final visibleGroups = q.isEmpty
                  ? groups
                  : [
                      for (final g in groups)
                        if (g.id == filterGroupId ||
                            g.name.toLowerCase().contains(q))
                          g,
                    ];
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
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
                    for (final g in visibleGroups) ...[
                      const SizedBox(width: 6),
                      ChoiceChip(
                        label: Text(
                          g.name,
                          style: TextStyle(
                            color: filterGroupId == g.id
                                ? Colors.white
                                : AppColors.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        selected: filterGroupId == g.id,
                        selectedColor: AppColors.lacquer,
                        backgroundColor: Colors.white,
                        checkmarkColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) => onFilter(v ? g.id : null),
                      ),
                    ],
                  ],
                ),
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
  ValueChanged<Candidate> onPick,
) {
  final isSel = selected != null && selected.sameAs(c);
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
          constraints: const BoxConstraints(maxWidth: 150),
          child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (c.handle != null) ...[
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 110),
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
        if (c.busy) ...[
          const SizedBox(width: 4),
          const Text(
            busyLabel,
            style: TextStyle(fontSize: 11, color: AppColors.lacquer),
          ),
        ],
      ],
    ),
    // 喺另一場進行中牌局：揀唔到
    onSelected: c.busy ? null : (_) => onPick(c),
  );
}

/// 一行橫向捲嘅分段 chips（開枱每個位用）。
class RankedChipRow extends StatelessWidget {
  const RankedChipRow({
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
        child: Text('冇符合嘅人', style: TextStyle(fontSize: 12)),
      );
    }
    final children = <Widget>[];
    for (final s in sections) {
      children.add(Center(
        child: Padding(
          padding: const EdgeInsets.only(right: 6, left: 2),
          child: Text(
            s.kind == SectionKind.sameGroup ? s.title : '${s.title}：',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: s.kind == SectionKind.sameGroup
                  ? AppColors.lacquer
                  : const Color(0xFF6B5B4B),
            ),
          ),
        ),
      ));
      for (final c in s.items) {
        children
          ..add(_chip(c, avatars, selected, onPick))
          ..add(const SizedBox(width: 6));
      }
      children.add(const SizedBox(width: 8));
    }
    return SizedBox(
      height: 40,
      child: ListView(scrollDirection: Axis.horizontal, children: children),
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
