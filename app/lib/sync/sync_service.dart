import 'dart:convert';
import 'dart:typed_data';

import 'package:scoring/scoring.dart' show GameSession, Player, encodeSession;
import '../poker/poker_state.dart';

import '../data/day_session_repository.dart';
import '../data/game_repository.dart';
import '../data/models.dart';
import '../roster/candidates.dart';
import '../live/host_control.dart';
import '../net/api_client.dart';
import '../stats/session_stats.dart';

class SyncOutcome {
  const SyncOutcome({
    required this.uploaded,
    required this.offline,
    this.skipped = false,
    this.premiumRequired = false,
    this.emailUnverified = false,
    this.liveConflicts = const {},
    this.remotelyDeleted = const {},
    this.errorMessage,
  });
  final int uploaded;
  final String? errorMessage;

  /// 伺服器回 403 EMAIL_UNVERIFIED：停同步，等驗證電郵。
  final bool emailUnverified;

  /// 上唔到嘅進行中牌局（409 IN_LIVE_GAME）：牌局 id → 喺另一場嘅帳號 id。
  final Map<String, Set<String>> liveConflicts;

  /// 伺服器／管理員已刪（410）。
  final Set<String> remotelyDeleted;

  /// 伺服器回 402（未訂閱／過期）：停同步，改動照留喺本機。
  final bool premiumRequired;

  /// 連唔到伺服器（Mini 熄咗／冇網／逾時）。
  final bool offline;

  /// 本機模式或者未登入，冇做嘢。
  final bool skipped;
}

/// 有網先同 Mac Mini 同步；任何一步失敗都唔影響本機記分。
/// 離線時改咗嘅個人資料（等上傳）。
const profilePendingKey = 'profile_pending';

class SyncService {
  SyncService(this.repo, this.api);

  final GameRepository repo;
  final ApiClient api;

  static final Map<String, Uint8List?> _remoteAvatarCache = {};

  /// 上傳未同步嘅已找數牌局、待上傳頭像，同埋拉已連結好友嘅頭像。
  /// 回傳上傳咗幾多場；未登入或者離線回 0。
  Future<int> sync() async => (await syncDetailed()).uploaded;

  /// 同 [sync]，但會講埋係咪連唔到伺服器（俾自動重試用）。
  Future<SyncOutcome> syncDetailed() async {
    final me = api.me;
    if (me == null || !api.hasServer) {
      return const SyncOutcome(uploaded: 0, offline: false, skipped: true);
    }
    final meId = await repo.ensureMePlayer(
      accountId: me.id,
      displayName: me.displayName,
    );
    var uploaded = 0;
    final conflicts = <String, Set<String>>{};
    final deleted = <String>{};
    String? errorMessage;
    try {
      if (await repo.getKv('avatar_pending') == '1') {
        final bytes = await repo.avatarOf(meId);
        if (bytes == null) {
          await api.deleteAvatar();
        } else {
          await api.uploadAvatar(bytes);
        }
        await repo.setKv('avatar_pending', null);
      }

      final profile = await repo.getKv(profilePendingKey);
      if (profile != null) {
        final m = jsonDecode(profile) as Map<String, dynamic>;
        // 舊版留低嘅 payme／fps 唔再上傳。
        await api.updateMe(displayName: m['displayName'] as String?);
        await repo.setKv(profilePendingKey, null);
      }

      // §33 poker action outbox（client_id 去重上傳）。
      for (final row in await repo.pendingPokerActions()) {
        final sid = row['session_id'] as String;
        final cid = row['client_id'] as String;
        try {
          final action =
              jsonDecode(row['action_json'] as String) as Map<String, dynamic>;
          action['client_id'] = cid;
          action['seq'] = row['seq'];
          action['player_id'] = row['player_id'];
          await api.postPokerAction(sid, action);
          await repo.clearPokerAction(sid, cid);
        } on ApiException catch (e) {
          if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) {
            rethrow;
          }
          if (e.code == 'NOT_YOUR_ACTION' ||
              e.isNotHost ||
              e.isForbiddenOrMissing) {
            await repo.clearPokerAction(sid, cid);
            // 標記俾 GameController 撤回樂觀一手，避免幽靈 pot／turn（G-P1-06）
            final code = e.code == 'MIN_RAISE'
                ? 'MIN_RAISE'
                : (e.isNotHost ? 'NOT_HOST' : (e.code ?? 'NOT_YOUR_ACTION'));
            await repo.setKv('poker_action_rejected:$sid', code);
          }
        } catch (_) {}
      }

      // 先推刪除（tombstone），咁就唔會再上傳返已刪嘅場。
      for (final id in await repo.tombstonedIds()) {
        try {
          await api.deleteSession(id);
          await repo.clearTombstone(id);
        } on ApiException catch (e) {
          if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) {
            rethrow;
          }
          // 唔係枱主／伺服器冇呢場：本機已刪，冇嘢要做。
          if (e.isForbiddenOrMissing || e.isSessionDeleted) {
            await repo.clearTombstone(id);
          }
        }
      }

