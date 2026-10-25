/// App Store Server Notifications v2 嘅 JWS 驗證：
/// x5c 證書鏈 → 釘死 Apple Root CA - G3（SHA-256 指紋）→ 逐張驗簽名同有效期
/// → leaf 要有 Apple 嘅 OID → 用 leaf 公鑰驗 ES256 簽名。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:pointycastle/export.dart';

/// Apple Root CA - G3 嘅 SHA-256 指紋（https://www.apple.com/certificateauthority/）。
const appleRootCaG3Sha256 =
    '63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179';

class JwsVerificationException implements Exception {
  const JwsVerificationException(this.message);
  final String message;
  @override
  String toString() => 'JwsVerificationException: $message';
}

abstract interface class SignedPayloadVerifier {
  /// 驗證並回傳 payload；唔啱就 throw [JwsVerificationException]。
  Map<String, dynamic> verify(String jws);
}

class AppleJwsVerifier implements SignedPayloadVerifier {
  AppleJwsVerifier({
    this.pinnedRootSha256 = const {appleRootCaG3Sha256},
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Set<String> pinnedRootSha256;
  final DateTime Function() _clock;

  /// 1.2.840.113635.100.6.11.1（App Store 收據簽名 leaf）。
  static final _leafOid = Uint8List.fromList(
      [0x06, 0x0A, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x63, 0x64, 0x06, 0x0B, 0x01]);

  /// 1.2.840.113635.100.6.2.1（Apple WWDR 中介證書）。
  static final _intermediateOid = Uint8List.fromList(
      [0x06, 0x0A, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x63, 0x64, 0x06, 0x02, 0x01]);

  @override
  Map<String, dynamic> verify(String jws) {
    final parts = jws.split('.');
    if (parts.length != 3) throw const JwsVerificationException('格式唔啱');
    final Map<String, dynamic> header;
    final Map<String, dynamic> payload;
    try {
      header =
          jsonDecode(utf8.decode(_b64url(parts[0]))) as Map<String, dynamic>;
      payload =
          jsonDecode(utf8.decode(_b64url(parts[1]))) as Map<String, dynamic>;
    } on Object {
      throw const JwsVerificationException('格式唔啱');
    }
    if (header['alg'] != 'ES256') {
      throw const JwsVerificationException('alg 唔係 ES256');
    }
    final x5c = header['x5c'];
    if (x5c is! List || x5c.length < 2 || x5c.any((c) => c is! String)) {
      throw const JwsVerificationException('冇 x5c 證書鏈');
    }
    final ders = [for (final c in x5c) base64.decode(c as String)];
    final certs = [for (final d in ders) _Cert.parse(d)];
    final rootHash = sha256.convert(ders.last).toString();
    if (!pinnedRootSha256.contains(rootHash)) {
      throw const JwsVerificationException('根證書唔係 Apple');
    }
    final now = _clock().toUtc();
    for (var i = 0; i < certs.length; i++) {
      final c = certs[i];
      if (now.isBefore(c.notBefore) || now.isAfter(c.notAfter)) {
        throw const JwsVerificationException('證書過期／未生效');
      }
      final issuer = i + 1 < certs.length ? certs[i + 1] : c;
      if (!issuer.verify(c.tbs, c.signature, c.sigDigest)) {
        throw const JwsVerificationException('證書鏈簽名唔啱');
      }
    }
    if (!_contains(ders.first, _leafOid)) {
      throw const JwsVerificationException('leaf 唔係 App Store 證書');
    }
    if (certs.length > 2 && !_contains(ders[1], _intermediateOid)) {
      throw const JwsVerificationException('中介證書唔係 Apple WWDR');
    }
    final sig = _b64url(parts[2]);
    if (sig.length != 64) throw const JwsVerificationException('簽名長度唔啱');
    final ok = certs.first.verify(
      Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}')),
      (_unsigned(sig.sublist(0, 32)), _unsigned(sig.sublist(32))),
      SHA256Digest(),
    );
    if (!ok) throw const JwsVerificationException('JWS 簽名唔啱');
    return payload;
  }

  static Uint8List _b64url(String s) =>
      base64Url.decode(s.padRight((s.length + 3) & ~3, '='));

  static bool _contains(Uint8List hay, Uint8List needle) {
    outer:
    for (var i = 0; i + needle.length <= hay.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (hay[i + j] != needle[j]) continue outer;
      }
      return true;
    }
    return false;
  }
}

BigInt _unsigned(List<int> bytes) {
  var r = BigInt.zero;
  for (final b in bytes) {
    r = (r << 8) | BigInt.from(b);
  }
  return r;
}

