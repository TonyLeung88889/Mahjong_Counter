/// Google Play RTDN（Pub/Sub push）驗證：Pub/Sub 喺 Authorization 帶 Google
/// 簽嘅 OIDC JWT；驗 iss／aud／簽名，再對 service account 電郵。
library;

import '../auth/id_tokens.dart';

class RtdnAuth {
  RtdnAuth({required this.verifier, required this.serviceAccountEmail});

  /// aud = Pub/Sub subscription 設定嘅 audience。
  final IdTokenVerifier verifier;

  /// Pub/Sub push 用嘅 service account 電郵。
  final String serviceAccountEmail;

  Future<bool> check(String? authorization) async {
    if (authorization == null || !authorization.startsWith('Bearer ')) {
      return false;
    }
    try {
      final id = await verifier.verify(authorization.substring(7));
      return id.emailVerified &&
          id.email?.toLowerCase() == serviceAccountEmail.toLowerCase();
    } on Exception {
      return false;
    }
  }
}