      final pending = (await repo.unsyncedIds()).toSet();
      if (pending.isNotEmpty) {
        final links = await repo.accountLinks();
        final live = await repo.liveSessionIds();
        final gens = {for (final id in pending) id: repo.changeGeneration(id)};
        final records = await repo.syncRecords();
        // 先上傳已找數場次（釋放伺服器 live_seats），再上傳進行中場次，
        // 避免全日局／連開新場時先傳新場觸發 409 IN_LIVE_GAME 而卡喺「未同步」。
        final toUpload = [
          for (final r in records)
            if (pending.contains(r.id)) r,
        ]..sort((a, b) {
            final aLive = live.contains(a.id) ? 1 : 0;
            final bLive = live.contains(b.id) ? 1 : 0;
            return aLive.compareTo(bLive);
          });
        for (final r in toUpload) {
          try {
            final game = await repo.loadSession(r.id);
            Map<String, dynamic>? pokerJson;
            final pokerRaw = await repo.getKv(pokerStateKey(r.id));
            if (pokerRaw != null && pokerRaw.isNotEmpty) {
              try {
                pokerJson = jsonDecode(pokerRaw) as Map<String, dynamic>;
              } catch (_) {}
            }
            final put = await api.putSession(
              r.id,
              uploadPayload(
                r,
                links,
                live: live.contains(r.id),
                game: game,
                poker: pokerJson,
              ),
            );
            final jc = put['joinCode'] as String?;
            if (jc != null) await repo.saveJoinCode(r.id, jc);
            await repo.markSynced(r.id, generation: gens[r.id]);
            uploaded += 1;
          } on ApiException catch (e) {
            if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) {
              rethrow;
            }
            // 唔再係枱主（轉咗俾第二個人）：伺服器嗰份先係真；進行中嘅本機副本
            // 刪走（之後喺「朋友記緊」唯讀睇），已找數嘅就唔再上傳。
            if (e.isNotHost) {
              if (live.contains(r.id)) {
                await repo.deleteSession(r.id, tombstone: false);
              } else {
                await repo.markSynced(r.id);
              }
              continue;
            }
            // 已喺第二部機刪咗（410）：本機都刪，唔再上傳。
            if (e.isSessionDeleted) {
              await repo.deleteSession(r.id, tombstone: false);
              deleted.add(r.id);
              continue;
            }
            // 有人喺另一場進行中（409）：記低邊個，留低下次再試。
            if (e.isInLiveGame) {
              conflicts[r.id] = e.busyUserIds;
              errorMessage ??= '有另一場進行中牌局（一人一場），請先找數或刪除另一場進行中牌局';
              continue;
            }
            // G-P1-03：中途改 jackpot* → SESSION_LOCKED；唔 markSynced，下次用本機鎖死後再試。
            // （本機 rules 已 final；理論上唔會再傳偷改，留作防禦。）
            if (e.isSessionLocked) {
              errorMessage ??= e.message;
              continue;
            }
            // 例如有人未加好友（403）或其他驗證錯誤：記低原因俾用戶睇，留低下次再試。
            errorMessage ??= e.message;
          }
        }
      }

      await syncGroups();
      await syncRulesPresets();
      await syncDaySessions();

      final links = await repo.accountLinks();
      for (final entry in links.entries) {
        if (entry.key == meId) continue;
        final bytes = await api.fetchAvatar(entry.value);
        if (bytes != null) await repo.setAvatar(entry.key, bytes);
      }
    } on ApiException catch (e) {
      // 離線：下次再同步。402：停，等再訂閱。
      return SyncOutcome(
        uploaded: uploaded,
        offline: e.isOffline,
        premiumRequired: e.isPremiumRequired,
        emailUnverified: e.isEmailUnverified,
        liveConflicts: conflicts,
        remotelyDeleted: deleted,
        errorMessage: e.isOffline ? '無法連線到伺服器，已自動改用本機模式' : e.message,
      );
    }
    return SyncOutcome(
      uploaded: uploaded,
      offline: false,
      liveConflicts: conflicts,
      remotelyDeleted: deleted,
      errorMessage: errorMessage,
    );
  }

  /// 第二部機／重裝：Premium 同步後將伺服器上我份嘅牌局拉落本機，主頁先睇到。
  Future<int> hydrateLocalSessions() async {
    final me = api.me;
    if (me == null) return 0;
    await repo.ensureMePlayer(accountId: me.id, displayName: me.displayName);
    try {
      final raw = await api.mySessions();
      final localIds = {for (final s in await repo.listSessions()) s.id};
      final gone = await repo.tombstonedIds();
      var n = 0;
      for (final s in raw) {
        final id = s['id'] as String?;
        if (id == null || gone.contains(id)) continue;
        final summaryGroupId = s['groupId'] as String?;
        if (localIds.contains(id)) {
          if (summaryGroupId != null && summaryGroupId.isNotEmpty) {
            await repo.backfillSessionGroupId(id, summaryGroupId);
          }
          continue;
        }
        Map<String, dynamic> full = Map<String, dynamic>.from(s);
        try {
          full = await api.session(id);
        } on ApiException {
          // 清單摘要
        }
        final game = full['game'];
        final players =
            (full['players'] as List? ?? const []).cast<Map<String, dynamic>>();
        final groupId = (full['groupId'] as String?) ?? summaryGroupId;
        if (game is Map<String, dynamic>) {
          await importHostedGame(
            repo,
            game,
            players,
            markSynced: true,
            settledAtMs: (full['settledAt'] as num?)?.toInt(),
            groupId: groupId,
          );
        } else {
          await repo.importCloudStub(full);
        }
        n += 1;
        localIds.add(id);
      }
      return n;
    } on ApiException {
      return 0;
    }
  }

  /// 伺服器上有我份、但係本機冇嘅牌局（例如喺第二部機記）。
  Future<List<SessionRecord>> remoteRecords() async {
    final me = api.me;
    if (me == null) return [];
    final meId = await repo.ensureMePlayer(
      accountId: me.id,
      displayName: me.displayName,
    );
    try {
      final raw = await api.mySessions();
      final byAccount = {
        for (final e in (await repo.accountLinks()).entries) e.value: e.key,
      };
      byAccount[me.id] = meId;
      // 本機刪咗但未通知伺服器嘅，唔好喺伺服器清單出返嚟；只計已找數牌局，同本機口徑一致。
      final gone = await repo.tombstonedIds();
      return [
        for (final s in raw)
          if (!gone.contains(s['id']))
            () {
              final rec = recordFromServer(s, byAccount);
              return (!rec.live && rec.settledAt != null) ? rec : null;
            }(),
      ].whereType<SessionRecord>().toList();
    } on ApiException {
      return [];
    }
  }

  /// 推／拉好友分類（名、成員帳號、圖示）。私人，只跟自己帳號。
  Future<void> syncGroups() async {
    final me = api.me;
    if (me == null) return;

    for (final id in await repo.groupTombstones()) {
      try {
        await api.deleteRemoteGroup(id);
        await repo.clearGroupTombstone(id);
      } on ApiException catch (e) {
        if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) rethrow;
        await repo.clearGroupTombstone(id);
      }
    }

    final links = await repo.accountLinks();
    final memberMap = await repo.groupMemberIds();
    for (final row in await repo.dirtyGroups()) {
      final id = row['id'] as String;
      final name = row['name'] as String;
      final updatedAt = (row['updated_at'] as int?) ?? 0;
      final memberAccounts = <String>{
        for (final pid in memberMap[id] ?? const <String>{})
          if (links[pid] != null) links[pid]!,
      };
      memberAccounts.add(me.id);
      try {
        final remote = await api.putGroup(
          id,
          name: name,
          memberIds: memberAccounts.toList(),
          updatedAt: updatedAt,
        );
        final iconPending = (row['icon_pending'] as int?) == 1;
        if (iconPending) {
          // Web：BLOB 可能係 List<int>，唔好當冇圖就 delete 伺服器圖示。
          final bytes = _asBytes(row['icon']);
          if (bytes == null) {
            await api.deleteGroupIcon(id);
            await repo.markGroupSynced(id, clearIconPending: true);
          } else {
            final up = await api.uploadGroupIcon(id, bytes);
            await repo.markGroupSynced(
              id,
              iconVersion: (up['iconVersion'] as num?)?.toInt(),
              clearIconPending: true,
            );
          }
        } else {
          await repo.markGroupSynced(
            id,
            iconVersion: (remote['iconVersion'] as num?)?.toInt(),
          );
        }
      } on ApiException catch (e) {
        if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) rethrow;
      }
    }

    final remoteGroups = await api.listGroups();
    final byAccount = <String, String>{
      for (final e in links.entries) e.value: e.key,
    };
    var mePid = await repo.mePlayerId();
    if (mePid == null) {
      mePid = repo.newId();
      await repo.upsertPlayer(Player(id: mePid, name: me.displayName));
      await repo.setMePlayerId(mePid);
      await repo.linkAccount(mePid, me.id);
    }
    byAccount[me.id] = mePid;

    final nameByAccount = <String, String>{me.id: me.displayName};
    final friendIds = <String>{};
    try {
      final fl = await api.friends();
      for (final u in fl.friends) {
        friendIds.add(u.id);
      }
      for (final u in [...fl.friends, ...fl.incoming, ...fl.outgoing]) {
        nameByAccount[u.id] = u.displayName;
      }
    } on ApiException {
      // ignore
    }

    for (final g in remoteGroups) {
      final id = g['id'] as String?;
      if (id == null) continue;
      if (g['deletedAt'] != null) {
        await repo.applyRemoteGroupDeleted(id);
        continue;
      }
      final name = (g['name'] as String?) ?? '';
      final updatedAt = (g['updatedAt'] as num?)?.toInt() ?? 0;
      final iconVersion = (g['iconVersion'] as num?)?.toInt();
      final memberIds = [
        for (final m in (g['memberIds'] as List? ?? const [])) m.toString()
      ];
      // 圈子 members 有非好友嘅顯示名——唔好一律叫「牌友」。
      for (final raw in (g['members'] as List? ?? const [])) {
        if (raw is! Map) continue;
        final mid = raw['id']?.toString();
        if (mid == null || mid.isEmpty) continue;
        final dn = (raw['displayName'] as String?)?.trim();
        final un = (raw['username'] as String?)?.trim();
        if (dn != null && dn.isNotEmpty) {
          nameByAccount[mid] = dn;
        } else if (un != null && un.isNotEmpty) {
          nameByAccount[mid] = un;
        }
      }

      final localMembers = <String>{mePid};
      for (final accountId in memberIds) {
        var pid = byAccount[accountId];
        final display = nameByAccount[accountId] ?? '牌友';
        if (pid == null) {
          // 只有確認好友先自動重用同名未連結本機玩家，避免非好友圈子成員誤併舊局或觸發 403。
          final isFriend = friendIds.contains(accountId);
          String? reuse;
          if (isFriend) {
            final locals = await repo.allPlayers();
            final links = await repo.accountLinks();
            reuse = uniqueUnlinkedLocalId(
              name: display,
              localPlayers: [for (final x in locals) (id: x.id, name: x.name)],
              accountLinks: links,
              usedPlayers: byAccount.values.toSet(),
            );
          }
          pid = reuse ?? repo.newId();
          await repo.upsertPlayer(Player(id: pid, name: display));
          await repo.linkAccount(
            pid,
            accountId,
            markSessionsPending: isFriend && reuse != null,
          );
          byAccount[accountId] = pid;
        } else if (display != '牌友') {
          // 更新舊時同步嘅「牌友」佔位名
          await repo.upsertPlayer(Player(id: pid, name: display));
        }
        localMembers.add(pid);
      }
      // 保留本機未連結帳號嘅牌友（伺服器只存已註冊 accountId，唔好洗走本機分類）
      final existingLocal = (await repo.groupMemberIds())[id] ?? const <String>{};
      final freshLinks = await repo.accountLinks();
      for (final pid in existingLocal) {
        if (!freshLinks.containsKey(pid)) localMembers.add(pid);
      }

      Uint8List? icon;
      SavedGroup? local;
      for (final x in await repo.allGroups()) {
        if (x.id == id) {
          local = x;
          break;
        }
      }
      final needIcon = iconVersion != null &&
          (local == null || local.iconVersion != iconVersion);
      if (needIcon) {
        try {
          icon = await api.fetchGroupIcon(id);
        } on ApiException {
          icon = null;
        }
      }

      await repo.upsertSyncedGroup(
        id: id,
        name: name,
        updatedAt: updatedAt,
        iconVersion: iconVersion,
        icon: icon,
        rulesJson: g['rulesJson'] as String?,
        memberPlayerIds: localMembers,
        ownerId: g['ownerId'] as String?,
        iAmOwner: g['iAmOwner'] == true,
      );
    }
    // 同步完成後自動合併同名重複圈子（例如本機先建立、雲端再拉落嚟嘅同名圈子）
    await repo.deduplicateGroupsByName();
  }

  Future<void> syncRulesPresets() async {
    if (api.me == null) return;

    for (final id in await repo.rulesPresetTombstones()) {
      try {
        await api.deleteRemoteRulesPreset(id);
        await repo.clearRulesPresetTombstone(id);
      } on ApiException catch (e) {
        if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) rethrow;
        await repo.clearRulesPresetTombstone(id);
      }
    }

    for (final row in await repo.dirtyRulesPresets()) {
      final id = row['id'] as String;
      final deletedAt = row['deleted_at'] as int?;
      try {
        if (deletedAt != null) {
          await api.deleteRemoteRulesPreset(id);
          await repo.clearRulesPresetTombstone(id);
          await repo.markRulesPresetSynced(id);
          continue;
        }
        final remote = await api.putRulesPreset(
          id,
          name: row['name'] as String,
          rulesJson: row['rules_json'] as String,
          updatedAt: (row['updated_at'] as int?) ?? 0,
        );
        await repo.markRulesPresetSynced(
          id,
          updatedAt: (remote['updatedAt'] as num?)?.toInt(),
        );
      } on ApiException catch (e) {
        if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) rethrow;
      }
    }

    final remote = await api.listRulesPresets();
    for (final g in remote) {
      final id = g['id'] as String?;
      if (id == null) continue;
      final rulesJson = g['rulesJson'];
      String rulesStr;
      if (rulesJson is String) {
        rulesStr = rulesJson;
      } else if (rulesJson is Map) {
        rulesStr = jsonEncode(rulesJson);
      } else {
        continue;
      }
      await repo.applyRemoteRulesPreset(
        id: id,
        name: (g['name'] as String?) ?? '',
        rulesJson: rulesStr,
        updatedAt: (g['updatedAt'] as num?)?.toInt() ?? 0,
        deletedAt: (g['deletedAt'] as num?)?.toInt(),
      );
    }
  }

  /// 推／拉全日局（合併全日後會永久儲存在伺服器並同步到同一帳號嘅其他裝置）。
  Future<void> syncDaySessions() async {
    if (api.me == null) return;
    final dayRepo = DaySessionRepository(repo.appDb, repo);

    for (final id in await dayRepo.daySessionTombstones()) {
      try {
        await api.deleteRemoteDaySession(id);
        await dayRepo.clearDaySessionTombstone(id);
      } on ApiException catch (e) {
        if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) rethrow;
        await dayRepo.clearDaySessionTombstone(id);
      }
    }

    for (final row in await dayRepo.dirtyDaySessions()) {
      final id = row['id'] as String;
      try {
        final gameIds = await dayRepo.gameIdsOfDay(id);
        final remote = await api.putDaySession(id, {
          'title': row['title'],
          'date': row['date'],
          'groupId': row['group_id'],
          'status': row['status'],
          'playersJson': row['players_json'],
          'hkRulesJson': row['hk_rules_json'],
          'paomaRulesJson': row['paoma_rules_json'],
          'pokerRulesJson': row['poker_rules_json'],
          'enabledModesJson': row['enabled_modes_json'],
          'gameIds': gameIds,
          'createdAt': row['created_at'],
          'settledAt': row['settled_at'],
          'updatedAt': row['updated_at'],
        });
        await dayRepo.markDaySessionSynced(
          id,
          updatedAt: (remote['updatedAt'] as num?)?.toInt(),
        );
      } on ApiException catch (e) {
        if (e.isOffline || e.isPremiumRequired || e.isEmailUnverified) rethrow;
      }
    }

    final remote = await api.listDaySessions();
    for (final g in remote) {
      await dayRepo.applyRemoteDaySession(g);
    }
  }

  Future<Uint8List?> remoteAvatar(String userId) async {
    if (_remoteAvatarCache.containsKey(userId)) {
      return _remoteAvatarCache[userId];
    }
    if (api.me == null) return null;
    try {
      final b = await api.fetchAvatar(userId);
      _remoteAvatarCache[userId] = b;
      return b;
    } on ApiException {
      return null;
    }
  }

  static void forgetAvatar(String userId) => _remoteAvatarCache.remove(userId);
}

