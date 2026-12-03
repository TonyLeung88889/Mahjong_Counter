import 'package:shared_preferences/shared_preferences.dart';

/// 登入前／logout 後暫存 FCM token；有 token＋有登入就送 `PUT /me/device-tokens`。
/// 呢度唔存秘密（FCM token 唔係密碼，但當半敏感處理：只送自己 server）。
class DeviceTokenStore {
  static const _key = 'fcm_token';
  static const _platformKey = 'fcm_platform';

  Future<String?> read() async =>
      (await SharedPreferences.getInstance()).getString(_key);

  Future<void> save(String token, {String platform = 'android'}) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, token);
    await p.setString(_platformKey, platform);
  }

  Future<String> platform() async =>
      (await SharedPreferences.getInstance()).getString(_platformKey) ??
      'android';

  Future<void> clear() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_key);
    await p.remove(_platformKey);
  }
}
