import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:mahjong_server/abuse/rate_limiter.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/id_tokens.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/billing/apple_jws.dart';
import 'package:mahjong_server/billing/rtdn_auth.dart';
import 'package:mahjong_server/billing/entitlements.dart';
import 'package:mahjong_server/billing/store_clients.dart';
import 'package:mahjong_server/db.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'apple_chain.dart';
import 'mail_support.dart';

import 'test_keys.dart';

const googleClient = 'android-client.apps.googleusercontent.com';
const appleClient = 'com.example.mahjong';

class FakeJwks implements JwksSource {
  int fetches = 0;
  @override
  Future<List<Map<String, dynamic>>> keys({bool refresh = false}) async {
    fetches += 1;
    return [Map<String, dynamic>.from(testRsaJwk)];
  }
}

String idToken(
  Map<String, dynamic> claims, {
  String pem = testRsaPrivatePem,
  String kid = 'test-kid',
  Duration expiresIn = const Duration(minutes: 10),
}) =>
    JWT(claims, header: {'kid': kid}).sign(
      RSAPrivateKey(pem),
      algorithm: JWTAlgorithm.RS256,
      expiresIn: expiresIn,
    );

String googleToken(String sub, {String? email, String aud = googleClient}) =>
    idToken({
      'iss': 'https://accounts.google.com',
      'aud': aud,
      'sub': sub,
      if (email != null) 'email': email,
      'email_verified': true,
    });

String hashNonce(String raw) => sha256.convert(utf8.encode(raw)).toString();

String appleToken(String sub, {String nonce = 'raw-nonce', String? email}) =>
    idToken({
      'iss': 'https://appleid.apple.com',
      'aud': appleClient,
      'sub': sub,
      'nonce': hashNonce(nonce),
      if (email != null) 'email': email,
    });

const rtdnAudience = 'https://mahjong.test/billing/google/rtdn';
const rtdnServiceAccount = 'rtdn-push@proj.iam.gserviceaccount.com';

/// Pub/Sub push 帶嘅 Google OIDC token（測試 RSA key 簽）。
String pubsubToken(
        {String email = rtdnServiceAccount, String aud = rtdnAudience}) =>
    idToken({
      'iss': 'https://accounts.google.com',
      'aud': aud,
      'sub': '1234',
      'email': email,
      'email_verified': true,
    });

/// 用測試證書鏈簽 App Store JWS（ES256 + x5c）。
String signedJws(
  Map<String, dynamic> payload, {
  String leafKey = testLeafKeyPem,
  String leaf = testLeafB64,
}) =>
    JWT(payload, header: {
      'x5c': [leaf, testIntB64, testRootB64],
    }).sign(ECPrivateKey(leafKey),
        algorithm: JWTAlgorithm.ES256, noIssueAt: true);

class FakePlay implements PlayStoreClient {
  final subs = <String, StoreSubscription>{};
  @override
  bool get configured => true;
  @override
  Future<StoreSubscription> fetch(String token) async =>
      subs[token] ?? (throw StoreException('x', notFound: true));
}

class FakeAppStore implements AppStoreClient {
  final byTx = <String, StoreSubscription>{};
  @override
  bool get configured => true;
  @override
  Future<StoreSubscription> fetchTransaction(String id) async =>
      byTx[id] ?? (throw StoreException('x', notFound: true));
  @override
  Future<StoreSubscription> fetchStatus(String original) async =>
      byTx.values.lastWhere((s) => s.originalTransactionId == original,
          orElse: () => throw StoreException('x', notFound: true));
}

StoreSubscription playSub(
  String token,
  DateTime expires, {
  String? account,
  SubscriptionStatus status = SubscriptionStatus.active,
  String product = premiumProductId,
}) =>
    StoreSubscription(
      platform: 'google',
      productId: product,
      originalTransactionId: token,
      purchaseToken: token,
      expiresAt: expires,
      status: status,
      accountToken: account,
    );

