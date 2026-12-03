/// G-P1-04 產品事件推播：可注入 sender（測試 Fake；正式 FCM；缺密鑰＝dry-run）。
/// 唔同 Billing RTDN（Google/Apple webhook）混用。
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// 產品推播類型（payload `data.type`；Client deep link 用）。
abstract final class ProductPushType {
  static const handRecorded = 'hand.recorded';
  static const correctionRequested = 'correction.requested';
  static const friendInvite = 'friend.invite';
  static const settlementProduced = 'settlement.produced';
}

class ProductPushMessage {
  const ProductPushMessage({
    required this.userIds,
    required this.type,
    required this.data,
    this.title,
    this.body,
  });

  /// 目標用戶（sender 再查 token；空＝唔送）。
  final List<String> userIds;

  /// 見 [ProductPushType]。
  final String type;

  /// FCM data（全部 String；唔放秘密）。
  final Map<String, String> data;

  final String? title;
  final String? body;
}

/// 已解析成裝置 token 嘅一則送出（Fake／FCM 用）。
class ResolvedPush {
  const ResolvedPush({
    required this.userId,
    required this.token,
    required this.type,
    required this.data,
    this.title,
    this.body,
  });
  final String userId;
  final String token;
  final String type;
  final Map<String, String> data;
  final String? title;
  final String? body;
}

abstract interface class PushSender {
  /// false = 未設定 FCM：dry-run（記 log，唔 fail 業務）。
  bool get configured;

  /// 送已解析 token；唔應 throw 到業務路徑（實作內部吞／記）。
  Future<void> sendResolved(List<ResolvedPush> messages);
}

/// 測試用：記錄每次 resolved 送出。
class FakePushSender implements PushSender {
  FakePushSender();
  final List<ResolvedPush> sent = [];
  @override
  bool get configured => true;
  @override
  Future<void> sendResolved(List<ResolvedPush> messages) async {
    sent.addAll(messages);
  }

  void clear() => sent.clear();

  List<ResolvedPush> ofType(String type) =>
      sent.where((m) => m.type == type).toList();

  Set<String> userIdsOfType(String type) =>
      {for (final m in ofType(type)) m.userId};
}

/// 缺 FCM 密鑰時：印 skip，唔 fail。
class LoggingPushSender implements PushSender {
  LoggingPushSender([this.out]);
  final IOSink? out;
  @override
  bool get configured => false;
  @override
  Future<void> sendResolved(List<ResolvedPush> messages) async {
    final sink = out ?? stdout;
    for (final m in messages) {
      sink.writeln(
        '[push:dry-run] type=${m.type} user=${m.userId} '
        'token…${m.token.length > 8 ? m.token.substring(m.token.length - 8) : m.token} '
        'data=${m.data}',
      );
    }
  }
}

/// FCM Legacy HTTP（`FCM_SERVER_KEY`）。無 key 唔應建構。
class FcmLegacyPushSender implements PushSender {
  FcmLegacyPushSender({required this.serverKey, http.Client? client})
      : _client = client ?? http.Client();
  final String serverKey;
  final http.Client _client;

  static final _endpoint = Uri.parse('https://fcm.googleapis.com/fcm/send');
  static const _timeout = Duration(seconds: 8);

  @override
  bool get configured => true;

  @override
  Future<void> sendResolved(List<ResolvedPush> messages) async {
    // 逐 token 送（簡單；本輪無 SLA）
    for (final m in messages) {
      try {
        final body = <String, dynamic>{
          'to': m.token,
          'priority': 'high',
          'data': {
            'type': m.type,
            ...m.data,
          },
          if (m.title != null || m.body != null)
            'notification': {
              if (m.title != null) 'title': m.title,
              if (m.body != null) 'body': m.body,
            },
        };
        final res = await _client
            .post(
              _endpoint,
              headers: {
                'Authorization': 'key=$serverKey',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(body),
            )
            .timeout(_timeout);
        if (res.statusCode >= 400) {
          stderr.writeln(
            '[push:fcm] HTTP ${res.statusCode} type=${m.type} '
            'user=${m.userId}: ${res.body}',
          );
        }
      } catch (e) {
        stderr.writeln('[push:fcm] error type=${m.type} user=${m.userId}: $e');
      }
    }
  }
}
