import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 掣嘅樣式。
enum BusyKind { filled, tonal, outlined, text }

/// 等緊嗰陣喺掣入面轉嘅圈（測試用 key 搵）。
const busySpinnerKey = ValueKey('busy-spinner');
const _spinnerSize = 16.0;

/// 撳落即刻有反應：主要掣輕震；有等嘅動作（網絡／磁碟）同一個 frame
/// 就轉圈兼停用（防連撳）。[busy] = 呢版有其他動作做緊，停用但唔轉圈。
class BusyButton extends StatefulWidget {
  const BusyButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.kind = BusyKind.filled,
    this.busy = false,
    this.haptic,
    this.style,
    this.confirm,
  });

  final FutureOr<void> Function()? onPressed;

  /// 先確認（例如對話框）；回 true 先開始轉圈做 [onPressed]。
  final Future<bool> Function()? confirm;
  final Widget label;
  final Widget? icon;
  final BusyKind kind;
  final bool busy;

  /// 預設：filled／tonal 輕震，其他唔震。
  final bool? haptic;
  final ButtonStyle? style;

  @override
  State<BusyButton> createState() => BusyButtonState();
}

class BusyButtonState extends State<BusyButton> {
  bool _running = false;

  /// 做緊（測試用）。
  bool get running => _running;

  bool get _haptic =>
      widget.haptic ??
      (widget.kind == BusyKind.filled || widget.kind == BusyKind.tonal);

  Future<void> _tap() async {
    final action = widget.onPressed;
    if (action == null || _running || widget.busy) return;
    if (_haptic) unawaited(HapticFeedback.lightImpact());
    final confirm = widget.confirm;
    if (confirm != null && (!await confirm() || !mounted)) return;
    final result = action();
    if (result is! Future) return; // 即時完成：唔使轉圈
    setState(() => _running = true);
    try {
      await result;
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null && !widget.busy && !_running;
    final onPressed = enabled ? _tap : null;
    final icon = _running
        ? const SizedBox.square(
            key: busySpinnerKey,
            dimension: _spinnerSize,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : widget.icon;
    final label = widget.label;
    final style = widget.style;
    if (icon == null) {
      return switch (widget.kind) {
        BusyKind.filled =>
          FilledButton(onPressed: onPressed, style: style, child: label),
        BusyKind.tonal =>
          FilledButton.tonal(onPressed: onPressed, style: style, child: label),
        BusyKind.outlined =>
          OutlinedButton(onPressed: onPressed, style: style, child: label),
        BusyKind.text =>
          TextButton(onPressed: onPressed, style: style, child: label),
      };
    }
    return switch (widget.kind) {
      BusyKind.filled => FilledButton.icon(
          onPressed: onPressed, style: style, icon: icon, label: label),
      BusyKind.tonal => FilledButton.tonalIcon(
          onPressed: onPressed, style: style, icon: icon, label: label),
      BusyKind.outlined => OutlinedButton.icon(
          onPressed: onPressed, style: style, icon: icon, label: label),
      BusyKind.text => TextButton.icon(
          onPressed: onPressed, style: style, icon: icon, label: label),
    };
  }
}

/// 細 icon 掣版本（例如 AppBar 同步掣）。
class BusyIconButton extends StatefulWidget {
  const BusyIconButton({
    super.key,
    required this.onPressed,
    required this.icon,
    this.tooltip,
    this.busy = false,
  });

  final FutureOr<void> Function()? onPressed;
  final Widget icon;
  final String? tooltip;
  final bool busy;

  @override
  State<BusyIconButton> createState() => _BusyIconButtonState();
}

class _BusyIconButtonState extends State<BusyIconButton> {
  bool _running = false;

  Future<void> _tap() async {
    final action = widget.onPressed;
    if (action == null || _running) return;
    unawaited(HapticFeedback.selectionClick());
    final result = action();
    if (result is! Future) return;
    setState(() => _running = true);
    try {
      await result;
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final spinning = _running || widget.busy;
    return IconButton(
      tooltip: widget.tooltip,
      onPressed: widget.onPressed == null || spinning ? null : _tap,
      icon: spinning
          ? const SizedBox.square(
              key: busySpinnerKey,
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : widget.icon,
    );
  }
}

/// 自己管 busy 狀態嘅細掣：等緊就用轉圈代替文字（闊度唔變）。
Widget busyOr(bool busy, Widget child, {double size = 14}) => busy
    ? Stack(
        alignment: Alignment.center,
        children: [
          Opacity(opacity: 0, child: child),
          SizedBox.square(
            key: busySpinnerKey,
            dimension: size,
            child: const CircularProgressIndicator(strokeWidth: 2),
          ),
        ],
      )
    : child;

/// 主要動作：撳落即刻輕震。
VoidCallback? withHaptic(VoidCallback? action) => action == null
    ? null
    : () {
        unawaited(HapticFeedback.lightImpact());
        action();
      };
