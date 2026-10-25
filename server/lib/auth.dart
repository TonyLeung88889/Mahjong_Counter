import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

final _uuid = Uuid();
final _rng = Random.secure();

String newId() => _uuid.v4();

String randomToken() {
  final bytes = List<int>.generate(32, (_) => _rng.nextInt(256));
  return base64UrlEncode(bytes);
}

String randomSalt() {
  final bytes = List<int>.generate(16, (_) => _rng.nextInt(256));
  return base64UrlEncode(bytes);
}

/// 登入 token 喺 DB 只存 sha256（DB 外洩都攞唔到可用嘅 token）。
/// token 本身係 256 bit 隨機，唔使慢 hash。
String tokenDigest(String token) =>
    sha256.convert(utf8.encode(token)).toString();
