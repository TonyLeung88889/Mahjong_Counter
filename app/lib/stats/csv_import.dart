import 'package:scoring/scoring.dart';

/// 匯入範本 CSV（支援單場 2–12 人，清章／跑馬仔／德州撲克）。
const String csvImportTemplate =
    '日期,牌局名稱,玩法,圈子,玩家1,淨額1,玩家2,淨額2,玩家3,淨額3,玩家4,淨額4\n'
    '2026-12-20,週末清章,清章,,Tony,300,阿明,-100,阿強,-150,阿珍,-50\n'
    '2026-12-21,跑馬仔5人局,跑馬仔,,Tony,200,阿明,100,阿強,-100,阿珍,-100,阿偉,-100\n';

/// 單筆解析出嚟嘅牌局資料。
class CsvImportRow {
  const CsvImportRow({
    required this.rowNumber,
    required this.date,
    required this.title,
    required this.mode,
    this.groupName,
    this.sessionUuid,
    required this.players,
    this.errors = const [],
  });

  /// 1-based CSV 行號（不含標題列）。
  final int rowNumber;
  final DateTime date;
  final String title;
  final GameMode mode;
  final String? groupName;
  final String? sessionUuid;
  final List<({String name, int net})> players;
  final List<String> errors;

  bool get isValid => errors.isEmpty;

  int get sumNet => players.fold<int>(0, (acc, p) => acc + p.net);

  /// 標準去重指紋：日期 + 局名 + 玩法 + 排序後玩家淨額，防止重複匯入令圈子統計翻倍。
  String get dedupFingerprint {
    final d =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final pairs = [
      for (final p in players) '${p.name.trim().toLowerCase()}:${p.net}',
    ]..sort();
    return '$d|${title.trim().toLowerCase()}|${mode.name}|${pairs.join(',')}';
  }
}

class CsvImportResult {
  const CsvImportResult({
    this.rows = const [],
    this.fatalError,
  });

  final List<CsvImportRow> rows;
  final String? fatalError;

  List<CsvImportRow> get validRows => [
        for (final r in rows)
          if (r.isValid) r,
      ];

  List<CsvImportRow> get invalidRows => [
        for (final r in rows)
          if (!r.isValid) r,
      ];
}