/// 本機牌局 → 伺服器格式。`key` 用本機玩家 id；有連結帳號就附 `userId`。
/// 逐鋪資料超過呢個大細就唔上傳（伺服器一場限 64 KB）。
const maxGameUploadBytes = 48 * 1024;

/// [game]：逐鋪資料，參與者喺自己部機睇流水／統計用（只有名，冇收款資料）。
Map<String, dynamic> uploadPayload(
  SessionRecord r,
  Map<String, String> accountLinks, {
  bool live = false,
  GameSession? game,
  Map<String, dynamic>? poker,
}) {
  final encoded = game == null ? null : encodeSession(game, poker: poker);
  final fits = encoded != null &&
      utf8.encode(jsonEncode(encoded)).length <= maxGameUploadBytes;
  return {
    if (fits) 'game': encoded,
    if (live) 'live': true,
    if (r.mode != null) 'mode': r.mode!.name,
    'title': r.title,
    'groupName': r.groupName,
    if (r.groupId != null) 'groupId': r.groupId,
    'startedAt': r.startedAt.millisecondsSinceEpoch,
    // 找數完場：一定要帶 settledAt，伺服器先會清 live_seats 同標完場。
    if (!live && r.settledAt != null)
      'settledAt': r.settledAt!.millisecondsSinceEpoch,
    'players': [
      for (final e in r.nets.entries)
        {
          'key': e.key,
          'name': r.names[e.key] ?? '玩家',
          'userId': accountLinks[e.key],
          'net': e.value,
          if (r.counts[e.key] case final c?) ...{
            'hu': c.hu,
            'zimo': c.zimo,
            'chong': c.chong,
          },
        },
    ],
    'transfers': [
      for (final t in r.transfers)
        {'from': t.fromId, 'to': t.toId, 'amount': t.amount},
    ],
    if (r.swaps.isNotEmpty)
      'swaps': [
        for (final w in r.swaps)
          {
            'afterHand': w.afterHand,
            'seat': w.seat,
            'out': w.outId,
            'in': w.inId,
          },
      ],
  };
}

