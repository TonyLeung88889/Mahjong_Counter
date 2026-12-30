/// 枱主：接手（轉咗俾我）同轉讓。
///
/// 只有枱主部機改到分（伺服器每次 PUT 都查 owner）。其他人用同一個牌枱畫面
/// 唯讀睇。轉讓時：先上傳最新一份，伺服器改枱主，舊枱主部機刪走本機副本
/// （伺服器有齊），轉返睇；新枱主部機輪詢見到自己係枱主就匯入本機接手記分。
library;

import 'package:flutter/material.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import '../roster/seats.dart';
import '../state/game_controller.dart';
import '../sync/sync_service.dart';

/// 將 JSON 入面等於舊 id 嘅字串（值同 key）換成新 id。
Object? remapIds(Object? v, Map<String, String> ids) {
  if (ids.isEmpty) return v;
  if (v is String) return ids[v] ?? v;
  if (v is List) return [for (final x in v) remapIds(x, ids)];
  if (v is Map) {
    return <String, dynamic>{
      for (final e in v.entries)
        (ids[e.key] ?? e.key as String): remapIds(e.value, ids),
    };
  }
  return v;
}

/// 匯入伺服器上一場牌局（[rawGame] = `game`，[players] = 上傳嘅玩家連結）。
///
/// 連咗帳號、本機已經有對應玩家嘅（例如「我」、已連結嘅好友）會用返本機
/// 玩家 id，戰績唔會分開兩個人。本機已經有呢場就唔再匯入。回傳牌局 id。
Future<String> importHostedGame(
  GameRepository repo,
  Map<String, dynamic> rawGame,
  List<Map<String, dynamic>> players, {
  bool markSynced = false,
  int? settledAtMs,
  String? groupId,
}) async {
  final id = rawGame['id'] as String;
  if (await repo.loadSession(id) != null) {
    if (groupId != null && groupId.isNotEmpty) {
      await repo.backfillSessionGroupId(id, groupId);
    }
    return id;
  }
  final byAccount = {
    for (final e in (await repo.accountLinks()).entries) e.value: e.key,
  };
  final keys =
      {for (final p in players) p['key'] as String?}.whereType<String>();
  final idMap = <String, String>{};
  final links = <String, String>{};
  for (final p in players) {
    final key = p['key'];
    final uid = p['userId'];
    if (key is! String || uid is! String) continue;
    final local = byAccount[uid];
    if (local != null && local != key && !keys.contains(local)) {
      idMap[key] = local;
      links[local] = uid;
    } else {
      links[key] = uid;
    }
  }
  final game = decodeSession(
    remapIds(rawGame, idMap)! as Map<String, dynamic>,
  );
  if (settledAtMs != null) {
    game.status = SessionStatus.settled;
    game.settledAt ??= DateTime.fromMillisecondsSinceEpoch(settledAtMs);
  }
  await repo.importSession(
    game,
    markSynced: markSynced,
    groupId: groupId,
  );
  for (final e in links.entries) {
    await repo.linkAccount(
      e.key,
      e.value,
      markSessionsPending: !markSynced,
    );
  }
  return id;
}

/// 轉讓對象：呢場連咗帳號嘅人（坐緊或者換咗出嚟），自己除外。
Future<List<({String accountId, String name, String seat})>> hostCandidates(
  GameController game,
) async {
  final me = game.api?.me?.id;
  final links = await game.repo.accountLinks();
  final seated = game.players.map((p) => p.id).toList();
  return [
    for (final p in game.participants)
      if (links[p.id] case final acc? when acc != me)
        (
          accountId: acc,
          name: p.name,
          seat: seated.contains(p.id) ? seatWind(seated.indexOf(p.id)) : '已換走',
        ),
  ];
}

/// 轉讓錯誤（顯示俾用家睇）。
class HostTransferException implements Exception {
  const HostTransferException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 將 [game] 轉俾 [accountId] 做枱主：先上傳最新，再叫伺服器轉，成功就刪走本機
/// 副本（伺服器有齊，之後喺「朋友記緊」睇）。
Future<void> transferHost(GameController game, String accountId) async {
  final api = game.api;
  if (api == null || api.me == null) {
    throw const HostTransferException('要登入先轉讓得');
  }
  final id = game.session.id;
  await game.idle;
  final outcome = await SyncService(game.repo, api).syncDetailed();
  if (outcome.offline) {
    throw const HostTransferException('連唔到伺服器，遲啲再試');
  }
  if (outcome.premiumRequired) {
    throw const HostTransferException('即時牌局要 Premium');
  }
  if ((await game.repo.unsyncedIds()).contains(id)) {
    throw const HostTransferException('呢場未上傳到最新（可能有人喺另一場），轉唔到');
  }
  try {
    await api.transferHost(id, accountId);
  } on ApiException catch (e) {
    throw HostTransferException(e.message);
  }
  await game.repo.deleteSession(id, tombstone: false);
}

/// 揀人 → 確認 → 轉讓。成功回傳 true。
Future<bool> showTransferHostSheet(
  BuildContext context,
  GameController game,
) async {
  final people = await hostCandidates(game);
  if (!context.mounted) return false;
  if (people.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('呢場仲未有其他連咗帳號嘅牌友，暫時轉唔到枱主'),
      ),
    );
    return false;
  }
  final picked = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text('轉讓枱主', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('新枱主可以記分；你之後只可以睇'),
          ),
          for (final p in people)
            ListTile(
              key: ValueKey('host-to-${p.accountId}'),
              leading: CircleAvatar(child: Text(p.seat.characters.first)),
              title: Text(p.name),
              subtitle: Text(p.seat),
              onTap: () => Navigator.pop(ctx, p.accountId),
            ),
        ],
      ),
    ),
  );
  if (picked == null || !context.mounted) return false;
  final name = people.firstWhere((p) => p.accountId == picked).name;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('轉俾 $name 做枱主？'),
      content: const Text('轉咗之後只有佢可以記分、還原、找數同刪除；你會變返睇。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('host-transfer-confirm'),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('轉讓'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await transferHost(game, picked);
    return true;
  } on HostTransferException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
    return false;
  }
}