/// 解析 CSV 為可匯入嘅已結算牌局清單。
///
/// 自動支援三種常見格式：
/// 1. 成對欄位：`日期,牌局名稱,玩法,圈子,玩家1,淨額1,玩家2,淨額2,...`（最多 12 人）
/// 2. 合併欄位：`日期,牌局名稱,玩法,圈子,玩家淨額`（例如 `Tony:300;阿明:-100;阿強:-150;阿珍:-50`）
/// 3. 矩陣表格式：`日期,牌局名稱,玩法,Tony,阿明,阿強,阿珍`（欄名即玩家名，儲存格係淨額）
CsvImportResult parseSessionsCsv(String raw, {DateTime? now}) {
  final cleaned = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
  final table = _parseCsvTable(cleaned)
      .where((row) => row.any((cell) => cell.trim().isNotEmpty))
      .toList();
  if (table.isEmpty) {
    return const CsvImportResult(fatalError: 'CSV 內容係空白');
  }
  if (table.length < 2) {
    return const CsvImportResult(fatalError: 'CSV 至少要有標題列同 1 列牌局資料');
  }

  final headers = [for (final h in table.first) h.trim()];
  final lowerHeaders = [for (final h in headers) h.toLowerCase()];

  int? dateCol;
  int? titleCol;
  int? modeCol;
  int? groupCol;
  int? uuidCol;
  int? packedPlayersCol;

  // 成對欄位索引：index -> (nameCol, netCol)
  final playerNameCols = <int, int>{};
  final playerNetCols = <int, int>{};
  final reservedCols = <int>{};

  for (var i = 0; i < headers.length; i++) {
    final h = headers[i];
    final l = lowerHeaders[i];
    if (dateCol == null && _isDateHeader(l)) {
      dateCol = i;
      reservedCols.add(i);
      continue;
    }
    if (titleCol == null && _isTitleHeader(l)) {
      titleCol = i;
      reservedCols.add(i);
      continue;
    }
    if (modeCol == null && _isModeHeader(l)) {
      modeCol = i;
      reservedCols.add(i);
      continue;
    }
    if (groupCol == null && _isGroupHeader(l)) {
      groupCol = i;
      reservedCols.add(i);
      continue;
    }
    if (uuidCol == null && _isUuidHeader(l)) {
      uuidCol = i;
      reservedCols.add(i);
      continue;
    }
    if (packedPlayersCol == null && _isPackedPlayersHeader(l)) {
      packedPlayersCol = i;
      reservedCols.add(i);
      continue;
    }
    if (_isIgnoredHeader(l)) {
      reservedCols.add(i);
      continue;
    }
    final pairMatch = _matchPlayerPairHeader(h);
    if (pairMatch != null) {
      if (pairMatch.isNet) {
        playerNetCols[pairMatch.index] = i;
      } else {
        playerNameCols[pairMatch.index] = i;
      }
      reservedCols.add(i);
    }
  }

  final hasPairedCols = playerNameCols.isNotEmpty && playerNetCols.isNotEmpty;
  final matrixPlayerCols = <int>[
    for (var i = 0; i < headers.length; i++)
      if (!reservedCols.contains(i) && headers[i].isNotEmpty) i,
  ];

  if (!hasPairedCols && packedPlayersCol == null && matrixPlayerCols.length < 2) {
    return const CsvImportResult(
      fatalError:
          '認唔到玩家同淨額欄位。請用範本格式（玩家1,淨額1,玩家2,淨額2...）、合併欄（玩家淨額），或以玩家名做欄名。',
    );
  }

  final fallbackNow = now ?? DateTime.now();
  final out = <CsvImportRow>[];

  for (var r = 1; r < table.length; r++) {
    final row = table[r];
    String cell(int? idx) =>
        (idx == null || idx < 0 || idx >= row.length) ? '' : row[idx].trim();

    final errors = <String>[];

    // 1. 日期
    final rawDate = cell(dateCol);
    DateTime parsedDate;
    if (rawDate.isEmpty) {
      parsedDate = DateTime(
        fallbackNow.year,
        fallbackNow.month,
        fallbackNow.day,
        12,
        0,
      );
    } else {
      final dt = _parseDate(rawDate);
      if (dt == null) {
        errors.add('日期格式無效（$rawDate），請用 YYYY-MM-DD');
        parsedDate = DateTime(
          fallbackNow.year,
          fallbackNow.month,
          fallbackNow.day,
          12,
          0,
        );
      } else {
        parsedDate = dt;
      }
    }

    // 2. 玩法
    final rawMode = cell(modeCol);
    GameMode mode = GameMode.hongKong;
    if (rawMode.isNotEmpty) {
      final parsedMode = _parseMode(rawMode);
      if (parsedMode == null) {
        errors.add('唔認識嘅玩法「$rawMode」（支援：清章／跑馬仔／德州撲克）');
      } else {
        mode = parsedMode;
      }
    }

    // 3. 圈子
    final rawGroup = sanitizeSingleLine(cell(groupCol), maxLength: 40);
    final groupName = rawGroup.isEmpty ? null : rawGroup;

    // 4. 牌局名
    final rawTitle = sanitizeSingleLine(cell(titleCol), maxLength: 80);
    final dateStr =
        '${parsedDate.year}-${parsedDate.month.toString().padLeft(2, '0')}-${parsedDate.day.toString().padLeft(2, '0')}';
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : '$dateStr ${_modeShortLabel(mode)}（CSV匯入）';

    // 5. 玩家同淨額
    final players = <({String name, int net})>[];
    if (hasPairedCols) {
      final indices = {...playerNameCols.keys, ...playerNetCols.keys}.toList()
        ..sort();
      // 同時容許資料列比標題列多出額外成對（玩家N,淨額N）欄位（例如範本只寫到 4 人但該列填咗 5 人）
      final lastHeaderCol = headers.length;
      for (final idx in indices) {
        final name = sanitizePlayerName(cell(playerNameCols[idx]));
        final netRaw = cell(playerNetCols[idx]);
        if (name.isEmpty && _isAbsentCell(netRaw)) continue;
        if (name.isNotEmpty && _isAbsentCell(netRaw)) continue;
        if (name.isEmpty) {
          errors.add('玩家$idx 名稱空白');
          continue;
        }
        final net = _parseIntNet(netRaw);
        if (net == null) {
          errors.add('$name 嘅淨額「$netRaw」必須係整數');
          continue;
        }
        players.add((name: name, net: net));
      }
      if (row.length > lastHeaderCol) {
        for (var col = lastHeaderCol; col < row.length; col += 2) {
          final name = sanitizePlayerName(cell(col));
          final netRaw = cell(col + 1);
          if (name.isEmpty && _isAbsentCell(netRaw)) continue;
          if (name.isNotEmpty && _isAbsentCell(netRaw)) continue;
          if (name.isEmpty) {
            errors.add('第 ${col + 1} 欄玩家名稱空白');
            continue;
          }
          final net = _parseIntNet(netRaw);
          if (net == null) {
            errors.add('$name 嘅淨額「$netRaw」必須係整數');
            continue;
          }
          players.add((name: name, net: net));
        }
      }
    } else if (packedPlayersCol != null) {
      final rawPacked = cell(packedPlayersCol);
      if (rawPacked.isEmpty) {
        errors.add('玩家淨額欄位空白');
      } else {
        final parts = rawPacked
            .split(RegExp(r'[;|、\n]+'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty);
        for (final part in parts) {
          final kv = part.split(RegExp(r'[:：=]'));
          if (kv.length != 2) {
            errors.add('格式唔啱「$part」（請用 玩家名:淨額）');
            continue;
          }
          final name = sanitizePlayerName(kv[0]);
          final net = _parseIntNet(kv[1].trim());
          if (name.isEmpty) {
            errors.add('玩家名稱空白（$part）');
            continue;
          }
          if (net == null) {
            errors.add('$name 嘅淨額「${kv[1].trim()}」必須係整數');
            continue;
          }
          players.add((name: name, net: net));
        }
      }
    } else {
      for (final col in matrixPlayerCols) {
        final rawNet = cell(col);
        // 空白（或 - / N/A）代表該玩家當日冇參加該局；填 0 先代表有參加且打和。
        if (_isAbsentCell(rawNet)) continue;
        final name = sanitizePlayerName(headers[col]);
        if (name.isEmpty) continue;
        final net = _parseIntNet(rawNet);
        if (net == null) {
          errors.add('$name 嘅淨額「$rawNet」必須係整數');
          continue;
        }
        players.add((name: name, net: net));
      }
    }

    // 6. 核對人數、重名、零和
    if (players.length < 2) {
      errors.add('至少要有 2 位玩家（目前 ${players.length} 人）');
    } else if (players.length > 12) {
      errors.add('每場最多 12 位玩家（目前 ${players.length} 人）');
    }

    final seenNames = <String>{};
    for (final p in players) {
      final key = p.name.toLowerCase();
      if (!seenNames.add(key)) {
        errors.add('重複玩家：${p.name}');
      }
    }

    if (players.length >= 2) {
      final sum = players.fold<int>(0, (acc, p) => acc + p.net);
      if (sum != 0) {
        errors.add('各人淨額總和為 ${sum > 0 ? '+$sum' : '$sum'}（必須為 \$0）');
      } else if (!players.any((p) => p.net != 0)) {
        errors.add('各人淨額全部係 \$0');
      }
    }

    final rawUuid = sanitizeSingleLine(cell(uuidCol), maxLength: 64);
    out.add(CsvImportRow(
      rowNumber: r,
      date: parsedDate,
      title: title,
      mode: mode,
      groupName: groupName,
      sessionUuid: rawUuid.isEmpty ? null : rawUuid,
      players: players,
      errors: errors,
    ));
  }

  return CsvImportResult(rows: out);
}

bool _isUuidHeader(String l) =>
    l == '場次uuid' ||
    l == 'uuid' ||
    l == 'session_uuid' ||
    l == 'session_id' ||
    l == 'sessionid';

bool _isDateHeader(String l) =>
    l == '日期' || l == 'date' || l == '開始' || l == '開始日期' || l == 'played_at';

bool _isTitleHeader(String l) =>
    l == '牌局名稱' ||
    l == '名稱' ||
    l == '局名' ||
    l == '標題' ||
    l == 'title' ||
    l == 'name' ||
    l == 'session';

bool _isModeHeader(String l) =>
    l == '玩法' || l == '模式' || l == '類型' || l == 'mode' || l == 'game';

bool _isGroupHeader(String l) =>
    l == '圈子' || l == '群組' || l == 'group' || l == 'groupname' || l == 'group_name';

bool _isPackedPlayersHeader(String l) =>
    l == '玩家淨額' || l == '玩家結果' || l == '結果' || l == 'players' || l == 'results';

/// 非玩家統計／附註欄（例如 UUID、圈風、莊家、連莊、Jackpot、備註等），絕唔可以當成矩陣玩家或圈子成員匯入。
bool _isIgnoredHeader(String l) =>
    l == '場次uuid' ||
    l == 'uuid' ||
    l == 'session_uuid' ||
    l == 'session_id' ||
    l == 'sessionid' ||
    l == 'id' ||
    l == '圈風' ||
    l == '莊家' ||
    l == '連莊' ||
    l == '鋪數' ||
    l == 'round_wind' ||
    l == 'dealer' ||
    l == 'dealer_streak' ||
    l == 'jackpot' ||
    l == 'jp' ||
    l == '獎池' ||
    l == '彩池' ||
    l == '水錢' ||
    l == '抽水' ||
    l == 'rake' ||
    l == '備註' ||
    l == 'note' ||
    l == 'notes' ||
    l == 'remark' ||
    l == 'remarks' ||
    l == '合計' ||
    l == '總計' ||
    l == '總和' ||
    l == 'total' ||
    l == 'sum' ||
    l == '我的淨額' ||
    l == '找數時間' ||
    l == 'settled_at' ||
    l == 'settledat' ||
    l == 'status' ||
    l == '狀態';

({int index, bool isNet})? _matchPlayerPairHeader(String header) {
  final h = header.trim().toLowerCase();
  final nameRe = RegExp(r'^(?:玩家|player|p)[_\s-]?(\d+)$');
  final netRe = RegExp(r'^(?:淨額|盈虧|分數|金額|net|score|amount)[_\s-]?(\d+)$');
  final m1 = nameRe.firstMatch(h);
  if (m1 != null) {
    final idx = int.tryParse(m1.group(1)!);
    if (idx != null) return (index: idx, isNet: false);
  }
  final m2 = netRe.firstMatch(h);
  if (m2 != null) {
    final idx = int.tryParse(m2.group(1)!);
    if (idx != null) return (index: idx, isNet: true);
  }
  return null;
}

DateTime? _parseDate(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  // 純日期或 UTC 午夜時間戳一律固定為當地中午 12:00，避免 UTC／UTC+8 換算令日期漂移一日。
  final dateOrUtcMidnight = RegExp(
    r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[T\s]00:00(?::00(?:\.\d+)?)?(?:Z|[+-]00:?00)?)?$',
    caseSensitive: false,
  ).firstMatch(s);
  if (dateOrUtcMidnight != null) {
    final y = int.tryParse(dateOrUtcMidnight.group(1)!);
    final mo = int.tryParse(dateOrUtcMidnight.group(2)!);
    final d = int.tryParse(dateOrUtcMidnight.group(3)!);
    if (y != null &&
        mo != null &&
        d != null &&
        mo >= 1 &&
        mo <= 12 &&
        d >= 1 &&
        d <= 31) {
      final dt = DateTime(y, mo, d, 12, 0);
      if (dt.year == y && dt.month == mo && dt.day == d) return dt;
    }
  }
  final iso = DateTime.tryParse(s);
  if (iso != null) {
    if (s.contains('T') || s.contains(':')) return iso.toLocal();
    return DateTime(iso.year, iso.month, iso.day, 12, 0);
  }
  final m = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(s);
  if (m != null) {
    final y = int.tryParse(m.group(1)!);
    final mo = int.tryParse(m.group(2)!);
    final d = int.tryParse(m.group(3)!);
    if (y != null &&
        mo != null &&
        d != null &&
        mo >= 1 &&
        mo <= 12 &&
        d >= 1 &&
        d <= 31) {
      final dt = DateTime(y, mo, d, 12, 0);
      if (dt.year == y && dt.month == mo && dt.day == d) return dt;
    }
  }
  return null;
}

