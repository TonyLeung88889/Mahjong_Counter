import 'package:scoring/scoring.dart';
import 'session_stats.dart';

String _csvEscape(Object? v) => sanitizeCsvCell(v?.toString() ?? '');

String _row(List<Object?> cells) => cells.map(_csvEscape).join(',');

/// 每場牌局 CSV（自己有份、已找數）。
String sessionsToCsv(String meId, Iterable<SessionRecord> records) {
  final buf = StringBuffer()
    ..writeln(_row([
      '開始',
      '名稱',
      '圈子',
      '玩法',
      '我的淨額',
      '結果',
      '找數時間',
    ]));
  final list = [
    for (final r in records)
      if (r.nets.containsKey(meId) && r.settledAt != null) r,
  ]..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  for (final r in list) {
    final net = r.nets[meId] ?? 0;
    final result = net > 0
        ? '贏'
        : net < 0
            ? '輸'
            : '和';
    buf.writeln(_row([
      r.startedAt.toLocal().toIso8601String(),
      r.title,
      r.groupName ?? '',
      r.mode?.name ?? '',
      net,
      result,
      r.settledAt?.toLocal().toIso8601String() ?? '',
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
      p.net,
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

/// 同朋友嘅輸贏 CSV。
String friendBalancesToCsv(List<FriendBalance> rows) {
  final nameCounts = <String, int>{};
  for (final r in rows) {
    nameCounts[r.name] = (nameCounts[r.name] ?? 0) + 1;
  }
  final buf = StringBuffer()
    ..writeln(_row(['朋友', '場數', '淨額', '最近一場']));
  for (final r in rows) {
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
      r.lastPlayed?.toLocal().toIso8601String() ?? '',
    ]));
  }
  return buf.toString();
}
