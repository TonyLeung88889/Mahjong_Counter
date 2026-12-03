import 'package:flutter/material.dart';

import '../stats/session_stats.dart';

/// 全部／清章／跑馬仔／德州：個人檔、牌友、對帳共用。
class ModeFilterBar extends StatelessWidget {
  const ModeFilterBar({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final ModeFilter value;
  final ValueChanged<ModeFilter> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: SegmentedButton<ModeFilter>(
          key: const Key('mode-filter'),
          showSelectedIcon: false,
          segments: [
            for (final m in ModeFilter.values)
              ButtonSegment(
                value: m,
                label: Text(m.label, maxLines: 1, softWrap: false),
              ),
          ],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      );
}
