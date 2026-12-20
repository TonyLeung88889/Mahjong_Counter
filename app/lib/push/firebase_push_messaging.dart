import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'push_messaging.dart';

/// 真正 FCM（BE 用 Legacy server key 推 data message）。
/// `google-services.json` 由 DevOps 放 `android/app/`（**唔入筆記／群**）。
/// 未設 Firebase 時所有 call 安全失敗，App 照記分。
class FirebasePushMessaging implements PushMessaging {
  FirebasePushMessaging();

  FirebaseMessaging? _fcm;
  bool _tried = false;
  final _tokenRefresh = StreamController<String>.broadcast();
  final _foreground = StreamController<Map<String, dynamic>>.broadcast();
  StreamSubscription? _tokenSub;
  StreamSubscription? _msgSub;

  Future<FirebaseMessaging?> _ensure() async {
    if (_tried) return _fcm;
    _tried = true;
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return null;
    try {
      // 冇 google-services.json 會喺度拋——唔好炸 App
      await Firebase.initializeApp().timeout(const Duration(seconds: 6));
      final fcm = FirebaseMessaging.instance;
      _fcm = fcm;
      // ignore: deprecated_member_use
      _tokenSub = fcm.onTokenRefresh.listen(_tokenRefresh.add);
      _msgSub = FirebaseMessaging.onMessage.listen((m) {
        if (m.data.isNotEmpty) _foreground.add(m.data);
      });
      // iOS 要問授權先收得到；Android 13+ 由 native channel 問
      if (Platform.isIOS) {
        await fcm.requestPermission();
      }
      return fcm;
    } catch (e) {
      debugPrint('[push] Firebase 未就緒：$e');
      return null;
    }
  }

  @override
  Future<String?> getToken() async {
    final fcm = await _ensure();
    if (fcm == null) return null;
    try {
      // ignore: deprecated_member_use
      return await fcm.getToken().timeout(const Duration(seconds: 8));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> requestPermission() async {
    final fcm = await _ensure();
    if (fcm == null) return false;
    try {
      if (Platform.isIOS) {
        final s = await fcm.requestPermission();
        return s.authorizationStatus == AuthorizationStatus.authorized ||
            s.authorizationStatus == AuthorizationStatus.provisional;
      }
      return await fcm.isSupported();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> areNotificationsEnabled() async {
    // Android 以 NotificationManagerCompat 為準（Noop 有 channel；呢度交返 native）
    return NoopPushMessaging().areNotificationsEnabled();
  }

  @override
  Future<void> openSystemNotificationSettings() =>
      NoopPushMessaging().openSystemNotificationSettings();

  @override
  Stream<String> get onTokenRefresh => _tokenRefresh.stream;

  @override
  Stream<Map<String, dynamic>> get onForegroundMessage => _foreground.stream;

  @override
  Future<void> dispose() async {
    await _tokenSub?.cancel();
    await _msgSub?.cancel();
    await _tokenRefresh.close();
    await _foreground.close();
  }
}
