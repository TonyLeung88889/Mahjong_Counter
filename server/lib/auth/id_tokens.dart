/// Google／Apple 登入嘅 ID token 驗證（OpenID Connect）。
///
/// 只信簽名啱、`iss`／`aud` 啱、未過期嘅 token；公鑰由 JWKS 攞（有快取）。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:http/http.dart' as http;

/// JWKS 快取幾耐（Google／Apple 都係幾個鐘先轉 key）。
const jwksCacheTtl = Duration(hours: 6);

/// 攞 JWKS 嘅網絡時限。
const jwksFetchTimeout = Duration(seconds: 5);

/// 驗證時容許伺服器時鐘差幾多。
const clockSkew = Duration(minutes: 2);

class IdTokenException implements Exception {
  IdTokenException(this.message);
  final String message;
  @override
  String toString() => 'IdTokenException: $message';
}

/// 未設定（冇 client id）：endpoint 回 503 NOT_CONFIGURED。
class NotConfiguredException implements Exception {
  NotConfiguredException(this.what);
  final String what;
  @override
  String toString() => '$what 未設定';
}

class VerifiedIdentity {
  const VerifiedIdentity({
    required this.provider,
    required this.subject,
    this.email,
    this.emailVerified = false,
    this.name,
  });
  final String provider;
  final String subject;
  final String? email;
  final bool emailVerified;
  final String? name;
}

/// 公鑰來源（測試用假嘅）。
abstract interface class JwksSource {
  Future<List<Map<String, dynamic>>> keys({bool refresh = false});
}

class HttpJwksSource implements JwksSource {
  HttpJwksSource(this.url, {http.Client? client, DateTime Function()? clock})
      : _client = client,
        _clock = clock ?? DateTime.now;

  final Uri url;
  final http.Client? _client;
  final DateTime Function() _clock;
  List<Map<String, dynamic>>? _cached;
  DateTime? _fetchedAt;

  @override
  Future<List<Map<String, dynamic>>> keys({bool refresh = false}) async {
    final fresh =
        _fetchedAt != null && _clock().difference(_fetchedAt!) < jwksCacheTtl;
    if (!refresh && fresh && _cached != null) return _cached!;
    final res =
        await (_client?.get(url) ?? http.get(url)).timeout(jwksFetchTimeout);
    if (res.statusCode != 200) {
      throw IdTokenException('JWKS ${res.statusCode}');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    _cached = (body['keys'] as List).cast<Map<String, dynamic>>();
    _fetchedAt = _clock();
    return _cached!;
  }
}

class IdTokenVerifier {
  IdTokenVerifier({
    required this.provider,
    required this.issuers,
    required this.audiences,
    required this.jwks,
    this.requireNonce = false,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  factory IdTokenVerifier.google(Set<String> clientIds,
          {http.Client? client}) =>
      IdTokenVerifier(
        provider: 'google',
        issuers: const {'https://accounts.google.com', 'accounts.google.com'},
        audiences: clientIds,
        jwks: HttpJwksSource(
          Uri.parse('https://www.googleapis.com/oauth2/v3/certs'),
          client: client,
        ),
      );

  /// Apple：`aud` 係 bundle id（iOS）或者 Services ID（Android／網頁）；
  /// 一定要有 nonce（防重放）。
  factory IdTokenVerifier.apple(Set<String> clientIds, {http.Client? client}) =>
      IdTokenVerifier(
        provider: 'apple',
        issuers: const {'https://appleid.apple.com'},
        audiences: clientIds,
        requireNonce: true,
        jwks: HttpJwksSource(
          Uri.parse('https://appleid.apple.com/auth/keys'),
          client: client,
        ),
      );

  final String provider;
  final Set<String> issuers;
  final Set<String> audiences;
  final JwksSource jwks;
  final bool requireNonce;
  final DateTime Function() _clock;

  bool get configured => audiences.isNotEmpty;

  /// [rawNonce]：App 產生嘅原始 nonce；token 入面係佢嘅 SHA-256（hex）。
  Future<VerifiedIdentity> verify(String token, {String? rawNonce}) async {
    if (!configured) throw NotConfiguredException('$provider 登入');
    final header = _header(token);
    // 只接受 RS256：唔信 token 自己講嘅演算法（防 alg confusion）。
    if (header['alg'] != 'RS256') throw IdTokenException('alg 唔啱');
    final kid = header['kid'];
    if (kid is! String) throw IdTokenException('冇 kid');
    final key = await _keyFor(kid);
    final JWT jwt;
    try {
      jwt =
          JWT.verify(token, key, checkHeaderType: false, checkExpiresIn: false);
    } on JWTException catch (e) {
      throw IdTokenException('簽名無效：${e.message}');
    }
    final claims = jwt.payload as Map<String, dynamic>;
    _checkClaims(claims, rawNonce);
    return VerifiedIdentity(
      provider: provider,
      subject: claims['sub'] as String,
      email: claims['email'] as String?,
      emailVerified: claims['email_verified'] == true ||
          claims['email_verified'] == 'true',
      name: claims['name'] as String?,
    );
  }

  void _checkClaims(Map<String, dynamic> c, String? rawNonce) {
    if (!issuers.contains(c['iss'])) throw IdTokenException('iss 唔啱');
    final aud = c['aud'];
    final auds = aud is List ? aud.cast<String>() : [aud as String?];
    if (!auds.any(audiences.contains)) throw IdTokenException('aud 唔啱');
    final sub = c['sub'];
    if (sub is! String || sub.isEmpty) throw IdTokenException('冇 sub');
    final now = _clock();
    final exp = c['exp'];
    if (exp is! num ||
        DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000)
            .add(clockSkew)
            .isBefore(now)) {
      throw IdTokenException('token 過期');
    }
    final iat = c['iat'];
    if (iat is num &&
        DateTime.fromMillisecondsSinceEpoch(iat.toInt() * 1000)
            .subtract(clockSkew)
            .isAfter(now)) {
      throw IdTokenException('iat 喺未來');
    }
    if (requireNonce || c['nonce'] != null) {
      if (rawNonce == null || rawNonce.isEmpty) {
        throw IdTokenException('冇 nonce');
      }
      final hashed = sha256.convert(utf8.encode(rawNonce)).toString();
      if (c['nonce'] != hashed && c['nonce'] != rawNonce) {
        throw IdTokenException('nonce 唔啱');
      }
    }
  }

  Future<JWTKey> _keyFor(String kid) async {
    for (final refresh in [false, true]) {
      for (final k in await jwks.keys(refresh: refresh)) {
        if (k['kid'] == kid && k['kty'] == 'RSA') return JWTKey.fromJWK(k);
      }
    }
    throw IdTokenException('搵唔到 key $kid');
  }

  static Map<String, dynamic> _header(String token) {
    final parts = token.split('.');
    if (parts.length != 3) throw IdTokenException('格式唔啱');
    try {
      return jsonDecode(
              utf8.decode(base64Url.decode(base64Url.normalize(parts[0]))))
          as Map<String, dynamic>;
    } on FormatException {
      throw IdTokenException('header 唔啱');
    }
  }
}
