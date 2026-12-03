// G-P1-04：推播 payload parse／deep link／token lifecycle（mock messaging）。
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mahjong_counter/net/api_client.dart';
import 'package:mahjong_counter/net/credential_store.dart';
import 'package:mahjong_counter/push/device_token_store.dart';
import 'package:mahjong_counter/push/push_event.dart';
import 'package:mahjong_counter/push/push_messaging.dart';
import 'package:mahjong_counter/push/push_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeMessaging implements PushMessaging {
  String? token;
  bool notificationsEnabled = true;
  bool permissionGranted = false;
  int openSettingsCount = 0;
  final tokenRefresh = StreamController<String>.broadcast();
  final foreground = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Future<String?> getToken() async => token;

  @override
  Future<bool> requestPermission() async {
    permissionGranted = true;
    return true;
  }

  @override
  Future<bool> areNotificationsEnabled() async => notificationsEnabled;

  @override
  Future<void> openSystemNotificationSettings() async {
    openSettingsCount++;
  }

  @override
  Stream<String> get onTokenRefresh => tokenRefresh.stream;

  @override
  Stream<Map<String, dynamic>> get onForegroundMessage => foreground.stream;

  @override
  Future<void> dispose() async {
    await tokenRefresh.close();
    await foreground.close();
  }
}

const me = {
  'id': 'u-b',
  'username': 'bob',
  'displayName': 'B',
  'emailVerified': true,
};

Future<ApiClient> signedIn() async {
  SharedPreferences.setMockInitialValues({
    'server_url': 'https://mj.test',
    'me_cache': jsonEncode(me),
  });
  final api = ApiClient(
    store: MemoryCredentialStore({
      'auth_token': 'tok',
      'auth_token_at': '${DateTime.now().millisecondsSinceEpoch}',
    }),
  );
  await api.load(online: false);
  return api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('payload parse', () {
    test('記鋪 → session route', () {
      final e = PushEvent.fromData({
        'type': 'hand.recorded',
        'sessionId': 's1',
        'actorUserId': 'u-a',
      })!;
      expect(e.type, PushEventType.handRecorded);
      expect(e.route.kind, PushRouteKind.session);
      expect(e.route.sessionId, 's1');
      expect(e.isSelf('u-a'), isTrue);
      expect(e.isSelf('u-b'), isFalse);
    });

    test('更正 → session＋correction flow', () {
      final e = PushEvent.fromData({
        'type': 'correction.requested',
        'sessionId': 's2',
        'correctionId': 'c9',
      })!;
      expect(e.type, PushEventType.correctionRequested);
      expect(e.route.flow, PushEventType.correctionRequested);
      expect(e.correctionId, 'c9');
    });

    test('好友邀請 → friends（唔使 sessionId）', () {
      final e = PushEvent.fromData({'type': 'friend.invite'})!;
      expect(e.route.kind, PushRouteKind.friends);
      expect(e.route.sessionId, isNull);
    });

    test('找數 → session＋settlement flow', () {
      final e = PushEvent.fromData({
        'type': 'settlement.produced',
        'sessionId': 's3',
      })!;
      expect(e.route.flow, PushEventType.settlementGenerated);
    });

    test('缺 sessionId／未知 type 唔開', () {
      expect(PushEvent.fromData({'type': 'hand.recorded'}), isNull);
      expect(PushEvent.fromData({'type': 'billing.rtdn', 'sessionId': 's'}),
          isNull);
      expect(PushEvent.fromData(null), isNull);
    });

    test('短名 alias 都接', () {
      expect(PushEventType.parse('hand.recorded'), PushEventType.handRecorded);
      expect(PushEventType.parse('friend.invite'), PushEventType.friendInvite);
    });
  });

  group('token lifecycle', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({
        'server_url': 'https://mj.test',
        'me_cache': jsonEncode(me),
      });
    });

    test('登入後 PUT /me/device-tokens；logout 先 DELETE', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/me/device-tokens' && req.method == 'PUT') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['token'], 'fcm-1');
          expect(body['platform'], isNotEmpty);
          return http.Response(jsonEncode({'ok': true, 'id': 'd1'}), 200);
        }
        if (req.url.path == '/me/device-tokens' && req.method == 'DELETE') {
          return http.Response('{}', 200);
        }
        if (req.url.path == '/logout') return http.Response('{}', 200);
        return http.Response(jsonEncode(me), 200);
      });

      await http.runWithClient(() async {
        final api = await signedIn();
        final messaging = FakeMessaging()..token = 'fcm-1';
        final push = PushService(api, messaging: messaging);
        api.pendingPushToken = push.tokens.read;
        await push.start();
        expect(calls, contains('PUT /me/device-tokens'));

        await api.logout();
        expect(calls.indexOf('DELETE /me/device-tokens'),
            lessThan(calls.indexOf('POST /logout')));
        await push.dispose();
      }, () => client);
    });

    test('未登入唔註冊 token', () async {
      SharedPreferences.setMockInitialValues({'server_url': 'https://mj.test'});
      final api = ApiClient(store: MemoryCredentialStore());
      await api.load(online: false);
      var posts = 0;
      final client = MockClient((req) async {
        if (req.method == 'PUT') posts++;
        return http.Response('{}', 200);
      });
      await http.runWithClient(() async {
        final messaging = FakeMessaging()..token = 'fcm-x';
        final push = PushService(api, messaging: messaging);
        await push.start();
        expect(posts, 0);
        await push.dispose();
      }, () => client);
    });

    test('token refresh 再送新 token', () async {
      final tokens = <String>[];
      final client = MockClient((req) async {
        if (req.url.path == '/me/device-tokens') {
          tokens.add((jsonDecode(req.body) as Map)['token'] as String);
        }
        return http.Response('{}', 200);
      });
      await http.runWithClient(() async {
        final api = await signedIn();
        final messaging = FakeMessaging()..token = 'old';
        final push = PushService(api, messaging: messaging);
        await push.start();
        messaging.tokenRefresh.add('new-token');
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        expect(tokens, contains('old'));
        expect(tokens, contains('new-token'));
        await push.dispose();
      }, () => client);
    });

    test('DeviceTokenStore 持久化', () async {
      final store = DeviceTokenStore();
      await store.save('t-1', platform: 'android');
      expect(await store.read(), 't-1');
      expect(await store.platform(), 'android');
      await store.clear();
      expect(await store.read(), isNull);
    });
  });

  group('deep link dispatch', () {
    test('tap 四類事件去啱 route', () async {
      final api = await signedIn();
      final opened = <PushRoute>[];
      final push = PushService(
        api,
        messaging: FakeMessaging(),
        onOpen: opened.add,
      );
      push.handleTapPayload({'type': 'hand.recorded', 'sessionId': 's1'});
      push.handleTapPayload({'type': 'friend.invite'});
      push.handleTapPayload({'type': 'settlement.produced', 'sessionId': 's3'});
      push.handleTapPayload(
          {'type': 'correction.requested', 'sessionId': 's2'});
      expect(opened, hasLength(4));
      expect(opened[0].sessionId, 's1');
      expect(opened[1].kind, PushRouteKind.friends);
      expect(opened[2].flow, PushEventType.settlementGenerated);
      expect(opened[3].flow, PushEventType.correctionRequested);
      await push.dispose();
    });

    test('自己觸發唔開（actor 自抑）', () async {
      final api = await signedIn();
      var opened = 0;
      final push = PushService(
        api,
        messaging: FakeMessaging(),
        onOpen: (_) => opened++,
      );
      push.handleTapPayload({
        'type': 'hand.recorded',
        'sessionId': 's1',
        'actorUserId': 'u-b', // 同 me 一樣
      });
      expect(opened, 0);
      await push.dispose();
    });

    test('OS 關閉通知狀態可讀；可開系統設定', () async {
      final messaging = FakeMessaging()..notificationsEnabled = false;
      expect(await messaging.areNotificationsEnabled(), isFalse);
      await messaging.openSystemNotificationSettings();
      expect(messaging.openSettingsCount, 1);
      await messaging.dispose();
    });

    test('前景事件 broadcast（非 tap）', () async {
      final api = await signedIn();
      final messaging = FakeMessaging();
      final push = PushService(api, messaging: messaging);
      await push.start();
      final events = <PushEvent>[];
      final sub = push.foregroundEvents.listen(events.add);
      messaging.foreground.add({
        'type': 'friend.invite',
        'actorUserId': 'u-a',
      });
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(1));
      expect(events.single.type, PushEventType.friendInvite);
      await sub.cancel();
      await push.dispose();
    });
  });

  beContractTests();
}