void main() {
  // 全部測試共用：codeFor 攞最近嘅碼
  final mail = CapturingMailer();
  group('ID token 驗證（假 JWKS）', () {
    late IdTokenVerifier google;
    late IdTokenVerifier apple;
    setUp(() {
      google = IdTokenVerifier(
        provider: 'google',
        issuers: const {'https://accounts.google.com'},
        audiences: const {googleClient},
        jwks: FakeJwks(),
      );
      apple = IdTokenVerifier(
        provider: 'apple',
        issuers: const {'https://appleid.apple.com'},
        audiences: const {appleClient},
        requireNonce: true,
        jwks: FakeJwks(),
      );
    });

    test('啱嘅 Google token', () async {
      final id = await google.verify(googleToken('g1', email: 'a@x.com'));
      expect(id.subject, 'g1');
      expect(id.email, 'a@x.com');
      expect(id.emailVerified, isTrue);
    });

    test('aud／iss／過期／簽名／kid／alg 唔啱都拒絕', () async {
      final bad = [
        googleToken('g1', aud: 'someone-else'),
        idToken({'iss': 'https://evil.com', 'aud': googleClient, 'sub': 'g'}),
        idToken(
          {
            'iss': 'https://accounts.google.com',
            'aud': googleClient,
            'sub': 'g'
          },
          expiresIn: const Duration(minutes: -10),
        ),
        idToken(
          {
            'iss': 'https://accounts.google.com',
            'aud': googleClient,
            'sub': 'g'
          },
          pem: otherRsaPrivatePem,
        ),
        idToken(
          {
            'iss': 'https://accounts.google.com',
            'aud': googleClient,
            'sub': 'g'
          },
          kid: 'unknown',
        ),
        JWT({
          'iss': 'https://accounts.google.com',
          'aud': googleClient,
          'sub': 'g'
        }, header: {
          'kid': 'test-kid'
        }).sign(SecretKey('x'), algorithm: JWTAlgorithm.HS256),
        'not.a.jwt',
      ];
      for (final t in bad) {
        await expectLater(google.verify(t), throwsA(isA<IdTokenException>()));
      }
    });

    test('Apple：nonce 一定要啱', () async {
      final t = appleToken('a1', nonce: 'n-123');
      expect((await apple.verify(t, rawNonce: 'n-123')).subject, 'a1');
      await expectLater(
          apple.verify(t, rawNonce: 'other'), throwsA(isA<IdTokenException>()));
      await expectLater(apple.verify(t), throwsA(isA<IdTokenException>()));
    });

    test('冇 client id = 未設定', () async {
      final v = IdTokenVerifier(
        provider: 'google',
        issuers: const {'https://accounts.google.com'},
        audiences: const {},
        jwks: FakeJwks(),
      );
      await expectLater(
          v.verify(googleToken('g')), throwsA(isA<NotConfiguredException>()));
    });
  });

  group('API：登入、連結、訂閱', () {
    late Directory dir;
    late Handler handler;
    late FakePlay play;
    late FakeAppStore appStore;
    late DateTime now;

    Future<Response> call(String method, String path,
            {Object? body, String? token}) =>
        Future.sync(() => handler(Request(
              method,
              Uri.parse('http://localhost$path'),
              body: body == null ? null : jsonEncode(body),
              headers: {if (token != null) 'authorization': 'Bearer $token'},
            )));

    Future<Map<String, dynamic>> json(Response r) async =>
        jsonDecode(await r.readAsString()) as Map<String, dynamic>;

    Future<(String, String)> register(String name) async {
      final j = await json(await call('POST', '/register', body: {
        'username': name,
        'password': 'pass1234',
        'email': testEmail(name),
      }));
      final token = j['token'] as String;
      await call('POST', '/me/email/verify',
          body: {'code': mail.codeFor(testEmail(name))}, token: token);
      return (token, (j['user'] as Map)['id'] as String);
    }

    Future<Map<String, dynamic>> google(String sub, {String? email}) async =>
        json(await call('POST', '/auth/google', body: {
          'idToken': googleToken(sub, email: email ?? '$sub@gmail.com')
        }));

    Future<Map<String, dynamic>> appleLogin(String sub) async =>
        json(await call('POST', '/auth/apple', body: {
          'identityToken': appleToken(sub,
              nonce: 'n1', email: '$sub@privaterelay.appleid.com'),
          'rawNonce': 'n1',
        }));

    setUp(() {
      dir = Directory.systemTemp.createTempSync('mj_billing_test');
      now = DateTime.now();
      play = FakePlay();
      appStore = FakeAppStore();
      final db = openServerDb('${dir.path}/server.sqlite');
      handler = Api(
        db,
        mailer: mail,
        limits: AbuseLimits.relaxed,
        passwordHasher: Argon2idHasher.fastForTests,
        avatarDir: '${dir.path}/av',
        clock: () => now,
        googleIds: IdTokenVerifier(
          provider: 'google',
          issuers: const {'https://accounts.google.com'},
          audiences: const {googleClient},
          jwks: FakeJwks(),
        ),
        appleIds: IdTokenVerifier(
          provider: 'apple',
          issuers: const {'https://appleid.apple.com'},
          audiences: const {appleClient},
          requireNonce: true,
          jwks: FakeJwks(),
        ),
        playStore: play,
        appStore: appStore,
        rtdnPushToken: 'push-secret',
        rtdnAuth: RtdnAuth(
          verifier: IdTokenVerifier(
            provider: 'google',
            issuers: const {'https://accounts.google.com'},
            audiences: const {rtdnAudience},
            jwks: FakeJwks(),
          ),
          serviceAccountEmail: rtdnServiceAccount,
        ),
        appleNotifications:
            AppleJwsVerifier(pinnedRootSha256: const {testRootSha256}),
        premiumTestUsers: const {'tester'},
        androidPackage: 'hk.mahjong.mahjong_counter',
      ).handler;
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('Google 第一次開帳號，第二次登入返同一個', () async {
      final a = await google('g-1', email: 'amy@gmail.com');
      expect(a['created'], isTrue);
      expect((a['user'] as Map)['username'], startsWith('amy_'));
      final b = await google('g-1', email: 'amy@gmail.com');
      expect(b['created'], isFalse);
      expect((b['user'] as Map)['id'], (a['user'] as Map)['id']);
    });

    test('電郵已有帳號：唔開第二個、唔自動合併（409），登入舊帳號連結就得', () async {
      final g = await google('g-1', email: 'Same@Mail.com');
      expect((g['user'] as Map)['emailVerified'], isTrue);
      expect((g['user'] as Map)['email'], 'same@mail.com');
      final r = await call('POST', '/auth/apple', body: {
        'identityToken':
            appleToken('a-1', nonce: 'n', email: 'same+x@mail.com'),
        'rawNonce': 'n',
      });
      expect(r.statusCode, 409);
      final j = await json(r);
      expect(j['code'], 'EMAIL_IN_USE');
      expect(j['provider'], 'apple');
      expect(j.containsKey('token'), isFalse);
      // 登入舊帳號再連結
      final link = await call('POST', '/me/identities/apple',
          body: {
            'identityToken':
                appleToken('a-1', nonce: 'n2', email: 'same@mail.com'),
            'rawNonce': 'n2'
          },
          token: g['token'] as String);
      expect(link.statusCode, 200);
      expect(((await appleLogin('a-1'))['user'] as Map)['id'],
          (g['user'] as Map)['id']);
    });

    test('外部登入冇已驗證電郵：唔開帳號', () async {
      final r = await call('POST', '/auth/google', body: {
        'idToken': idToken({
          'iss': 'https://accounts.google.com',
          'aud': googleClient,
          'sub': 'g-nv',
          'email': 'nv@gmail.com',
          'email_verified': false,
        })
      });
      expect(r.statusCode, 400);
      expect((await json(r))['code'], 'PROVIDER_EMAIL_MISSING');
    });

    test('Apple 私人轉發電郵當電郵用', () async {
      final a = await json(await call('POST', '/auth/apple', body: {
        'identityToken': appleToken('a-relay',
            nonce: 'n', email: 'abc123@privaterelay.appleid.com'),
        'rawNonce': 'n',
      }));
      expect((a['user'] as Map)['email'], 'abc123@privaterelay.appleid.com');
      expect((a['user'] as Map)['emailVerified'], isTrue);
    });

    test('Google 帳號冇密碼，唔可以用密碼登入', () async {
      final g = await google('g-1', email: 'zed@gmail.com');
      final r = await call('POST', '/login', body: {
        'username': (g['user'] as Map)['username'],
        'password': '',
      });
      expect(r.statusCode, 401);
    });

    test('連結：登入咗先連，之後 Google 登入返同一個帳號；人哋用咗就 409', () async {
      final (alice, aliceId) = await register('alice');
      final link = await call('POST', '/me/identities/google',
          body: {'idToken': googleToken('g-a')}, token: alice);
      expect(link.statusCode, 200);
      final list = await json(link);
      expect(list['hasPassword'], isTrue);
      expect((list['identities'] as List).single['provider'], 'google');
      expect(((await google('g-a'))['user'] as Map)['id'], aliceId);

      final (bob, _) = await register('bobby');
      final taken = await call('POST', '/me/identities/google',
          body: {'idToken': googleToken('g-a')}, token: bob);
      expect(taken.statusCode, 409);
      expect((await json(taken))['code'], 'IDENTITY_IN_USE');

      final bad = await call('POST', '/me/identities/apple',
          body: {
            'identityToken': appleToken('a-x', nonce: 'n'),
            'rawNonce': 'z'
          },
          token: bob);
      expect(bad.statusCode, 401);
    });

    test('解除：唔可以解除最後一個登入方法', () async {
      final g = await google('g-only');
      final t = g['token'] as String;
      final last = await call('DELETE', '/me/identities/google', token: t);
      expect(last.statusCode, 400);
      expect((await json(last))['code'], 'LAST_LOGIN_METHOD');

      await call('POST', '/me/identities/apple',
          body: {
            'identityToken': appleToken('a-2', nonce: 'q'),
            'rawNonce': 'q'
          },
          token: t);
      final ok = await call('DELETE', '/me/identities/google', token: t);
      expect(ok.statusCode, 200);
      expect((await json(ok))['identities'], hasLength(1));

      final (alice, _) = await register('alice');
      await call('POST', '/me/identities/google',
          body: {'idToken': googleToken('g-al')}, token: alice);
      expect(
          (await call('DELETE', '/me/identities/google', token: alice))
              .statusCode,
          200);
    });

    test('402：冇訂閱用唔到網上功能，免費嘅照用', () async {
      final (t, _) = await register('alice');
      for (final path in ['/friends', '/me/sessions', '/friends/suggestions']) {
        final r = await call('GET', path, token: t);
        expect(r.statusCode, 402, reason: path);
        expect((await json(r))['code'], 'PREMIUM_REQUIRED');
      }
      final put = await call('PUT', '/sessions/s1', body: {}, token: t);
      expect(put.statusCode, 402);
      final me = await json(await call('GET', '/me', token: t));
      expect((me['billing'] as Map)['premium'], isFalse);
      expect((await call('GET', '/friends')).statusCode, 401);
    });

    test('測試帳號（伺服器設定）唔使訂閱', () async {
      final (t, _) = await register('tester');
      expect((await call('GET', '/friends', token: t)).statusCode, 200);
    });

    test('verify Play 購買 → Premium；過期 + 寬限期後回 402', () async {
      final (t, id) = await register('alice');
      play.subs['tok-1'] = playSub('tok-1', now.add(const Duration(days: 30)),
          account: accountTokenFor(id));
      final v = await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok-1'}, token: t);
      expect(v.statusCode, 200);
      expect((await json(v))['premium'], isTrue);
      expect((await call('GET', '/friends', token: t)).statusCode, 200);

      now = now.add(const Duration(days: 32)); // 過期 2 日：寬限期內
      expect((await call('GET', '/friends', token: t)).statusCode, 200);
      now = now.add(const Duration(days: 2)); // 過期 4 日
      expect((await call('GET', '/friends', token: t)).statusCode, 402);
    });

    test('一個訂閱唔可以俾兩個帳號用', () async {
      final (a, aId) = await register('alice');
      final (b, _) = await register('bobby');
      play.subs['tok-1'] = playSub('tok-1', now.add(const Duration(days: 30)));
      await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok-1'}, token: a);
      final r = await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok-1'}, token: b);
      expect(r.statusCode, 409);
      expect((await json(r))['code'], 'ALREADY_LINKED');
      expect((await call('GET', '/friends', token: b)).statusCode, 402);

      // 買嗰陣綁咗 alice（obfuscatedAccountId）：bob 攞去驗都唔得
      play.subs['tok-2'] = playSub('tok-2', now.add(const Duration(days: 30)),
          account: accountTokenFor(aId));
      final m = await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok-2'}, token: b);
      expect((await json(m))['code'], 'ACCOUNT_MISMATCH');
    });

    test('跨平台：Android 買嘅 Premium 用 Apple 登入（iPhone）都有', () async {
      final g = await google('g-cross');
      final t = g['token'] as String;
      final id = (g['user'] as Map)['id'] as String;
      await call('POST', '/me/identities/apple',
          body: {
            'identityToken': appleToken('a-cross', nonce: 'n1'),
            'rawNonce': 'n1'
          },
          token: t);
      play.subs['tok-x'] = playSub('tok-x', now.add(const Duration(days: 30)),
          account: accountTokenFor(id));
      await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok-x'}, token: t);

      final ios = await appleLogin('a-cross');
      expect((ios['user'] as Map)['id'], id);
      final r = await call('GET', '/friends', token: ios['token'] as String);
      expect(r.statusCode, 200);
    });

    test('App Store 購買都得；產品唔啱 400', () async {
      final (t, id) = await register('alice');
      appStore.byTx['1001'] = StoreSubscription(
        platform: 'apple',
        productId: premiumProductId,
        originalTransactionId: '1000',
        purchaseToken: '1001',
        expiresAt: now.add(const Duration(days: 30)),
        status: SubscriptionStatus.active,
        accountToken: accountTokenFor(id),
      );
      final r = await call('POST', '/billing/verify',
          body: {'platform': 'apple', 'transactionId': '1001'}, token: t);
      expect((await json(r))['premium'], isTrue);

      play.subs['other'] =
          playSub('other', now.add(const Duration(days: 30)), product: 'coins');
      final bad = await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'other'}, token: t);
      expect(bad.statusCode, 400);
    });

    test('RTDN 更新到期日；token 唔啱 403', () async {
      final (t, id) = await register('alice');
      play.subs['tok-1'] = playSub('tok-1', now.add(const Duration(days: 1)),
          account: accountTokenFor(id));
      await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'tok-1'}, token: t);

      // 續訂：商店而家話到期日延長咗
      play.subs['tok-1'] = playSub('tok-1', now.add(const Duration(days: 31)),
          account: accountTokenFor(id));
      final push = {
        'message': {
          'data': base64.encode(utf8.encode(jsonEncode({
            'subscriptionNotification': {
              'notificationType': 2,
              'purchaseToken': 'tok-1',
            },
          }))),
        },
      };
      Future<Response> rtdn(String query, {String? bearer}) =>
          Future.sync(() => handler(Request(
                'POST',
                Uri.parse('http://localhost/billing/google/rtdn$query'),
                body: jsonEncode(push),
                headers: {
                  if (bearer != null) 'authorization': 'Bearer $bearer'
                },
              )));
      final pubsub = pubsubToken();
      expect((await rtdn('?token=wrong', bearer: pubsub)).statusCode, 403);
      expect((await rtdn('?token=push-secret')).statusCode, 403,
          reason: '冇 Google 簽嘅 JWT');
      expect(
          (await rtdn('?token=push-secret',
                  bearer: pubsubToken(email: 'evil@example.com')))
              .statusCode,
          403,
          reason: 'service account 唔啱');
      expect(
          (await rtdn('?token=push-secret',
                  bearer: pubsubToken(aud: 'https://other')))
              .statusCode,
          403,
          reason: 'audience 唔啱');
      final ok = await rtdn('?token=push-secret', bearer: pubsub);
      expect(ok.statusCode, 200);
      now = now.add(const Duration(days: 20));
      final st = await json(await call('GET', '/billing/status', token: t));
      expect(st['premium'], isTrue);
      expect((st['entitlement'] as Map)['expiresAt'],
          greaterThan(now.millisecondsSinceEpoch));
    });

    test('App Store 通知：撤銷（退款）即刻冇 Premium', () async {
      final (t, id) = await register('alice');
      StoreSubscription tx(String txId, SubscriptionStatus s) =>
          StoreSubscription(
            platform: 'apple',
            productId: premiumProductId,
            originalTransactionId: '500',
            purchaseToken: txId,
            expiresAt: now.add(const Duration(days: 30)),
            status: s,
            accountToken: accountTokenFor(id),
          );
      appStore.byTx['501'] = tx('501', SubscriptionStatus.active);
      await call('POST', '/billing/verify',
          body: {'platform': 'apple', 'transactionId': '501'}, token: t);
      expect((await call('GET', '/friends', token: t)).statusCode, 200);

      appStore.byTx['501'] = tx('501', SubscriptionStatus.revoked);
      String unsigned(Map<String, dynamic> m) =>
          'h.${base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '')}.s';
      Map<String, dynamic> note(String Function(Map<String, dynamic>) sign) => {
            'signedPayload': sign({
              'notificationType': 'REFUND',
              'data': {
                'signedTransactionInfo': sign({'originalTransactionId': '500'}),
              },
            })
          };
      // 偽造（冇簽名／唔係 Apple 鏈／冇 App Store OID）一律 403，唔會查商店
      for (final fake in [
        note(unsigned),
        note((m) =>
            signedJws(m, leafKey: testBadLeafKeyPem, leaf: testBadLeafB64)),
      ]) {
        final r =
            await call('POST', '/billing/apple/notifications', body: fake);
        expect(r.statusCode, 403);
      }
      expect((await call('GET', '/friends', token: t)).statusCode, 200);
      final r = await call('POST', '/billing/apple/notifications',
          body: note(signedJws));
      expect(r.statusCode, 200);
      expect((await call('GET', '/friends', token: t)).statusCode, 402);
    });

    test('Android Apple 網頁流程：callback redirect 返 App', () async {
      final r = await handler(Request(
        'POST',
        Uri.parse('http://localhost/auth/apple/callback'),
        body: 'code=abc&id_token=x.y.z',
        headers: {'content-type': 'application/x-www-form-urlencoded'},
      ));
      expect(r.statusCode, 302);
      expect(r.headers['location'],
          'intent://callback?code=abc&id_token=x.y.z#Intent;package=hk.mahjong.mahjong_counter;scheme=signinwithapple;end');
    });

    test('商店未設定：verify 回 503 BILLING_NOT_CONFIGURED', () async {
      final db = openServerDb('${dir.path}/b.sqlite');
      handler = Api(db,
              mailer: mail,
              limits: AbuseLimits.relaxed,
              passwordHasher: Argon2idHasher.fastForTests,
              avatarDir: '${dir.path}/av3')
          .handler;
      final (t, _) = await register('alice');
      final r = await call('POST', '/billing/verify',
          body: {'platform': 'google', 'purchaseToken': 'x'}, token: t);
      expect(r.statusCode, 503);
      expect((await json(r))['code'], 'BILLING_NOT_CONFIGURED');
      final g = await call('POST', '/auth/google', body: {'idToken': 'x.y.z'});
      expect(g.statusCode, 404);
    });
  });

  group('商店回應解析', () {
    test('Play subscriptionsv2', () {
      final s = parsePlaySubscription({
        'subscriptionState': 'SUBSCRIPTION_STATE_IN_GRACE_PERIOD',
        'linkedPurchaseToken': 'first',
        'lineItems': [
          {
            'productId': premiumProductId,
            'expiryTime': '2026-11-21T10:00:00Z',
            'autoRenewingPlan': {'autoRenewEnabled': true},
          },
        ],
        'externalAccountIdentifiers': {'obfuscatedExternalAccountId': 'acc'},
      }, 'second');
      expect(s.status, SubscriptionStatus.grace);
      expect(s.originalTransactionId, 'first');
      expect(s.accountToken, 'acc');
      expect(s.autoRenew, isTrue);
      expect(s.expiresAt, DateTime.utc(2026, 11, 21, 10));
    });

    test('Apple transaction', () {
      final s = parseAppleTransaction({
        'productId': premiumProductId,
        'originalTransactionId': 900,
        'transactionId': 901,
        'expiresDate': DateTime.utc(2026, 12).millisecondsSinceEpoch,
        'appAccountToken': 'uuid',
      }, statusCode: 4);
      expect(s.status, SubscriptionStatus.grace);
      expect(s.originalTransactionId, '900');
      expect(s.accountToken, 'uuid');
      expect(
          parseAppleTransaction({
            'productId': 'p',
            'originalTransactionId': 1,
            'revocationDate': 1,
          }).status,
          SubscriptionStatus.revoked);
    });

    test('accountToken 係 UUID 格式、固定、唔含 user id', () {
      final t = accountTokenFor('user-123');
      expect(
          t,
          matches(RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')));
      expect(accountTokenFor('user-123'), t);
      expect(t.contains('user'), isFalse);
    });
  });
}
