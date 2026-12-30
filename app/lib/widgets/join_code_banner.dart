import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/game_controller.dart';
import '../sync/sync_controller.dart';
import '../theme.dart';

/// 枱主睇／複製房間碼（同步完成後會自動監聽並即時顯示，支援麻雀枱同德州枱）。
class JoinCodeBanner extends StatefulWidget {
  const JoinCodeBanner({
    super.key,
    required this.sessionId,
    required this.game,
    this.dark = true,
  });

  final String sessionId;
  final GameController game;
  final bool dark;

  @override
  State<JoinCodeBanner> createState() => _JoinCodeBannerState();
}

class _JoinCodeBannerState extends State<JoinCodeBanner> {
  String? _code;
  bool _loading = true;
  bool _revealed = false;
  bool _regenerating = false;
  bool _revoking = false;
  bool _revoked = false;
  bool _alive = true;
  bool _fetchingRemote = false;
  SyncController? _sync;
  StreamSubscription<void>? _repoSub;

  @override
  void initState() {
    super.initState();
    _repoSub = widget.game.repo.changes.listen((_) => _refreshFromRepo());
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = SyncScope.maybeOf(context);
    if (!identical(next, _sync)) {
      _sync?.removeListener(_onSyncChanged);
      _sync = next;
      _sync?.addListener(_onSyncChanged);
    }
  }

  @override
  void dispose() {
    _alive = false;
    _sync?.removeListener(_onSyncChanged);
    _repoSub?.cancel();
    super.dispose();
  }

  void _onSyncChanged() {
    if (!mounted || !_alive || _revoked) return;
    if (_code == null) {
      _refreshFromRepo(allowRemoteFallback: _sync?.state != SyncState.syncing);
    }
  }

  Future<void> _refreshFromRepo({bool allowRemoteFallback = false}) async {
    if (!mounted || !_alive || _revoked) return;
    final repo = widget.game.repo;
    var code = await repo.joinCodeOf(widget.sessionId);
    if (code == null && allowRemoteFallback && !_fetchingRemote) {
      _fetchingRemote = true;
      try {
        final raw = await widget.game.api?.session(widget.sessionId);
        code = raw?['joinCode'] as String?;
        if (code != null && code.isNotEmpty) {
          await repo.saveJoinCode(widget.sessionId, code);
        }
      } on Object {
        // ignore
      } finally {
        _fetchingRemote = false;
      }
    }
    if (!mounted || !_alive) return;
    if (code != null && code.isNotEmpty && code != _code) {
      setState(() {
        _code = code;
        _loading = false;
      });
    } else if (_loading && _sync?.state != SyncState.syncing) {
      setState(() => _loading = false);
    }
  }

  Future<void> _load() async {
    final repo = widget.game.repo;
    var code = await repo.joinCodeOf(widget.sessionId);
    if (code == null) {
      if (!mounted || !_alive) return;
      SyncScope.read(context)?.kick().ignore();
      await Future<void>.delayed(Duration.zero);
      if (!mounted || !_alive) return;
      code = await repo.joinCodeOf(widget.sessionId);
      if (code == null) {
        try {
          final raw = await widget.game.api?.session(widget.sessionId);
          code = raw?['joinCode'] as String?;
          if (code != null && code.isNotEmpty) {
            await repo.saveJoinCode(widget.sessionId, code);
          }
        } on Object {
          // ignore
        }
      }
    }
    if (!mounted || !_alive) return;
    setState(() {
      _code = (code != null && code.isNotEmpty) ? code : null;
      _loading = false;
    });
  }