GameMode? _parseMode(String raw) {
  final s = raw.trim().toLowerCase();
  if (s == 'hongkong' ||
      s == 'hk' ||
      s == '清章' ||
      s == '香港麻雀' ||
      s == '香港麻雀（清章）' ||
      s == '麻雀') {
    return GameMode.hongKong;
  }
  if (s == 'paoma' || s == '跑馬仔' || s == '跑馬') {
    return GameMode.paoma;
  }
  if (s == 'poker' || s == '德州' || s == '德州撲克' || s == 'texas') {
    return GameMode.poker;
  }
  return null;
}

String _modeShortLabel(GameMode m) => switch (m) {
      GameMode.hongKong => '清章',
      GameMode.paoma => '跑馬仔',
      GameMode.poker => '德州撲克',
    };

bool _isAbsentCell(String raw) {
  final s = raw.trim().toLowerCase();
  return s.isEmpty ||
      s == '-' ||
      s == '—' ||
      s == '–' ||
      s == 'n/a' ||
      s == 'na' ||
      s == '無' ||
      s == '缺席';
}

int? _parseIntNet(String raw) {
  var clean = raw
      .trim()
      .replaceAll(',', '')
      .replaceAll('\$', '')
      .replaceAll('HKD', '')
      .replaceAll('hkd', '')
      .replaceAll(' ', '');
  if (clean.isEmpty) return null;
  if (clean.startsWith('+')) clean = clean.substring(1);
  final asInt = int.tryParse(clean);
  if (asInt != null) return asInt;
  final asDouble = double.tryParse(clean);
  if (asDouble != null && (asDouble - asDouble.roundToDouble()).abs() < 1e-9) {
    return asDouble.round();
  }
  return null;
}

