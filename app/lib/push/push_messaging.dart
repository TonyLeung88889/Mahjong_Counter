import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'firebase_push_messaging.dart';

/// FlutterFire 未接（BE／DevOps FCM server＋google-services.json 先係前提）。
/// 呢層定死介面：Firebase 到咗換實作，業務層唔使改。
abstract class PushMessaging {
  Future<String?> getToken();
  Future<bool> requestPermission();
  Future<bool> areNotificationsEnabled();
  Future<void> openSystemNotificationSettings();
  Stream<String> get onTokenRefresh;

  /// 前景 data message；tap／背景由 native 經 MethodChannel 直送 [PushService]。
  Stream<Map<String, dynamic>> get onForegroundMessage;

  Future<void> dispose();
}

/// 開發／未設 Firebase：安全 no-op（唔會 crash，亦唔會呃人話收到推播）。
/// Token 由真 FirebaseMessaging 提供；冇 google-services.json 就唔會亂推。
class NoopPushMessaging implements PushMessaging {
  @override
  Future<String?> getToken() async => null;

  @override
  Future<bool> requestPermission() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final r = await const MethodChannel('mahjong/push')
          .invokeMethod<bool>('requestPermission');
      return r ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> areNotificationsEnabled() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final r = await const MethodChannel('mahjong/push')
          .invokeMethod<bool>('areNotificationsEnabled');
      return r ?? true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Future<void> openSystemNotificationSettings() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await const MethodChannel('mahjong/push')
          .invokeMethod<void>('openNotificationSettings');
    } on PlatformException {
      // 舊機 fallback：App 詳情頁（native 已處理）
    } on MissingPluginException {
      // web／test 冇 channel
    }
  }

  @override
  Stream<String> get onTokenRefresh => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get onForegroundMessage => const Stream.empty();

  @override
  Future<void> dispose() async {}
}

/// 預設用真 FCM；未設 google-services 時內部安全 no-op。
PushMessaging defaultPushMessaging() => FirebasePushMessaging();
