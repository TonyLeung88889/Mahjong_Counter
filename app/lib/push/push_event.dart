/// G-P1-04：產品事件推播（記鋪／更正／邀請／找數），**非** Billing RTDN。
/// BE 契約：`MJ-NEXT-G-P1-04-api-draft.md`（FCM data，全 String）。
enum PushEventType {
  handRecorded('hand.recorded'),
  correctionRequested('correction.requested'),
  friendInvite('friend.invite'),
  settlementGenerated('settlement.produced');

  const PushEventType(this.wire);
  final String wire;

  static PushEventType? parse(String? raw) {
    switch (raw) {
      case 'hand.recorded':
      case 'session.hand_recorded': // 早期 FE draft alias
        return PushEventType.handRecorded;
      case 'correction.requested':
      case 'session.correction_requested':
        return PushEventType.correctionRequested;
      case 'friend.invite':
      case 'friend.invited':
        return PushEventType.friendInvite;
      case 'settlement.produced':
      case 'session.settlement_generated':
        return PushEventType.settlementGenerated;
    }
    return null;
  }
}

/// 點開推播去邊。session 類入 LiveGameScreen；邀請入好友 incoming。
enum PushRouteKind { session, friends }

class PushRoute {
  const PushRoute.session(this.sessionId, [this.flow])
      : kind = PushRouteKind.session,
        correctionId = null,
        fromUserId = null;
  const PushRoute.correction(this.sessionId, this.correctionId)
      : kind = PushRouteKind.session,
        flow = PushEventType.correctionRequested,
        fromUserId = null;
  const PushRoute.friends([this.fromUserId])
      : kind = PushRouteKind.friends,
        sessionId = null,
        flow = PushEventType.friendInvite,
        correctionId = null;

  final PushRouteKind kind;
  final String? sessionId;
  final PushEventType? flow;
  final String? correctionId;
  final String? fromUserId;
}

class PushEvent {
  PushEvent({
    required this.type,
    this.sessionId,
    this.actorUserId,
    this.correctionId,
    this.fromUserId,
  }) : assert(
          type == PushEventType.friendInvite || sessionId != null,
          'session 類推播一定要有 sessionId',
        );

  final PushEventType type;
  final String? sessionId;
  final String? actorUserId;
  final String? correctionId;
  final String? fromUserId;

  /// 解析 FCM `data`。未知 type／缺 sessionId 就回 null（唔誤開 Billing／其他畫面）。
  static PushEvent? fromData(Map<String, dynamic>? data) {
    if (data == null) return null;
    final type = PushEventType.parse(data['type']?.toString());
    if (type == null) return null;
    String? str(String key) {
      final v = data[key]?.toString().trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final sessionId = str('sessionId');
    if (type != PushEventType.friendInvite && sessionId == null) return null;
    return PushEvent(
      type: type,
      sessionId: sessionId,
      actorUserId: str('actorUserId'),
      correctionId: str('correctionId'),
      fromUserId: str('fromUserId'),
    );
  }

  PushRoute get route {
    switch (type) {
      case PushEventType.friendInvite:
        return PushRoute.friends(fromUserId);
      case PushEventType.correctionRequested:
        return PushRoute.correction(sessionId!, correctionId);
      case PushEventType.handRecorded:
      case PushEventType.settlementGenerated:
        return PushRoute.session(sessionId!, type);
    }
  }

  /// BE 已排除 actor；client 擋多一重。
  bool isSelf(String? meUserId) =>
      actorUserId != null && meUserId != null && actorUserId == meUserId;
}

/// BE payload：
/// hand.recorded {sessionId}
/// correction.requested {sessionId, correctionId}
/// friend.invite {fromUserId}
/// settlement.produced {sessionId}
const pushPayloadContract = '''
PUT /me/device-tokens {token, platform}
DELETE /me/device-tokens {token}
PATCH /me {pushEnabled}
FCM data.type: hand.recorded | correction.requested | friend.invite | settlement.produced
''';
