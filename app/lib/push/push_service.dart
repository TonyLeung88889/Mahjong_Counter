import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../net/api_client.dart';
import 'device_token_store.dart';
import 'push_event.dart';
import 'push_messaging.dart';

/// G-P1-04 FE：token 生命週期＋native tap → deep link。
/// 唔寫 FCM server key；`PUT /me/device-tokens` 對齊 BE 契約。
class PushService {
  PushService(
    this.api, {
    PushMessaging? messaging,
    DeviceTokenStore? tokens,
    void Function(PushRoute route)? onOpen,
  })  : messaging = messaging ?? defaultPushMessaging(),
        tokens = tokens ?? DeviceTokenStore(),
        onOpen = onOpen ?? ((_) {}) {
    api.authChanges.addListener(_onAuth);
    _channel.setMethodCallHandler(_nativeCall);
  }

  static const _channel = MethodChannel('mahjong/push');

  final ApiClient api;
  final PushMessaging messaging;
  final DeviceTokenStore tokens;
  final void Function(PushRoute route) onOpen;

  final _foreground = StreamController<PushEvent>.broadcast();
  Stream<PushEvent> get foregroundEvents => _foreground.stream;

  StreamSubscription<String>? _tokenSub;
  StreamSubscription<Map<String, dynamic>>? _msgSub;
  bool _started = false;
  bool _disposed = false;

  /// 冷啟動 tap（app 完全未開）暫存，等 MahjongApp 起好先 route。
  PushEvent? _pendingOpen;
  PushEvent? get pendingOpen => _pendingOpen;
  PushEvent? consumePendingOpen() {
    final e = _pendingOpen;
    _pendingOpen = null;
    return e;
  }

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _tokenSub = messaging.onTokenRefresh.listen((t) {
      unawaited(_registerToken(t));
    });
    _msgSub = messaging.onForegroundMessage.listen((data) {
      final e = PushEvent.fromData(data);
      if (e != null && !e.isSelf(api.me?.id)) _foreground.add(e);
    });
    // 冷啟動 extra（native 喺 Flutter ready 前已收到）
    try {
      final raw =
          await _channel.invokeMapMethod<String, dynamic>('getInitialPush');
      final e = PushEvent.fromData(raw);
      if (e != null) _pendingOpen = e;
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // web／test
    }
    await syncToken();
  }

  /// 有登入先註冊；logout 先 unregister 先至再清 session（見 ApiClient.logout）。
  Future<void> syncToken() async {
    if (_disposed) return;
    if (api.token == null || api.me == null || !api.hasServer) return;
    final cached = await tokens.read();
    final token = cached ?? await messaging.getToken();
    if (token == null || token.isEmpty) return;
    await _registerToken(token);
  }

  Future<void> _registerToken(String token) async {
    await tokens.save(token,
        platform:
            defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android');
    if (api.token == null || api.me == null || !api.hasServer) return;
    try {
      await api.registerPushDevice(
        token: token,
        platform: await tokens.platform(),
      );
    } on ApiException {
      // 離線／BE 未上：留 token，下次 authChanges／start 再送
    }
  }

  Future<void> unregister() async {
    final token = await tokens.read();
    if (token == null) return;
    try {
      await api.unregisterPushDevice(token);
    } on ApiException {
      // 伺服器作廢 auth token 時會連 device 一齊清
    }
  }

  /// OS 關咗通知：DELETE token（BE 雙保險）；開返就重新 PUT＋pushEnabled true。
  /// 用戶可另用 `PATCH /me {pushEnabled:false}` 單純 opt-out 而唔刪 token。
  Future<void> syncOptOutFromSystem() async {
    if (api.token == null || api.me == null || !api.hasServer) return;
    final enabled = await messaging.areNotificationsEnabled();
    if (!enabled) {
      await unregister();
      try {
        await api.setPushEnabled(false);
      } on ApiException {
        // 離線：OS 已經唔會彈，BE 下次 sync 再對齊
      }
    } else {
      try {
        await api.setPushEnabled(true);
      } on ApiException {
        // 離線：下次 sync 再對齊
      }
      await syncToken();
    }
  }

  /// native 叫：`onPushTap`（Map payload）／`onForegroundPush`／`onToken`。
  Future<dynamic> _nativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onPushTap':
      case 'onForegroundPush':
        final raw = call.arguments;
        final data = raw is Map
            ? raw.map((k, v) => MapEntry(k.toString(), v))
            : <String, dynamic>{};
        final e = PushEvent.fromData(data);
        if (e == null || e.isSelf(api.me?.id)) return null;
        if (call.method == 'onPushTap') {
          if (!_started) {
            _pendingOpen = e;
          } else {
            onOpen(e.route);
          }
        } else {
          _foreground.add(e);
        }
        return null;
      case 'onToken':
        final t = call.arguments?.toString();
        if (t != null && t.isNotEmpty) await _registerToken(t);
        return null;
    }
    return null;
  }

  /// QA／深鏈測試用：當收到 tap payload。
  void handleTapPayload(Map<String, dynamic> data) {
    final e = PushEvent.fromData(data);
    if (e == null || e.isSelf(api.me?.id)) return;
    onOpen(e.route);
  }

  void _onAuth() {
    if (api.token != null && api.me != null) {
      unawaited(syncToken());
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    api.authChanges.removeListener(_onAuth);
    _channel.setMethodCallHandler(null);
    await _tokenSub?.cancel();
    await _msgSub?.cancel();
    await _foreground.close();
    await messaging.dispose();
  }
}
