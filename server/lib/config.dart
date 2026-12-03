/// 由環境變數砌伺服器設定。缺嘅就用 Unconfigured*（明確回 503），唔會假裝成功。
library;

import 'dart:convert';

import 'admin/admin_accounts.dart';
import 'auth/id_tokens.dart';
import 'billing/rtdn_auth.dart';
import 'billing/store_clients.dart';
import 'mail/mailer.dart';
import 'push/push_sender.dart';

/// SMTP 預設 port。
const smtpStartTlsPort = 587;
const smtpSslPort = 465;

class ServerConfig {
  ServerConfig._(this.env);
  factory ServerConfig.fromEnv(Map<String, String> env) => ServerConfig._(env);
  final Map<String, String> env;

  String? _get(String k) {
    final v = env[k]?.trim();
    return v == null || v.isEmpty ? null : v;
  }

  Set<String> _list(String k) => {
        for (final s in (_get(k) ?? '').split(','))
          if (s.trim().isNotEmpty) s.trim(),
      };

  /// GOOGLE_CLIENT_IDS：Android／iOS／Web OAuth client id（逗號分隔）。
  IdTokenVerifier? get googleIds {
    final ids = _list('GOOGLE_CLIENT_IDS');
    return ids.isEmpty ? null : IdTokenVerifier.google(ids);
  }

  /// APPLE_CLIENT_IDS：iOS bundle id 同 Services ID（Android 網頁流程用）。
  IdTokenVerifier? get appleIds {
    final ids = _list('APPLE_CLIENT_IDS');
    return ids.isEmpty ? null : IdTokenVerifier.apple(ids);
  }

  PlayStoreClient get playStore {
    final json = _get('GOOGLE_SERVICE_ACCOUNT_JSON');
    final pkg = _get('PLAY_PACKAGE_NAME');
    if (json == null || pkg == null) return const UnconfiguredPlayStore();
    return GooglePlayApiClient(
      packageName: pkg,
      serviceAccount: jsonDecode(json) as Map<String, dynamic>,
    );
  }

  AppStoreClient get appStore {
    final issuer = _get('APPSTORE_ISSUER_ID');
    final keyId = _get('APPSTORE_KEY_ID');
    final key = _get('APPSTORE_PRIVATE_KEY')?.replaceAll(r'\n', '\n');
    final bundle = _get('BUNDLE_ID');
    if (issuer == null || keyId == null || key == null || bundle == null) {
      return const UnconfiguredAppStore();
    }
    return AppStoreServerApiClient(
      issuerId: issuer,
      keyId: keyId,
      privateKeyPem: key,
      bundleId: bundle,
    );
  }

  /// REQUIRE_PREMIUM=false：全部網上功能免費（預設要訂閱）。
  bool get requirePremium => _get('REQUIRE_PREMIUM') != 'false';

  /// PREMIUM_TEST_USERS：測試用戶名（逗號分隔），唔使訂閱。
  Set<String> get premiumTestUsers => _list('PREMIUM_TEST_USERS');

  String? get rtdnPushToken => _get('RTDN_PUSH_TOKEN');

  /// RTDN_AUDIENCE + RTDN_SERVICE_ACCOUNT：驗 Pub/Sub push 嘅 Google OIDC JWT。
  RtdnAuth? get rtdnAuth {
    final aud = _get('RTDN_AUDIENCE');
    final sa = _get('RTDN_SERVICE_ACCOUNT');
    if (aud == null || sa == null) return null;
    return RtdnAuth(
      verifier: IdTokenVerifier.google({aud}),
      serviceAccountEmail: sa,
    );
  }

  /// 管理員（只喺伺服器 .env）：ADMIN_USERNAME + ADMIN_PASSWORD_HASH
  /// （或 ADMIN_PASSWORD）、ADMIN_EMAIL、ADMIN_USERNAMES。
  AdminEnv get admin => AdminEnv(
        username: _get('ADMIN_USERNAME'),
        password: env['ADMIN_PASSWORD']?.isEmpty ?? true
            ? null
            : env['ADMIN_PASSWORD'],
        passwordHash: _get('ADMIN_PASSWORD_HASH'),
        email: _get('ADMIN_EMAIL'),
        extraUsernames: _list('ADMIN_USERNAMES'),
      );

  /// APP_ENV=production：缺必要設定就唔啟動。
  bool get production => _get('APP_ENV')?.toLowerCase() == 'production';

  static const _appStoreVars = [
    'APPSTORE_ISSUER_ID',
    'APPSTORE_KEY_ID',
    'APPSTORE_PRIVATE_KEY',
    'BUNDLE_ID',
  ];

