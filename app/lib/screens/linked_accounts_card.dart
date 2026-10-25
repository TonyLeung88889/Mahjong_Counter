import 'package:flutter/material.dart';

import '../auth/social_sign_in.dart';
import '../net/api_client.dart';
import '../theme.dart';
import '../widgets/ui.dart';

const _providers = [
  ('google', 'Google', Icons.g_mobiledata),
  ('apple', 'Apple', Icons.apple),
];

/// 「連結帳號」：顯示已連結嘅 Google／Apple，可以連結或者解除。
/// 最後一個登入方法唔可以解除（伺服器都會擋）。
class LinkedAccountsCard extends StatefulWidget {
  const LinkedAccountsCard(
      {super.key, required this.api, required this.social});
  final ApiClient api;
  final SocialSignIn social;

  @override
  State<LinkedAccountsCard> createState() => _LinkedAccountsCardState();
}

class _LinkedAccountsCardState extends State<LinkedAccountsCard> {
  LinkedIdentities? _ids;
  bool _offline = false;
  String? _busy;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final ids = await widget.api.identities();
      if (mounted) {
        setState(() {
          _ids = ids;
          _offline = false;
        });
      }
    } on ApiException {
      if (mounted) setState(() => _offline = true);
    }
  }

  Future<void> _run(
      String provider, Future<LinkedIdentities?> Function() f) async {
    setState(() {
      _busy = provider;
      _error = null;
    });
    try {
      final ids = await f();
      if (ids != null && mounted) setState(() => _ids = ids);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '連結失敗');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _link(String provider) => _run(provider, () async {
        final cred = provider == 'google'
            ? await widget.social.google()
            : await widget.social.apple(widget.api.baseUrl);
        return cred == null ? null : widget.api.linkIdentity(cred);
      });

  Future<void> _unlink(String provider) =>
      _run(provider, () => widget.api.unlinkIdentity(provider));

  bool _available(String provider) => provider == 'google'
      ? widget.social.googleAvailable
      : widget.social.appleAvailable(widget.api.baseUrl);

  @override
  Widget build(BuildContext context) {
    final ids = _ids;
    final rows = [
      for (final (id, name, icon) in _providers)
        if (ids?.of(id) != null || _available(id)) (id, name, icon),
    ];
    if (ids == null && !_offline) return const SizedBox.shrink();
    if (ids != null && rows.isEmpty) return const SizedBox.shrink();
    return PaperCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '連結帳號',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          if (_offline && ids == null)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('離線'),
            ),
          if (ids != null)
            for (final (id, name, icon) in rows)
              _ProviderRow(
                key: Key('linked-$id'),
                icon: icon,
                name: name,
                email: ids.of(id)?.email,
                linked: ids.of(id) != null,
                busy: _busy == id,
                canUnlink: ids.canUnlink(id),
                onLink:
                    _busy == null && _available(id) ? () => _link(id) : null,
                onUnlink: _busy == null ? () => _unlink(id) : null,
              ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: const TextStyle(color: AppColors.lacquer),
              ),
            ),
        ],
      ),
    );
  }
}

class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    super.key,
    required this.icon,
    required this.name,
    required this.email,
    required this.linked,
    required this.busy,
    required this.canUnlink,
    required this.onLink,
    required this.onUnlink,
  });

  final IconData icon;
  final String name;
  final String? email;
  final bool linked;
  final bool busy;
  final bool canUnlink;
  final VoidCallback? onLink;
  final VoidCallback? onUnlink;

  @override
  Widget build(BuildContext context) {
    final subtitle = linked ? (email ?? '已連結') : '未連結';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(icon, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(color: Color(0x991C140E), fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (busy)
            const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (linked)
            TextButton(
              onPressed: canUnlink ? onUnlink : null,
              child: const Text('解除'),
            )
          else
            OutlinedButton(onPressed: onLink, child: const Text('連結')),
        ],
      ),
    );
  }
}