/// 伺服器牌局 → [SessionRecord]。
///
/// [localByAccount]：伺服器帳號 id → 本機玩家 id。冇連結嘅帳號用
/// `u:<帳號>`；冇帳號嘅臨時玩家用 `g:<牌局>:<key>`，唔會撞埋一齊。
SessionRecord recordFromServer(
  Map<String, dynamic> s,
  Map<String, String> localByAccount,
) {
  final sid = s['id'] as String;
  final keyToId = <String, String>{};
  final nets = <String, int>{};
  final names = <String, String>{};
  final counts = <String, PlayerCounts>{};
  for (final p in (s['players'] as List).cast<Map<String, dynamic>>()) {
    final key = p['key'] as String;
    final userId = p['userId'] as String?;
    final id = userId == null
        ? 'g:$sid:$key'
        : (localByAccount[userId] ?? 'u:$userId');
    keyToId[key] = id;
    nets[id] = (p['net'] as num).toInt();
    names[id] = p['name'] as String;
    if (p['hu'] is num) {
      counts[id] = PlayerCounts(
        hu: (p['hu'] as num).toInt(),
        zimo: (p['zimo'] as num? ?? 0).toInt(),
        chong: (p['chong'] as num? ?? 0).toInt(),
      );
    }
  }
  return SessionRecord(
    id: sid,
    title: s['title'] as String? ?? '牌局',
    groupName: s['groupName'] as String?,
    groupId: s['groupId'] as String?,
    startedAt: DateTime.fromMillisecondsSinceEpoch(
      (s['startedAt'] as num).toInt(),
    ),
    settledAt: s['settledAt'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch((s['settledAt'] as num).toInt()),
    nets: nets,
    names: names,
    transfers: [
      for (final t
          in (s['transfers'] as List? ?? const []).cast<Map<String, dynamic>>())
        if (keyToId[t['from']] != null && keyToId[t['to']] != null)
          TransferRecord(
            fromId: keyToId[t['from']]!,
            toId: keyToId[t['to']]!,
            amount: t['amount'] as num,
          ),
    ],
    remote: true,
    mode: parseGameMode(s['mode']),
    counts: counts,
    live: s['live'] == true,
    swaps: [
      for (final w
          in (s['swaps'] as List? ?? const []).cast<Map<String, dynamic>>())
        if (keyToId[w['out']] != null && keyToId[w['in']] != null)
          SwapRecord(
            afterHand: (w['afterHand'] as num).toInt(),
            seat: (w['seat'] as num).toInt(),
            outId: keyToId[w['out']]!,
            inId: keyToId[w['in']]!,
          ),
    ],
  );
}

class MyRecords {
  const MyRecords({
    required this.meId,
    required this.records,
    required this.remoteOnly,
  });

  final String? meId;
  final List<SessionRecord> records;

  /// 只喺伺服器先有嘅場數。
  final int remoteOnly;
}

/// 本機已找數牌局 + （有登入同網絡時）伺服器上我份嘅牌局，同 id 以本機為準。
Future<MyRecords> loadMyRecords(
  GameRepository repo,
  ApiClient api, {
  bool includeRemote = true,
}) async {
  final me = api.me;
  final meId = me != null
      ? await repo.ensureMePlayer(
          accountId: me.id,
          displayName: me.displayName,
        )
      : await repo.mePlayerId();
  final local = await repo.settledRecords();
  final remote =
      includeRemote ? await SyncService(repo, api).remoteRecords() : const <SessionRecord>[];
  final merged = includeRemote ? mergeRecords(local, remote) : local;
  return MyRecords(
    meId: meId,
    records: merged,
    remoteOnly: merged.where((r) => r.remote).length,
  );
}

Uint8List? _asBytes(Object? v) {
  if (v == null) return null;
  if (v is Uint8List) return v.isEmpty ? null : v;
  if (v is List<int>) return v.isEmpty ? null : Uint8List.fromList(v);
  return null;
}
