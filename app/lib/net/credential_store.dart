import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 敏感資料（登入 token、記住我嘅帳號密碼）嘅存放位。
/// App 用 [SecureCredentialStore]（Android Keystore／iOS Keychain）；
/// 測試用 [MemoryCredentialStore]。永遠唔會寫入 SharedPreferences。
abstract class CredentialStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore([FlutterSecureStorage? storage])
      : _s = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) async {
    try {
      return await _s.read(key: key);
    } catch (_) {
      // Keystore 壞咗（例如還原備份後）：當冇存過，唔好令 App 開唔到
      return null;
    }
  }

  @override
  Future<void> write(String key, String? value) async {
    try {
      if (value == null) {
        await _s.delete(key: key);
      } else {
        await _s.write(key: key, value: value);
      }
    } catch (_) {}
  }
}

/// 網頁版：真 token 放伺服器設嘅 HttpOnly cookie（JavaScript 讀唔到，XSS 偷唔走），
/// 呢度只係記住「已登入」嘅記號（[webCookieToken]）同時間，冇任何秘密。
class WebCredentialStore implements CredentialStore {
  static const _prefix = 'cred_';

  /// 唔准存落瀏覽器嘅 key（例如記住我嘅密碼）。
  static const blocked = {'remember_pass'};

  @override
  Future<String?> read(String key) async {
    if (blocked.contains(key)) return null;
    return (await SharedPreferences.getInstance()).getString('$_prefix$key');
  }

  @override
  Future<void> write(String key, String? value) async {
    final p = await SharedPreferences.getInstance();
    if (value == null || blocked.contains(key)) {
      await p.remove('$_prefix$key');
    } else {
      await p.setString('$_prefix$key', value);
    }
  }
}

/// 網頁版 token 記號：真 token 喺 HttpOnly cookie（同伺服器 `webCookieToken` 一樣）。
const webCookieToken = 'web-cookie';

class MemoryCredentialStore implements CredentialStore {
  MemoryCredentialStore([Map<String, String>? initial])
      : values = {...?initial};
  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}

/// 「記住我」記低嘅登入資料。
class RememberedLogin {
  const RememberedLogin({
    required this.remember,
    this.username,
    this.password,
  });
  final bool remember;
  final String? username;
  final String? password;
}
