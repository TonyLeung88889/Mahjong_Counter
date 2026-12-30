import 'package:scoring/scoring.dart';
import 'session_stats.dart';

final _htmlTagRe = RegExp(r'<[^>]*>');

String _stripHtml(String s) => s.replaceAll(_htmlTagRe, '').trim();

String _csvEscape(Object? v) {
  final cleaned = _stripHtml(v?.toString() ?? '');
  final safe = sanitizeCsvCell(cleaned);
  if (safe.contains(',') ||
      safe.contains('"') ||
      safe.contains('\n') ||
      safe.contains('\r')) {
    return '"${safe.replaceAll('"', '""')}"';
  }
  return safe;
}

String _row(List<Object?> cells) => cells.map(_csvEscape).join(',');

String _modeExportLabel(GameMode? mode) => switch (mode) {
      GameMode.hongKong => '清章',
      GameMode.paoma => '跑馬仔',
      GameMode.poker => '德州撲克',
      null => '',
    };

String _dateExportLabel(DateTime dt) {
  final d = dt.toLocal();
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$y-$m-$day';
}

final _uuidLikeRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

String _safeExportName(String id, String? rawName, int seatIndex) {
  final trimmed = rawName?.trim() ?? '';
  if (trimmed.isNotEmpty && !_uuidLikeRe.hasMatch(trimmed)) {
    return trimmed;
  }
  return '玩家${seatIndex + 1}';
}

/// 每場牌局 CSV（自己有份、已找數）。
/// 保留原始座位次序（唔再按金額重排導致北西對調），並附帶穩定 `場次UUID`；
/// 與 [parseSessionsCsv] 完全兼容，確保 round-trip 穩定匯入。
String sessionsToCsv(String meId, Iterable<SessionRecord> records) {
  final list = [
    for (final r in records)
      if (r.nets.containsKey(meId) && r.settledAt != null) r,
  ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));

  var maxPlayers = 4;
  for (final r in list) {
    if (r.nets.length > maxPlayers) maxPlayers = r.nets.length;
  }

  final buf = StringBuffer()
    ..writeln(_row([
      '場次UUID',
      '日期',
      '牌局名稱',
      '玩法',
      '圈子',
      for (var i = 1; i <= maxPlayers; i++) ...['玩家$i', '淨額$i'],
    ]));

  for (final r in list) {
    // 嚴格保留座位原始順序（唔按淨額重排，防止東／南／西／北次序對調）
    final orderedIds = r.nets.keys.toList();
    final cells = <Object?>[
      r.id,
      _dateExportLabel(r.startedAt),
      r.title,
      _modeExportLabel(r.mode),
      r.groupName ?? '',
    ];
    for (var i = 0; i < maxPlayers; i++) {
      if (i < orderedIds.length) {
        final id = orderedIds[i];
        cells.add(_safeExportName(id, r.names[id], i));
        cells.add((r.nets[id] ?? 0).toStringAsFixed(2));
      } else {
        cells.add('');
        cells.add('');
      }
    }
    buf.writeln(_row(cells));
  }
  return buf.toString();
}

/// 單場逐鋪流水 CSV（含圈風、莊家、連莊欄位，方便稽核與封存）。
String sessionHandsToCsv(GameSession session) {
  final dealerProgress = computeDealerProgress(session);
  final participants = session.participants;
  final buf = StringBuffer()
    ..writeln(_row([
      '場次UUID',
      '鋪數',
      '圈風',
      '莊家',
      '連莊',
      '類型',
      '番數',
      for (final p in participants) p.name,
    ]));

  for (final h in session.hands) {
    final snap = dealerProgress.handSnapshots[h.index];
    final typeLabel = switch (h.type) {
      HandType.selfDraw => '自摸',
      HandType.discard => '出銃',
      HandType.draw => '流局',
      HandType.falseHu => '炸糊',
      HandType.penalty => '罰款',
      HandType.poker => '德州',
    };
    buf.writeln(_row([
      session.id,
      h.index,
      snap?.roundWindLabel ?? '',
      snap?.dealerLabel ?? '',
      snap?.streak ?? 0,
      typeLabel,
      h.faan,
      for (final p in participants) h.amountOf(p.id),
    ]));
  }
  return buf.toString();
}

