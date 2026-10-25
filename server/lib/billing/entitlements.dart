/// 訂閱權益：屬於伺服器帳號（唔係某部機／某個平台），Android 買咗 iOS 都用到。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'store_clients.dart';

/// 過期後仲俾用幾耐（扣款延遲、時鐘差）。
const premiumGrace = Duration(days: 3);

/// 收費產品 id（Play Console 同 App Store Connect 都用呢個）。
const premiumProductId = 'premium_monthly';

/// 呢個訂閱已經綁咗第二個帳號。
class EntitlementConflict implements Exception {
  @override
  String toString() => '呢個訂閱已經連結咗另一個帳號';
}

/// 買嗰陣傳俾商店嘅帳號識別（Play obfuscatedAccountId／Apple appAccountToken）。
/// 用 user id 嘅 SHA-256 砌成 UUID 格式（Apple 要求 UUID）；唔洩露 user id。
String accountTokenFor(String userId) {
  final h = sha256.convert(utf8.encode('mahjong-fan:$userId')).bytes;
  String hex(int from, int to) => h
      .sublist(from, to)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

/// 管理員手動俾嘅 Premium：platform = 'admin'（同商店紀錄分開，商店 webhook
/// 只會改返自己 (platform, originalTransactionId) 嗰行，蓋唔到佢）。
const adminSource = 'admin';
const adminProductId = 'admin_grant';

/// 「永久」= 9999 年。
final adminPermanentExpiry = DateTime.utc(9999, 12, 31);

class Entitlement {
  const Entitlement({
    required this.platform,
    required this.productId,
    required this.expiresAt,
    required this.status,
  });
  final String platform;
  final String productId;
  final DateTime expiresAt;
  final String status;

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'productId': productId,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
        'status': status,
      };
}

