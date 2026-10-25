import 'dart:convert';
import 'dart:typed_data';

import 'package:scoring/scoring.dart' show GameSession, encodeSession;

import '../data/game_repository.dart';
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
  });
  final int uploaded;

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
    final meId = await repo.mePlayerId();
    if (meId != null) await repo.linkAccount(meId, me.id);
    var uploaded = 0;
    final conflicts = <String, Set<String>>{};
    final deleted = <String>{};
    try {
      if (meId != null && await repo.getKv('avatar_pending') == '1') {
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
        for (final r in records.where((r) => pending.contains(r.id))) {
          try {
            final game = await repo.loadSession(r.id);
            await api.putSession(
              r.id,
              uploadPayload(
                r,
                links,
                live: live.contains(r.id),
                game: game,
              ),
            );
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
            if (e.isInLiveGame) conflicts[r.id] = e.busyUserIds;
            // 例如有人未加好友（403）：留低下次再試，繼續其他場。
          }
        }
      }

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
      );
    }
    return SyncOutcome(
      uploaded: uploaded,
      offline: false,
      liveConflicts: conflicts,
      remotelyDeleted: deleted,
    );
  }

  /// 第二部機／重裝：Premium 同步後將伺服器上我份嘅牌局拉落本機，主頁先睇到。
  Future<int> hydrateLocalSessions() async {
    if (api.me == null) return 0;
    try {
      final raw = await api.mySessions();
      final localIds = {for (final s in await repo.listSessions()) s.id};
      final gone = await repo.tombstonedIds();
      var n = 0;
      for (final s in raw) {
        final id = s['id'] as String?;
        if (id == null || localIds.contains(id) || gone.contains(id)) continue;
        Map<String, dynamic> full = Map<String, dynamic>.from(s);
        try {
          full = await api.session(id);
        } on ApiException {
          // 清單摘要
        }
        final game = full['game'];
        final players =
            (full['players'] as List? ?? const []).cast<Map<String, dynamic>>();
        if (game is Map<String, dynamic>) {
          await importHostedGame(repo, game, players);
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
    final meId = await repo.mePlayerId();
    if (meId == null) return [];
    try {
      final raw = await api.mySessions();
      final byAccount = {
        for (final e in (await repo.accountLinks()).entries) e.value: e.key,
      };
      byAccount[me.id] = meId;
      // 本機刪咗但未通知伺服器嘅，唔好喺伺服器清單出返嚟。
      final gone = await repo.tombstonedIds();
      return [
        for (final s in raw)
          if (!gone.contains(s['id'])) recordFromServer(s, byAccount),
      ];
    } on ApiException {
      return [];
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
}) {
  final encoded = game == null ? null : encodeSession(game);
  final fits = encoded != null &&
      utf8.encode(jsonEncode(encoded)).length <= maxGameUploadBytes;
  return {
    if (fits) 'game': encoded,
    if (live) 'live': true,
    if (r.mode != null) 'mode': r.mode!.name,
    'title': r.title,
    'groupName': r.groupName,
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
Future<MyRecords> loadMyRecords(GameRepository repo, ApiClient api) async {
  final meId = await repo.mePlayerId();
  final local = await repo.settledRecords();
  final remote = await SyncService(repo, api).remoteRecords();
  final merged = mergeRecords(local, remote);
  return MyRecords(
    meId: meId,
    records: merged,
    remoteOnly: merged.where((r) => r.remote).length,
  );
}