  Future<void> _regenerate() async {
    if (_regenerating || _revoking) return;
    final api = widget.game.api;
    if (api == null) return;
    setState(() => _regenerating = true);
    try {
      final next = await api.regenerateJoinCode(widget.sessionId);
      if (next != null && next.isNotEmpty) {
        await widget.game.repo.saveJoinCode(widget.sessionId, next);
        if (mounted && _alive) {
          setState(() {
            _code = next;
            _revoked = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已更新房間碼（舊碼已失效）')),
          );
        }
      }
    } on Object {
      if (mounted && _alive) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('重設房間碼失敗，請稍後再試')),
        );
      }
    } finally {
      if (mounted && _alive) setState(() => _regenerating = false);
    }
  }

  Future<void> _revoke() async {
    if (_regenerating || _revoking) return;
    final api = widget.game.api;
    if (api == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤銷房間碼？'),
        content: const Text('撤銷後呢個房間碼會即時失效，其他人唔可以再用舊碼入房；隨時可以再重設新碼。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('撤銷'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || !_alive) return;
    setState(() => _revoking = true);
    try {
      await api.revokeJoinCode(widget.sessionId);
      await widget.game.repo.saveJoinCode(widget.sessionId, null);
      if (mounted && _alive) {
        setState(() {
          _code = null;
          _revoked = true;
          _revealed = false;
        });
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('房間碼已撤銷'),
              duration: Duration(seconds: 3),
            ),
          );
      }
    } on Object {
      if (mounted && _alive) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('撤銷房間碼失敗，請稍後再試')),
        );
      }
    } finally {
      if (mounted && _alive) setState(() => _revoking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.dark ? AppColors.goldSoft : AppColors.feltDeep;
    final textStyle = TextStyle(
      color: fg,
      fontSize: 13,
      fontWeight: widget.dark ? FontWeight.normal : FontWeight.w700,
    );

    Widget wrapLight(Widget child) {
      if (widget.dark) return child;
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(
          color: AppColors.goldSoft.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.gold.withValues(alpha: 0.7)),
        ),
        child: child,
      );
    }

    if ((_loading || _sync?.state == SyncState.syncing) && _code == null) {
      return wrapLight(
        Padding(
          padding: EdgeInsets.only(bottom: widget.dark ? 6 : 0),
          child: Text('房間碼產生中…', style: textStyle),
        ),
      );
    }
    if (_code == null) {
      if (!_revoked) return const SizedBox.shrink();
      return wrapLight(
        Padding(
          key: const Key('join-code-revoked-banner'),
          padding: widget.dark
              ? const EdgeInsets.fromLTRB(16, 0, 8, 8)
              : EdgeInsets.zero,
          child: Row(
            children: [
              Icon(Icons.block, color: fg, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '房間碼已撤銷（可隨時重設新碼）',
                  style: textStyle,
                ),
              ),
              TextButton.icon(
                key: const Key('regenerate-join-code'),
                onPressed: _regenerating ? null : _regenerate,
                icon: Icon(Icons.refresh, color: fg, size: 16),
                label: Text('重設', style: textStyle),
              ),
            ],
          ),
        ),
      );
    }
    final maskedCode = '•' * _code!.length;
    return wrapLight(
      Padding(
        key: const Key('join-code-banner'),
        padding: widget.dark
            ? const EdgeInsets.fromLTRB(16, 0, 8, 8)
            : EdgeInsets.zero,
        child: Row(
          children: [
            Icon(Icons.vpn_key, color: fg, size: 17),
            const SizedBox(width: 6),
            Expanded(
              child: InkWell(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: _code!));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                      ..clearSnackBars()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('已複製房間碼'),
                          duration: Duration(seconds: 3),
                        ),
                      );
                  }
                },
                child: Text(
                  '房間碼 ${_revealed ? _code! : maskedCode}（12小時有效，找數後失效）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textStyle,
                ),
              ),
            ),
            IconButton(
              key: const Key('toggle-join-code-visibility'),
              tooltip: _revealed ? '隱藏房間碼' : '顯示房間碼',
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() => _revealed = !_revealed),
              icon: Icon(
                _revealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                color: fg,
                size: 18,
              ),
            ),
            IconButton(
              key: const Key('copy-join-code'),
              tooltip: '複製房間碼',
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _code!));
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                    ..clearSnackBars()
                    ..showSnackBar(
                      const SnackBar(
                        content: Text('已複製房間碼'),
                        duration: Duration(seconds: 3),
                      ),
                    );
                }
              },
              icon: Icon(Icons.copy, color: fg, size: 16),
            ),
            IconButton(
              key: const Key('regenerate-join-code'),
              tooltip: '重設房間碼',
              visualDensity: VisualDensity.compact,
              onPressed: (_regenerating || _revoking) ? null : _regenerate,
              icon: _regenerating
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: fg,
                      ),
                    )
                  : Icon(Icons.refresh, color: fg, size: 18),
            ),
            IconButton(
              key: const Key('revoke-join-code'),
              tooltip: '撤銷房間碼',
              visualDensity: VisualDensity.compact,
              onPressed: (_regenerating || _revoking) ? null : _revoke,
              icon: _revoking
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: fg,
                      ),
                    )
                  : Icon(Icons.block, color: fg, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
