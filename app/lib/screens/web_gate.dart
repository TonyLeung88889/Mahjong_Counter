import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../theme.dart';
import 'email_screens.dart';
import 'login_screen.dart';

/// 網頁版登入閘：未登入、未驗證電郵、或者伺服器未確認（例如 token 過期）
/// 之前，乜都唔顯示，只有登入／註冊／驗證電郵／忘記密碼。
/// 手機 App 唔用呢個（照舊可以離線、唔登入記分）。
class WebAuthGate extends StatefulWidget {
  const WebAuthGate({
    super.key,
    required this.api,
    required this.repo,
    required this.child,
  });
  final ApiClient api;
  final GameRepository repo;

  /// 登入咗先顯示嘅成個 App。
  final Widget child;

  /// 本機資料屬於邊個帳號（換帳號就清走，唔會見到上一個人嘅牌局）。
  static const ownerKey = 'web_data_owner';

  @override
  State<WebAuthGate> createState() => _WebAuthGateState();
}

class _WebAuthGateState extends State<WebAuthGate> {
  bool _checking = false;
  String? _readyFor;
  String? _preparing;

  ApiClient get api => widget.api;

  @override
  void initState() {
    super.initState();
    api.authChanges.addListener(_changed);
    if (api.token != null && !api.onlineConfirmed) unawaited(_check());
  }

  @override
  void dispose() {
    api.authChanges.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!api.webSignedIn) {
      _readyFor = null;
      _preparing = null;
    }
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      await api.restoreOnline().timeout(const Duration(seconds: 20));
    } catch (_) {}
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _prepare(String userId) async {
    if (_preparing == userId) return;
    _preparing = userId;
    final p = await SharedPreferences.getInstance();
    if (p.getString(WebAuthGate.ownerKey) != userId) {
      await widget.repo.wipeAll();
      await p.setString(WebAuthGate.ownerKey, userId);
    }
    if (mounted) setState(() => _readyFor = userId);
  }

  Future<void> _logout() async {
    _readyFor = null;
    _preparing = null;
    try {
      await widget.repo.wipeAll();
      final p = await SharedPreferences.getInstance();
      await p.remove(WebAuthGate.ownerKey);
    } catch (_) {}
    try {
      await api.setRemembered(false);
      await api.logout();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final me = api.me;
    if (api.webSignedIn && me != null) {
      if (_readyFor == me.id) return widget.child;
      unawaited(_prepare(me.id));
      return _app(const _Busy());
    }
    final Widget home;
    if (api.token != null && _checking) {
      home = const _Busy();
    } else if (api.token != null && me != null && api.onlineConfirmed) {
      home = _VerifyFirst(api: api, onLogout: _logout);
    } else if (api.token != null) {
      home = _Offline(onRetry: _check, onLogout: _logout);
    } else {
      home = LoginScreen(
        key: const Key('web-login'),
        api: api,
        onDone: () => setState(() {}),
      );
    }
    return _app(home);
  }

  Widget _app(Widget home) => MaterialApp(
        title: '麻雀發燒友',
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'HK'),
        supportedLocales: const [
          Locale('zh', 'HK'),
          Locale('zh', 'TW'),
          Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
          Locale('en'),
        ],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(),
        home: home,
      );
}

class _Busy extends StatelessWidget {
  const _Busy();

  @override
  Widget build(BuildContext context) => const Scaffold(
        key: Key('web-gate-busy'),
        backgroundColor: AppColors.paper,
        body: Center(child: CircularProgressIndicator()),
      );
}

class _VerifyFirst extends StatelessWidget {
  const _VerifyFirst({required this.api, required this.onLogout});
  final ApiClient api;
  final Future<void> Function() onLogout;

  @override
  Widget build(BuildContext context) {
    final email = api.me?.pendingEmail ?? api.me?.email;
    return Scaffold(
      key: const Key('web-verify-first'),
      appBar: AppBar(title: const Text('驗證電郵')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(email == null ? '要先加電郵同驗證先用得' : '驗證咗 $email 先用得'),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('web-verify-open'),
            onPressed: () => email == null
                ? Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => AddEmailScreen(api: api)))
                : Navigator.of(context).push<bool>(MaterialPageRoute(
                    builder: (_) => EmailCodeScreen(api: api, email: email))),
            child: Text(email == null ? '加電郵' : '輸入驗證碼'),
          ),
          TextButton(onPressed: onLogout, child: const Text('登出')),
        ],
      ),
    );
  }
}

class _Offline extends StatelessWidget {
  const _Offline({required this.onRetry, required this.onLogout});
  final Future<void> Function() onRetry;
  final Future<void> Function() onLogout;

  @override
  Widget build(BuildContext context) => Scaffold(
        key: const Key('web-offline'),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('連唔到伺服器'),
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('再試')),
              TextButton(onPressed: onLogout, child: const Text('登出')),
            ],
          ),
        ),
      );
}