/// 每月／每年統計 CSV。
String periodStatsToCsv(List<PeriodStat> periods) {
  final buf = StringBuffer()
    ..writeln(_row(['期間', '場數', '贏', '輸', '和', '勝率%', '淨額']));
  for (final p in periods) {
    buf.writeln(_row([
      p.label,
      p.games,
      p.wins,
      p.losses,
      p.evens,
      (p.winRate * 100).toStringAsFixed(1),
      p.net.toStringAsFixed(2),
    ]));
  }
  return buf.toString();
}

/// 某一個月嘅逐場報表 CSV。
String monthSessionsToCsv(
  String meId,
  Iterable<SessionRecord> records, {
  required int year,
  required int month,
}) {
  final filtered = [
    for (final r in records)
      if (r.nets.containsKey(meId) &&
          r.settledAt != null &&
          r.startedAt.toLocal().year == year &&
          r.startedAt.toLocal().month == month)
        r,
  ];
  return sessionsToCsv(meId, filtered);
}

/// 同朋友嘅輸贏 CSV（自動合併未連結嘅同名訪客，避免按場次拆出數百重複行）。
String friendBalancesToCsv(List<FriendBalance> rows) {
  // 合併以 'g:' 開頭嘅未連結訪客（按去除 HTML 後嘅小寫名稱歸一），正式帳號維持獨立。
  final merged = <FriendBalance>[];
  final guestIdxByKey = <String, int>{};
  for (final r in rows) {
    final cleanName = _stripHtml(r.name);
    final effectiveName = cleanName.isEmpty ? r.name.trim() : cleanName;
    if (r.otherId.startsWith('g:')) {
      final key = effectiveName.toLowerCase();
      final idx = guestIdxByKey[key];
      if (idx == null) {
        guestIdxByKey[key] = merged.length;
        merged.add(
          FriendBalance(otherId: r.otherId, name: effectiveName)
            ..games = r.games
            ..net = r.net
            ..myNetInShared = r.myNetInShared
            ..lastPlayed = r.lastPlayed
            ..latestSessionTitle = r.latestSessionTitle,
        );
      } else {
        final prev = merged[idx];
        final useNewer = r.lastPlayed != null &&
            (prev.lastPlayed == null || r.lastPlayed!.isAfter(prev.lastPlayed!));
        prev
          ..games += r.games
          ..net += r.net
          ..myNetInShared += r.myNetInShared;
        if (useNewer) {
          prev
            ..lastPlayed = r.lastPlayed
            ..latestSessionTitle = r.latestSessionTitle;
        }
      }
    } else {
      merged.add(
        FriendBalance(otherId: r.otherId, name: effectiveName)
          ..games = r.games
          ..net = r.net
          ..myNetInShared = r.myNetInShared
          ..lastPlayed = r.lastPlayed
          ..latestSessionTitle = r.latestSessionTitle,
      );
    }
  }
  merged.sort((a, b) => b.games.compareTo(a.games));

  final nameCounts = <String, int>{};
  for (final r in merged) {
    nameCounts[r.name] = (nameCounts[r.name] ?? 0) + 1;
  }
  final buf = StringBuffer()
    ..writeln(_row(['朋友', '場數', '淨額', '最近一場']));
  for (final r in merged) {
    final dup = (nameCounts[r.name] ?? 0) > 1;
    final title = r.latestSessionTitle;
    final displayName = dup
        ? (title != null && title.isNotEmpty
            ? '${r.name}（$title）'
            : '${r.name}（${r.otherId.length > 6 ? r.otherId.substring(0, 6) : r.otherId}）')
        : r.name;
    buf.writeln(_row([
      displayName,
      r.games,
      r.net.toStringAsFixed(2),
      r.lastPlayed == null ? '' : _dateExportLabel(r.lastPlayed!),
    ]));
  }
  return buf.toString();
}
