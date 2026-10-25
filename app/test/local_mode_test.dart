// 冇設定伺服器 = 本機模式：唔會連網，即刻回「本機模式」錯誤。
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/net/server_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 冇內置網址（`SERVER_URL` 空）嘅 build。
const localOnly = ServerConfig(builtInUrl: '', allowCustom: true);

void main() {
  test('預設本機模式，所有網絡功能即刻停用', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient(store: MemoryCredentialStore(), server: localOnly);
    await api.load();
    expect(api.hasServer, isFalse);
    expect(api.me, isNull);
    expect(await api.ping(), isFalse);
    await expectLater(
      api.friends(),
      throwsA(isA<ApiException>()
          .having((e) => e.isOffline, 'isOffline', isTrue)
          .having((e) => e.message, 'message', contains('本機模式'))),
    );
    await expectLater(api.fetchAvatar('x'), throwsA(isA<ApiException>()));
  });

  test('舊 token 喺本機模式唔會觸發網絡', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient(
        store: MemoryCredentialStore({'auth_token': 't'}), server: localOnly);
    await api.load();
    expect(api.me, isNull);
    expect(api.token, 't'); // 保留，之後填返伺服器再用
  });

  test('填地址開伺服器模式；清空返本機模式', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient(store: MemoryCredentialStore(), server: localOnly);
    await api.load();
    await api.setBaseUrl('https://mahjong.example.com/');
    expect(api.hasServer, isTrue);
    expect(api.baseUrl, 'https://mahjong.example.com');
    await api.setBaseUrl('  ');
    expect(api.hasServer, isFalse);
    final again = ApiClient(store: MemoryCredentialStore(), server: localOnly);
    await again.load();
    expect(again.hasServer, isFalse);
  });
}