class EntitlementRepository {
  EntitlementRepository(this.db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;
  final Database db;
  final DateTime Function() _clock;

  /// 寫入／更新。同一個 (platform, originalTransactionId) 只可以屬於一個帳號。
  void save(String userId, StoreSubscription s) {
    final owner = ownerOf(s.platform, s.originalTransactionId);
    if (owner != null && owner != userId) throw EntitlementConflict();
    final now = _clock().millisecondsSinceEpoch;
    db.execute(
      '''
INSERT INTO entitlements (user_id, platform, product_id, original_transaction_id,
  purchase_token, expires_at, status, auto_renew, created_at, updated_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(platform, original_transaction_id) DO UPDATE SET
  product_id = excluded.product_id, purchase_token = excluded.purchase_token,
  expires_at = excluded.expires_at, status = excluded.status,
  auto_renew = excluded.auto_renew, updated_at = excluded.updated_at
''',
      [
        userId,
        s.platform,
        s.productId,
        s.originalTransactionId,
        s.purchaseToken,
        s.expiresAt.millisecondsSinceEpoch,
        s.status.name,
        s.autoRenew ? 1 : 0,
        now,
        now,
      ],
    );
  }

  String? ownerOf(String platform, String originalTransactionId) {
    final rows = db.select(
      'SELECT user_id FROM entitlements '
      'WHERE platform = ? AND original_transaction_id = ?',
      [platform, originalTransactionId],
    );
    return rows.isEmpty ? null : rows.first['user_id'] as String;
  }

  /// webhook 用：由 purchase token（Google）搵返紀錄。
  ({String userId, String originalId})? byPurchaseToken(String token) {
    final rows = db.select(
      'SELECT user_id, original_transaction_id FROM entitlements '
      'WHERE purchase_token = ? OR original_transaction_id = ?',
      [token, token],
    );
    if (rows.isEmpty) return null;
    return (
      userId: rows.first['user_id'] as String,
      originalId: rows.first['original_transaction_id'] as String,
    );
  }

  /// 由買嗰陣傳入嘅帳號識別搵返用戶（webhook 第一次見到某個訂閱時用）。
  String? userForAccountToken(String token) {
    final rows =
        db.select('SELECT id FROM users WHERE billing_token = ?', [token]);
    return rows.isEmpty ? null : rows.first['id'] as String;
  }

  /// 確保用戶有 billing_token（買之前 App 會攞）。
  String ensureAccountToken(String userId) {
    final token = accountTokenFor(userId);
    db.execute(
      'UPDATE users SET billing_token = ? WHERE id = ? AND billing_token IS NULL',
      [token, userId],
    );
    return token;
  }

  /// 而家有效嘅權益（揀最遲到期嗰個）；過期 + [premiumGrace] 先算冇。
  Entitlement? active(String userId) {
    final rows = db.select(
      "SELECT * FROM entitlements WHERE user_id = ? AND status != 'revoked' "
      'ORDER BY expires_at DESC LIMIT 1',
      [userId],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    final expires = DateTime.fromMillisecondsSinceEpoch(r['expires_at'] as int);
    if (expires.add(premiumGrace).isBefore(_clock())) return null;
    return Entitlement(
      platform: r['platform'] as String,
      productId: r['product_id'] as String,
      expiresAt: expires,
      status: r['status'] as String,
    );
  }

  /// 管理員俾 Premium（[expiresAt] null = 永久）。每個用戶一行，再俾就更新。
  void grantAdmin(String userId, {DateTime? expiresAt}) {
    final now = _clock().millisecondsSinceEpoch;
    final exp = (expiresAt ?? adminPermanentExpiry).millisecondsSinceEpoch;
    db.execute(
      '''
INSERT INTO entitlements (user_id, platform, product_id, original_transaction_id,
  purchase_token, expires_at, status, auto_renew, created_at, updated_at)
VALUES (?, '$adminSource', '$adminProductId', ?, NULL, ?, 'active', 0, ?, ?)
ON CONFLICT(platform, original_transaction_id) DO UPDATE SET
  expires_at = excluded.expires_at, status = 'active', updated_at = excluded.updated_at
''',
      [userId, 'admin:$userId', exp, now, now],
    );
  }

  /// 收返管理員俾嘅 Premium（商店訂閱唔郁）。
  void revokeAdmin(String userId) => db.execute(
        "UPDATE entitlements SET status = 'revoked', updated_at = ? "
        "WHERE platform = '$adminSource' AND original_transaction_id = ?",
        [_clock().millisecondsSinceEpoch, 'admin:$userId'],
      );

  /// 全部權益（管理後台）；[source] = google／apple／admin；
  /// [expiringWithin] = 呢段時間內到期（未過期）。
  List<Map<String, dynamic>> listAll({
    String? source,
    String? userId,
    Duration? expiringWithin,
    int offset = 0,
    int limit = 100,
  }) {
    final now = _clock().millisecondsSinceEpoch;
    final where = <String>[];
    final args = <Object?>[];
    if (source != null) {
      where.add('e.platform = ?');
      args.add(source);
    }
    if (userId != null) {
      where.add('e.user_id = ?');
      args.add(userId);
    }
    if (expiringWithin != null) {
      where.add("e.expires_at BETWEEN ? AND ? AND e.status != 'revoked'");
      args
        ..add(now)
        ..add(now + expiringWithin.inMilliseconds);
    }
    final rows = db.select(
      'SELECT e.*, u.username FROM entitlements e '
      'LEFT JOIN users u ON u.id = e.user_id '
      '${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} '
      'ORDER BY e.expires_at ASC LIMIT ${limit.clamp(1, 500)} OFFSET ${offset < 0 ? 0 : offset}',
      args,
    );
    final permanent = adminPermanentExpiry.millisecondsSinceEpoch;
    return [
      for (final r in rows)
        {
          'id': r['id'],
          'userId': r['user_id'],
          'username': r['username'],
          'source': r['platform'],
          'productId': r['product_id'],
          'expiresAt': r['expires_at'],
          'permanent': (r['expires_at'] as int) >= permanent,
          'status': r['status'],
          'autoRenew': r['auto_renew'] == 1,
          'active': r['status'] != 'revoked' &&
              (r['expires_at'] as int) + premiumGrace.inMilliseconds > now,
        },
    ];
  }
}
