import 'package:flutter/material.dart';

/// 麻雀十字型（+）座位映射（依麻雀逆時針行牌順序：東 0 → 南 1 → 西 2 → 北 3 → 東 0）。
///
/// 以 [bottomSeat]（自家）坐於底部，其餘三方對應為：
/// - 左（上家）：`(bottomSeat - 1 + 4) % 4`
/// - 上（對家）：`(bottomSeat + 2) % 4`
/// - 右（下家）：`(bottomSeat + 1) % 4`
class MahjongCrossSlots {
  const MahjongCrossSlots({
    required this.bottom,
    required this.right,
    required this.top,
    required this.left,
  });

  factory MahjongCrossSlots.fromBottom(int bottomSeat) {
    final b = ((bottomSeat % 4) + 4) % 4;
    return MahjongCrossSlots(
      bottom: b,
      right: (b + 1) % 4,
      top: (b + 2) % 4,
      left: (b + 3) % 4,
    );
  }

  /// 自家（底部）
  final int bottom;

  /// 下家（右側）
  final int right;

  /// 對家（頂部）
  final int top;

  /// 上家（左側）
  final int left;

  String roleLabelFor(int seatIndex) {
    if (seatIndex == bottom) return '自家';
    if (seatIndex == left) return '上家';
    if (seatIndex == top) return '對家';
    if (seatIndex == right) return '下家';
    return '';
  }
}

/// 獨立解耦的十字型（+）麻雀牌桌容器：
/// - 頂部：對家（居中）
/// - 中排：左（上家）| 中央牌桌資訊／轉視角 | 右（下家）
/// - 底部：自家（居中）
///
/// 針對 320px 窄屏 × 1.3x 放大字體做彈性約束，避免橫向或縱向 overflow。
class MahjongCrossGrid extends StatelessWidget {
  const MahjongCrossGrid({
    super.key,
    required this.topSeat,
    required this.leftSeat,
    required this.center,
    required this.rightSeat,
    required this.bottomSeat,
    this.gap = 8,
  });

  final Widget topSeat;
  final Widget leftSeat;
  final Widget center;
  final Widget rightSeat;
  final Widget bottomSeat;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 24;
        final sideGap = gap * 0.75;
        final centerW = (maxW * 0.25).clamp(76.0, 118.0);
        final sideAvail = ((maxW - centerW - sideGap * 2) / 2)
            .clamp(0.0, double.infinity);
        // 四個座位格統一相同寬度，並各自於可用空間內置中。
        final seatWidth = sideAvail.clamp(0.0, 240.0);

        Widget seatBox(Widget child) => Center(
              child: SizedBox(width: seatWidth, child: child),
            );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            seatBox(topSeat),
            SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: seatBox(leftSeat)),
                  SizedBox(width: sideGap),
                  SizedBox(width: centerW, child: Center(child: center)),
                  SizedBox(width: sideGap),
                  Expanded(child: seatBox(rightSeat)),
                ],
              ),
            ),
            SizedBox(height: gap),
            seatBox(bottomSeat),
          ],
        );
      },
    );
  }
}

/// 可重用的十字型座位預覽／點選與拖拉互換板（用於開枱設定與全日局開新場）。
class MahjongCrossSeatBoard extends StatelessWidget {
  const MahjongCrossSeatBoard({
    super.key,
    required this.seatNames,
    this.windLabels = const ['東', '南', '西', '北'],
    this.bottomSeatIndex = 0,
    this.selectedSeatIndex,
    this.onTapSeat,
    this.onSwapSeats,
    this.onDropExternal,
    this.onRotatePerspective,
  });

  final List<String> seatNames;
  final List<String> windLabels;
  final int bottomSeatIndex;
  final int? selectedSeatIndex;
  final ValueChanged<int>? onTapSeat;
  final void Function(int fromSeat, int toSeat)? onSwapSeats;
  final void Function(int targetSeat, Object data)? onDropExternal;
  final VoidCallback? onRotatePerspective;

  @override
  Widget build(BuildContext context) {
    if (seatNames.length < 4) return const SizedBox.shrink();
    final slots = MahjongCrossSlots.fromBottom(bottomSeatIndex);
    final cs = Theme.of(context).colorScheme;
    final canDrag = onSwapSeats != null || onDropExternal != null;

    Widget buildBox(
      int idx,
      String role, {
      required bool selected,
      required bool hovering,
    }) {
      final wind = idx < windLabels.length ? windLabels[idx] : '${idx + 1}';
      final name = seatNames[idx].trim().isEmpty ? '$wind位' : seatNames[idx];
      return Material(
        color: hovering
            ? cs.tertiaryContainer
            : (selected
                ? cs.primaryContainer
                : cs.surfaceContainerHighest.withValues(alpha: 0.65)),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTapSeat == null ? null : () => onTapSeat!(idx),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: hovering
                    ? cs.tertiary
                    : (selected ? cs.primary : cs.outlineVariant),
                width: (hovering || selected) ? 1.8 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  hovering ? '放手互換' : '$wind · $role',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: hovering ? cs.tertiary : cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget seatTile(int idx, String role) {
      final selected = selectedSeatIndex == idx;
      if (!canDrag) {
        return buildBox(idx, role, selected: selected, hovering: false);
      }
      final wind = idx < windLabels.length ? windLabels[idx] : '${idx + 1}';
      final name = seatNames[idx].trim().isEmpty ? '$wind位' : seatNames[idx];
      return DragTarget<Object>(
        key: ValueKey('cross-seat-target-$idx'),
        onWillAcceptWithDetails: (details) {
          final data = details.data;
          if (data is int) return onSwapSeats != null && data != idx;
          return onDropExternal != null;
        },
        onAcceptWithDetails: (details) {
          final data = details.data;
          if (data is int) {
            onSwapSeats?.call(data, idx);
          } else {
            onDropExternal?.call(idx, data);
          }
        },
        builder: (context, candidateData, rejectedData) {
          final box = buildBox(
            idx,
            role,
            selected: selected,
            hovering: candidateData.isNotEmpty,
          );
          if (onSwapSeats == null) return box;
          return Draggable<int>(
            data: idx,
            feedback: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(12),
              color: cs.primaryContainer,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(
                  '$wind · $name',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.35, child: box),
            child: box,
          );
        },
      );
    }

    return MahjongCrossGrid(
      topSeat: seatTile(slots.top, '對家'),
      leftSeat: seatTile(slots.left, '上家'),
      rightSeat: seatTile(slots.right, '下家'),
      bottomSeat: seatTile(slots.bottom, '自家'),
      center: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.add_circle_outline, size: 18, color: cs.primary),
          const SizedBox(height: 2),
          Text(
            '逆時針',
            style: Theme.of(context).textTheme.labelSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (onRotatePerspective != null)
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                minimumSize: const Size(0, 24),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onRotatePerspective,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.rotate_left, size: 13),
                  SizedBox(width: 2),
                  Text('轉', style: TextStyle(fontSize: 11)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