/// RFC 4180 CSV 解析（支援雙引號包住逗號、換行及 `""` 轉義）。
List<List<String>> _parseCsvTable(String input) {
  final rows = <List<String>>[];
  var currentRow = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  var i = 0;
  final n = input.length;

  while (i < n) {
    final ch = input[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < n && input[i + 1] == '"') {
          cell.write('"');
          i += 2;
        } else {
          inQuotes = false;
          i++;
        }
      } else {
        cell.write(ch);
        i++;
      }
    } else {
      if (ch == '"' && cell.isEmpty) {
        inQuotes = true;
        i++;
      } else if (ch == ',') {
        currentRow.add(cell.toString());
        cell.clear();
        i++;
      } else if (ch == '\r') {
        currentRow.add(cell.toString());
        cell.clear();
        rows.add(currentRow);
        currentRow = <String>[];
        if (i + 1 < n && input[i + 1] == '\n') {
          i += 2;
        } else {
          i++;
        }
      } else if (ch == '\n') {
        currentRow.add(cell.toString());
        cell.clear();
        rows.add(currentRow);
        currentRow = <String>[];
        i++;
      } else {
        cell.write(ch);
        i++;
      }
    }
  }
  if (cell.isNotEmpty || currentRow.isNotEmpty) {
    currentRow.add(cell.toString());
    rows.add(currentRow);
  }
  return rows;
}