// BE 對齊：pushEnabled opt-out + friends incoming 深鏈。
void beContractTests() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PATCH /me pushEnabled false；GET /me 回讀', () async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(me),
    });
    final client = MockClient((req) async {
      if (req.url.path == '/me' && req.method == 'PATCH') {
        final body = jsonDecode(req.body) as Map;
        expect(body['pushEnabled'], isFalse);
        return http.Response(jsonEncode({...me, 'pushEnabled': false}), 200);
      }
      return http.Response(jsonEncode({...me, 'pushEnabled': false}), 200);
    });
    await http.runWithClient(() async {
      final api = await signedIn();
      await api.setPushEnabled(false);
      expect(api.me!.pushEnabled, isFalse);
      expect(await api.fetchPushEnabled(), isFalse);
    }, () => client);
  });

  test('OS 關閉通知 → DELETE token＋pushEnabled false', () async {
    SharedPreferences.setMockInitialValues({
      'server_url': 'https://mj.test',
      'me_cache': jsonEncode(me),
    });
    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      return http.Response(jsonEncode({...me, 'pushEnabled': false}), 200);
    });
    await http.runWithClient(() async {
      final api = await signedIn();
      final messaging = FakeMessaging()
        ..token = 'fcm-os'
        ..notificationsEnabled = false;
      final push = PushService(api, messaging: messaging);
      await push.start();
      await push.syncOptOutFromSystem();
      expect(calls, contains('DELETE /me/device-tokens'));
      expect(calls, contains('PATCH /me'));
      await push.dispose();
    }, () => client);
  });

  test('friend.invite 帶 fromUserId', () {
    final e = PushEvent.fromData({
      'type': 'friend.invite',
      'fromUserId': 'u-a',
    })!;
    expect(e.route.kind, PushRouteKind.friends);
    expect(e.route.fromUserId, 'u-a');
    // 被邀方唔會因 fromUserId 誤當自己觸發而唔開
    expect(e.isSelf('u-b'), isFalse);
  });
}