  /// 正式環境唔可以缺嘅設定（只列名，唔印值）。
  List<String> get productionProblems => [
        if (!mailer.configured || mailer is LogMailer)
          'MAIL_PROVIDER=resend（RESEND_API_KEY）或 smtp（SMTP_*），加 MAIL_FROM',
        if (_appStoreVars.any((k) => _get(k) != null) && !appStore.configured)
          '${_appStoreVars.join('／')}（要齊）',
        if (premiumTestUsers.isNotEmpty) 'PREMIUM_TEST_USERS 正式環境唔可以用',
      ];

  /// 正式環境建議有、但冇都照啟動嘅設定（例如未開 Google Play 收費）：
  /// 冇 Play 設定 = 只係停用 Play 購買驗證（App 撳訂閱會話「未開放」），
  /// 管理員手動開／收 Premium 照用，REQUIRE_PREMIUM=true 照執行。
  List<String> get productionWarnings => [
        if (requirePremium && !playStore.configured)
          'GOOGLE_SERVICE_ACCOUNT_JSON + PLAY_PACKAGE_NAME'
              '（未設定：Google Play 購買驗證停用，Premium 只可以由管理員手動開）',
        if (requirePremium && rtdnAuth == null && rtdnPushToken == null)
          'RTDN_AUDIENCE + RTDN_SERVICE_ACCOUNT（未設定：Play 續訂／退款通知停用）',
      ];

  /// Android 包名（Apple 網頁登入 redirect 返 App）；預設同 PLAY_PACKAGE_NAME。
  String? get androidPackage =>
      _get('ANDROID_PACKAGE_NAME') ?? _get('PLAY_PACKAGE_NAME');

  /// 寄驗證碼：MAIL_PROVIDER = resend｜smtp｜log（log 只限開發，會印出驗證碼）。
  /// 冇設定就係 [UnconfiguredMailer]：唔開新帳號（fail safe）。
  /// MAIL_PROVIDER 冇填但有 RESEND_API_KEY 就當 resend。
  Mailer get mailer {
    final from = _get('MAIL_FROM');
    final provider = _get('MAIL_PROVIDER')?.toLowerCase() ??
        (_get('RESEND_API_KEY') != null ? 'resend' : null);
    switch (provider) {
      case 'resend':
        final key = _get('RESEND_API_KEY');
        if (key == null || from == null) return const UnconfiguredMailer();
        return ResendMailer(apiKey: key, from: from);
      case 'smtp':
        final host = _get('SMTP_HOST');
        final user = _get('SMTP_USER');
        final pass = _get('SMTP_PASSWORD');
        if (host == null || user == null || pass == null || from == null) {
          return const UnconfiguredMailer();
        }
        final ssl = _get('SMTP_SECURE')?.toLowerCase() == 'ssl';
        return SmtpMailer(
          host: host,
          port: int.tryParse(_get('SMTP_PORT') ?? '') ??
              (ssl ? smtpSslPort : smtpStartTlsPort),
          username: user,
          password: pass,
          from: from,
          ssl: ssl,
        );
      case 'log':
        return LogMailer();
      default:
        return const UnconfiguredMailer();
    }
  }

  /// G-P1-04 產品 FCM：`FCM_SERVER_KEY`（Legacy HTTP）。缺＝dry-run log，唔 fail 業務。
  /// 唔好同 Billing RTDN 混；密鑰只放 Mini .env。
  PushSender get pushSender {
    final key = _get('FCM_SERVER_KEY');
    if (key != null) return FcmLegacyPushSender(serverKey: key);
    return LoggingPushSender();
  }

  /// 啟動時印出邊啲未設定（唔印任何密鑰）。
  List<String> get missing => [
        if (googleIds == null) 'GOOGLE_CLIENT_IDS（Google 登入停用）',
        if (appleIds == null) 'APPLE_CLIENT_IDS（Apple 登入停用）',
        if (!playStore.configured)
          'GOOGLE_SERVICE_ACCOUNT_JSON／PLAY_PACKAGE_NAME（Play 訂閱驗證停用）',
        if (!appStore.configured)
          'APPSTORE_ISSUER_ID／KEY_ID／PRIVATE_KEY／BUNDLE_ID（App Store 驗證停用）',
        if (rtdnAuth == null && rtdnPushToken == null)
          'RTDN_AUDIENCE／RTDN_SERVICE_ACCOUNT（Play 通知停用）',
        if (!mailer.configured)
          'MAIL_PROVIDER／RESEND_API_KEY 或 SMTP_*／MAIL_FROM'
              '（寄信停用：唔可以註冊新帳號）',
        if (mailer is LogMailer) 'MAIL_PROVIDER=log（只係印出驗證碼，唔好用喺正式）',
        if (!pushSender.configured)
          'FCM_SERVER_KEY（產品推播 dry-run；G-P1-04 實機要配）',
      ];
}
