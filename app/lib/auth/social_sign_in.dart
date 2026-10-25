/// 「用 Google／Apple 登入」：只負責攞 ID token，驗證喺伺服器做。
library;

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../config/app_config.dart';
import 'social_credential.dart';

abstract interface class SocialSignIn {
  bool get googleAvailable;

  /// [serverUrl]：Android 用網頁流程時，Apple 要 redirect 返伺服器（要 https）。
  bool appleAvailable(String serverUrl);

  /// 用戶撳取消就回 null。
  Future<SocialCredential?> google();
  Future<SocialCredential?> apple(String serverUrl);
}

/// 隨機 nonce（Apple token 入面會係佢嘅 SHA-256）。
String randomNonce([int length = 32]) {
  final rng = Random.secure();
  return base64Url
      .encode(List<int>.generate(length, (_) => rng.nextInt(256)))
      .replaceAll('=', '');
}

String sha256Hex(String s) => sha256.convert(utf8.encode(s)).toString();

class PlatformSocialSignIn implements SocialSignIn {
  bool _googleReady = false;

  static bool get _android => !kIsWeb && Platform.isAndroid;
  static bool get _ios => !kIsWeb && Platform.isIOS;

  @override
  bool get googleAvailable =>
      (_android && googleServerClientId.isNotEmpty) ||
      (_ios && googleIosClientId.isNotEmpty);

  @override
  bool appleAvailable(String serverUrl) =>
      _ios ||
      (_android &&
          appleServiceId.isNotEmpty &&
          serverUrl.startsWith('https://'));

  @override
  Future<SocialCredential?> google() async {
    if (!_googleReady) {
      await GoogleSignIn.instance.initialize(
        clientId: _ios ? googleIosClientId : null,
        serverClientId:
            googleServerClientId.isEmpty ? null : googleServerClientId,
      );
      _googleReady = true;
    }
    try {
      final account = await GoogleSignIn.instance.authenticate();
      final token = account.authentication.idToken;
      return token == null ? null : SocialCredential.google(token);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  @override
  Future<SocialCredential?> apple(String serverUrl) async {
    final raw = randomNonce();
    try {
      final c = await SignInWithApple.getAppleIDCredential(
        scopes: const [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: sha256Hex(raw),
        webAuthenticationOptions: _android
            ? WebAuthenticationOptions(
                clientId: appleServiceId,
                redirectUri: Uri.parse('$serverUrl/auth/apple/callback'),
              )
            : null,
      );
      final token = c.identityToken;
      if (token == null) return null;
      final name = [c.familyName, c.givenName]
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .join();
      return SocialCredential.apple(
        token,
        rawNonce: raw,
        displayName: name.isEmpty ? null : name,
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) return null;
      rethrow;
    }
  }
}