/// DER TLV。
class _Tlv {
  _Tlv(this.tag, this.bytes, this.start, this.headerLen, this.length);
  final int tag;
  final Uint8List bytes;
  final int start;
  final int headerLen;
  final int length;
  int get end => start + headerLen + length;
  Uint8List get value => Uint8List.sublistView(bytes, start + headerLen, end);
  Uint8List get raw => Uint8List.sublistView(bytes, start, end);

  static _Tlv read(Uint8List b, int pos) {
    if (pos + 2 > b.length) throw const JwsVerificationException('DER 唔完整');
    final tag = b[pos];
    var len = b[pos + 1];
    var hl = 2;
    if (len & 0x80 != 0) {
      final n = len & 0x7F;
      if (n == 0 || n > 4 || pos + 2 + n > b.length) {
        throw const JwsVerificationException('DER 長度唔啱');
      }
      len = 0;
      for (var i = 0; i < n; i++) {
        len = (len << 8) | b[pos + 2 + i];
      }
      hl += n;
    }
    if (pos + hl + len > b.length) {
      throw const JwsVerificationException('DER 唔完整');
    }
    return _Tlv(tag, b, pos, hl, len);
  }

  List<_Tlv> children() {
    final out = <_Tlv>[];
    var p = start + headerLen;
    while (p < end) {
      final c = read(bytes, p);
      out.add(c);
      p = c.end;
    }
    return out;
  }
}

class _Cert {
  _Cert({
    required this.tbs,
    required this.signature,
    required this.sigDigest,
    required this.curve,
    required this.point,
    required this.notBefore,
    required this.notAfter,
  });

  final Uint8List tbs;
  final (BigInt, BigInt) signature;
  final Digest sigDigest;
  final String curve;
  final Uint8List point;
  final DateTime notBefore;
  final DateTime notAfter;

  static const _ecdsaSha256 = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02];
  static const _ecdsaSha384 = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x03];
  static const _p256 = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07];
  static const _p384 = [0x2B, 0x81, 0x04, 0x00, 0x22];

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static _Cert parse(Uint8List der) {
    try {
      final cert = _Tlv.read(der, 0).children();
      final tbs = cert[0];
      final sigAlgOid = cert[1].children()[0].value;
      final Digest digest;
      if (_eq(sigAlgOid, _ecdsaSha256)) {
        digest = SHA256Digest();
      } else if (_eq(sigAlgOid, _ecdsaSha384)) {
        digest = SHA384Digest();
      } else {
        throw const JwsVerificationException('簽名演算法唔支援');
      }
      final sigBits = cert[2].value; // 第一 byte = unused bits
      final sigSeq = _Tlv.read(Uint8List.sublistView(sigBits, 1), 0).children();
      final r = _unsigned(sigSeq[0].value);
      final s = _unsigned(sigSeq[1].value);
      var fields = tbs.children();
      if (fields.first.tag == 0xA0) fields = fields.sublist(1); // version
      // serial, sigAlg, issuer, validity, subject, spki
      final validity = fields[3].children();
      final spki = fields[5].children();
      final algo = spki[0].children();
      final curveOid = algo[1].value;
      final curve = _eq(curveOid, _p256)
          ? 'prime256v1'
          : _eq(curveOid, _p384)
              ? 'secp384r1'
              : throw const JwsVerificationException('曲線唔支援');
      return _Cert(
        tbs: Uint8List.fromList(tbs.raw),
        signature: (r, s),
        sigDigest: digest,
        curve: curve,
        point: Uint8List.fromList(Uint8List.sublistView(spki[1].value, 1)),
        notBefore: _time(validity[0]),
        notAfter: _time(validity[1]),
      );
    } on JwsVerificationException {
      rethrow;
    } on Object {
      throw const JwsVerificationException('證書解唔到');
    }
  }

  static DateTime _time(_Tlv t) {
    final s = ascii.decode(t.value);
    final full = switch (t.tag) {
      0x17 => '${int.parse(s.substring(0, 2)) >= 50 ? '19' : '20'}$s',
      0x18 => s,
      _ => throw const JwsVerificationException('時間格式唔啱'),
    };
    return DateTime.utc(
      int.parse(full.substring(0, 4)),
      int.parse(full.substring(4, 6)),
      int.parse(full.substring(6, 8)),
      int.parse(full.substring(8, 10)),
      int.parse(full.substring(10, 12)),
      int.parse(full.substring(12, 14)),
    );
  }

  bool verify(Uint8List message, (BigInt, BigInt) sig, Digest digest) {
    try {
      final domain = ECDomainParameters(curve);
      final q = domain.curve.decodePoint(point);
      final signer = ECDSASigner(digest)
        ..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(q, domain)));
      return signer.verifySignature(message, ECSignature(sig.$1, sig.$2));
    } on Object {
      return false;
    }
  }
}
