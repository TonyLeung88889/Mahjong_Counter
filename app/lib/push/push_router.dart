import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../screens/friends_screen.dart';
import '../screens/live_game_screen.dart';
import '../screens/correction_sheet.dart';
import '../screens/settlement_screen.dart';
import '../main.dart' show GameScope;
import 'push_event.dart';

/// 將推播點開變成真正畫面。場已刪／無權：LiveGameFeed 顯示「睇唔到呢場牌局」。
Future<void> openPushRoute(
  BuildContext context, {
  required PushRoute route,
  required ApiClient api,
  required GameRepository repo,
}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  if (route.kind == PushRouteKind.friends) {
    await nav.push(MaterialPageRoute(
      settings: const RouteSettings(name: '/friends'),
      builder: (_) => FriendsScreen(
        api: api,
        repo: repo,
        initialShowIncoming: true,
        highlightUserId: route.fromUserId,
      ),
    ));
    return;
  }
  final sessionId = route.sessionId;
  if (sessionId == null || sessionId.isEmpty) return;
  await nav.push(MaterialPageRoute(
    settings: RouteSettings(name: '/sessions/$sessionId'),
    builder: (_) => LiveGameScreen(
      api: api,
      sessionId: sessionId,
      repo: repo,
      initialPushFlow: route.flow,
    ),
  ));
}

/// 已喺 LiveGameScreen 內：更正／找數深鏈再入一層。
Future<void> openPushSessionFlow(
  BuildContext context, {
  required PushEventType type,
  required ApiClient api,
  String? correctionId,
}) async {
  final game = GameScope.of(context);
  if (type == PushEventType.settlementGenerated) {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          GameScope(controller: game, child: const SettlementScreen()),
    ));
  } else if (type == PushEventType.correctionRequested) {
    await showCorrectionSheet(context, game: game, api: api);
  }
}
