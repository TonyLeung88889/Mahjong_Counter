// 長期登入 + 記住我：token／密碼只入加密存放，開 App 自動還原。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const user = {
  'id': 'u1',
  'username': 'ming',
  'displayName': '阿明',
  'emailVerified': true,
};

/// 假伺服器：記住收過咩 request。
class FakeServer {
  final calls = <String>[];
  String valid = 't1';
  bool offline = false;
  int issued = 1;

  MockClient get client => MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (offline) throw http.ClientException('offline');
        final auth = req.headers['authorization'];
        http.Response resp(Object body, int code) =>
            http.Response(jsonEncode(body), code, headers: {
              'content-type': 'application/json; charset=utf-8',
            });
        http.Response ok(Object body) => resp(body, 200);
        final unauthorized = resp({'error': '未登入'}, 401);
        switch (req.url.path) {
          case '/health':
            return ok({'ok': true});
          case '/login':
            final b = jsonDecode(req.body) as Map;
            if (b['password'] != 'pw') {
              return resp({'error': '用戶名或密碼唔啱'}, 401);
            }
            valid = 't${++issued}';
            return ok({'token': valid, 'user': user});
          case '/me':
            return auth == 'Bearer $valid' ? ok(user) : unauthorized;
          case '/auth/refresh':
            if (auth != 'Bearer $valid') return unauthorized;
            valid = 't${++issued}';
            return ok({'token': valid, 'user': user});
          case '/logout':
            valid = '';
            return ok({'ok': true});
        }
        return http.Response('{}', 404);
      });
}

Future<T> withServer<T>(FakeServer s, Future<T> Function() body) =>
    http.runWithClient(body, () => s.client);

void main() {
  late FakeServer server;
  late MemoryCredentialStore store;
  var now = DateTime(2026, 10, 1);
  ApiClient client() => ApiClient(store: store, clock: () => now);
  Future<ApiClient> fresh() async {
    final a = client();
    await a.load();
    return a;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({'server_url': 'https://mj.test'});
    server = FakeServer();
    store = MemoryCredentialStore();
    now = DateTime(2026, 10, 1);
  });

  Future<void> expectPrefsHaveNoSecrets() async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys()) {
      final v = '${p.get(k)}';
      expect(v, isNot(contains('pw')), reason: k);
      expect(k, isNot(contains('token')), reason: k);
      expect(v, isNot(matches(RegExp(r'^t\d+$'))), reason: k);
    }
  }

  test('登入後重開 App 自動還原，唔使再登入', () async {
    await withServer(server, () async {
      await (await fresh()).login(identifier: 'ming', password: 'pw');
      final again = client();
      await again.load();
      expect(again.me?.displayName, '阿明');
      expect(again.token, server.valid);
      expect(server.calls.where((c) => c == 'POST /login').length, 1);
    });
    await expectPrefsHaveNoSecrets();
  });

  test('離線開 App：保持登入，用上次個人資料', () async {
    await withServer(server, () async {
      await (await fresh()).login(identifier: 'ming', password: 'pw');
      server.offline = true;
      final again = client();
      await again.load();
      expect(again.me?.id, 'u1');
      expect(again.token, isNotNull);
      expect(again.sessionExpired, isFalse);
    });
  });

  test('token 真係過期（401）先要重新登入；記住我保留', () async {
    await withServer(server, () async {
      await (await fresh())
          .login(identifier: 'ming', password: 'pw', remember: true);
      server.valid = 'server-forgot-it';
      final again = client();
      await again.load();
      expect(again.me, isNull);
      expect(again.token, isNull);
      expect(again.sessionExpired, isTrue);
      final r = await again.rememberedLogin();
      expect(r.remember, isTrue);
      expect(r.username, 'ming');
      expect(r.password, 'pw');
    });
  });

  test('用咗 7 日以上自動換新 token', () async {
    await withServer(server, () async {
      await (await fresh()).login(identifier: 'ming', password: 'pw');
      final first = server.valid;
      now = now.add(const Duration(days: 3));
      final a = client();
      await a.load();
      expect(a.token, first); // 未夠 7 日唔換
      now = now.add(const Duration(days: 5));
      final b = client();
      await b.load();
      expect(server.calls, contains('POST /auth/refresh'));
      expect(b.token, isNot(first));
      expect(b.token, server.valid);
      // 新 token 已存低，下次開照用
      final c = client();
      await c.load();
      expect(c.me?.id, 'u1');
    });
  });

  test('登出清 session 但保留記住我；唔剔記住我就清走帳號密碼', () async {
    await withServer(server, () async {
      final api = await fresh();
      await api.login(identifier: 'ming', password: 'pw', remember: true);
      await api.logout();
      expect(api.me, isNull);
      expect(api.token, isNull);
      expect(server.calls, contains('POST /logout'));
      final again = client();
      await again.load();
      expect(again.me, isNull);
      expect((await again.rememberedLogin()).password, 'pw');

      await again.login(identifier: 'ming', password: 'pw', remember: false);
      final r = await again.rememberedLogin();
      expect(r.remember, isFalse);
      expect(r.username, isNull);
      expect(r.password, isNull);
      expect(store.values.keys, isNot(contains('remember_pass')));
    });
    await expectPrefsHaveNoSecrets();
  });

  test('登入失敗唔會改記住我', () async {
    await withServer(server, () async {
      final api = await fresh();
      await api.setRemembered(true, username: 'ming', password: 'pw');
      await expectLater(
        api.login(identifier: 'ming', password: 'wrong', remember: false),
        throwsA(isA<ApiException>()),
      );
      expect((await api.rememberedLogin()).remember, isTrue);
    });
  });

  test('舊版 SharedPreferences 入面嘅 token 搬去加密存放', () async {
    SharedPreferences.setMockInitialValues(
        {'server_url': 'https://mj.test', 'auth_token': 't1'});
    await withServer(server, () async {
      final api = await fresh();
      await api.load();
      expect(api.me?.id, 'u1');
      expect(store.values['auth_token'], 't1');
    });
    final p = await SharedPreferences.getInstance();
    expect(p.getString('auth_token'), isNull);
  });
}
