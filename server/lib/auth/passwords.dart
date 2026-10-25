/// 密碼 hash：Argon2id（OWASP 建議參數）。舊版 sha256(salt:密碼) 照驗，
/// 登入成功就自動升級。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

abstract interface class PasswordHasher {
  String hash(String password);

  /// [legacySalt]：舊格式（sha256）用嘅 users.salt。
  bool verify(String password, String stored, {String? legacySalt});

  /// 舊格式或者參數比而家弱 → 登入成功後重新 hash。
  bool needsRehash(String stored);
}

/// 常數時間比較（唔會因為早啲唔同而快啲返）。
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

class Argon2idHasher implements PasswordHasher {
  const Argon2idHasher({
    this.memoryKiB = defaultMemoryKiB,
    this.iterations = defaultIterations,
    this.parallelism = 1,
  });

  /// OWASP：m=19 MiB, t=2, p=1。
  static const defaultMemoryKiB = 19456;
  static const defaultIterations = 2;
  static const _hashLength = 32;
  static const _saltLength = 16;
  static const _prefix = r'$argon2id$v=19$';

  /// 測試用：好快（唔好用喺正式）。
  static const fastForTests = Argon2idHasher(memoryKiB: 64, iterations: 1);

  final int memoryKiB;
  final int iterations;
  final int parallelism;

  static final _rng = Random.secure();

  Uint8List _derive(String password, Uint8List salt, int m, int t, int p) {
    final gen = Argon2BytesGenerator()
      ..init(Argon2Parameters(
        Argon2Parameters.ARGON2_id,
        salt,
        desiredKeyLength: _hashLength,
        iterations: t,
        memory: m,
        lanes: p,
        version: Argon2Parameters.ARGON2_VERSION_13,
      ));
    return gen.process(Uint8List.fromList(utf8.encode(password)));
  }

  static String _b64(List<int> b) => base64.encode(b).replaceAll('=', '');
  static Uint8List _unb64(String s) =>
      base64.decode(s.padRight((s.length + 3) & ~3, '='));

  @override
  String hash(String password) {
    final salt = Uint8List.fromList(
        List.generate(_saltLength, (_) => _rng.nextInt(256)));
    final h = _derive(password, salt, memoryKiB, iterations, parallelism);
    return '${_prefix}m=$memoryKiB,t=$iterations,p=$parallelism'
        '\$${_b64(salt)}\$${_b64(h)}';
  }

  /// (m, t, p, salt, hash)；格式唔啱就 null。
  static (int, int, int, Uint8List, Uint8List)? _parse(String stored) {
    if (!stored.startsWith(_prefix)) return null;
    final parts = stored.substring(_prefix.length).split(r'$');
    if (parts.length != 3) return null;
    final params = {
      for (final kv in parts[0].split(','))
        if (kv.contains('=')) kv.split('=')[0]: int.tryParse(kv.split('=')[1]),
    };
    final m = params['m'], t = params['t'], p = params['p'];
    if (m == null || t == null || p == null) return null;
    try {
      return (m, t, p, _unb64(parts[1]), _unb64(parts[2]));
    } on FormatException {
      return null;
    }
  }

  @override
  bool verify(String password, String stored, {String? legacySalt}) {
    if (stored.isEmpty) return false; // Google／Apple 帳號冇密碼
    final parsed = _parse(stored);
    if (parsed != null) {
      final (m, t, p, salt, expected) = parsed;
      return constantTimeEquals(_derive(password, salt, m, t, p), expected);
    }
    if (legacySalt == null) return false;
    final legacy =
        sha256.convert(utf8.encode('$legacySalt:$password')).toString();
    return constantTimeEquals(utf8.encode(legacy), utf8.encode(stored));
  }

  @override
  bool needsRehash(String stored) {
    final parsed = _parse(stored);
    if (parsed == null) return true;
    final (m, t, p, _, _) = parsed;
    return m < memoryKiB || t < iterations || p != parallelism;
  }
}
