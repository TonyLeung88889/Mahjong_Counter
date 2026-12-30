import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scoring/scoring.dart';

import '../data/game_repository.dart';
import '../data/models.dart';
import '../net/api_client.dart';
import '../platform/pick_file.dart';
import '../roster/candidate_loader.dart';
import '../stats/csv_import.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/csv_export_sheet.dart';
import '../widgets/legal_notice.dart';
import '../widgets/ui.dart';
import 'friends_screen.dart';

/// 匯入 CSV 批量補錄牌局頁：
/// - 網頁版支援直接揀本機 `.csv` 檔上傳；所有平台均可貼上 CSV 內容或下載範本
/// - 自動識別成對欄位（玩家1,淨額1...）、合併欄（玩家淨額）或矩陣表格式（欄名即玩家名）
/// - 逐行核對人數（2–12 人）、重名同零和（總和 = $0）
/// - 匯入會建立同名本機圈子與本機牌友（唔會自動綁定雲端資料），之後可於「好友」手動將圈子遷移合併至已有圈子，並將牌友連結到對應帳號以同步紀錄
class CsvImportScreen extends StatefulWidget {
  const CsvImportScreen({
    super.key,
    required this.gameRepo,
    this.api,
  });

  final GameRepository gameRepo;
  final ApiClient? api;

  @override
  State<CsvImportScreen> createState() => _CsvImportScreenState();
}

class _CsvImportScreenState extends State<CsvImportScreen> {
  final TextEditingController _csvCtrl = TextEditingController();
  late final CandidateLoader _loader =
      CandidateLoader(widget.gameRepo, widget.api);

  List<SavedGroup> _groups = const [];
  Set<String> _existingIds = const {};
  Set<String> _existingFingerprints = const {};
  String? _defaultGroupId;
  String? _pickedFilename;
  CsvImportResult? _parsed;
  bool _loading = true;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _loadRoster();
  }

  Future<void> _loadRoster() async {
    List<SavedGroup> groups;
    try {
      final roster = await _loader
          .loadAll(checkBusy: false)
          .timeout(const Duration(seconds: 4));
      groups = roster.groups;
    } on Object {
      groups = await widget.gameRepo.allGroups();
    }
    final existingRecords = await widget.gameRepo.settledRecords();
    final existingIds = <String>{for (final r in existingRecords) r.id};
    final existingFingerprints = <String>{
      for (final r in existingRecords)
        () {
          final dt = r.startedAt.toLocal();
          final d =
              '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          final sorted = [
            for (final e in r.nets.entries)
              '${(r.names[e.key] ?? e.key).trim().toLowerCase()}:${e.value}',
          ]..sort();
          final modeName = (r.mode ?? GameMode.hongKong).name;
          return '$d|${r.title.trim().toLowerCase()}|$modeName|${sorted.join(',')}';
        }(),
    };
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _existingIds = existingIds;
      _existingFingerprints = existingFingerprints;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _csvCtrl.dispose();
    super.dispose();
  }

  void _parseCurrent() {
    final text = _csvCtrl.text;
    if (text.trim().isEmpty) {
      setState(() {
        _pickedFilename = null;
        _parsed = null;
      });
      return;
    }
    setState(() {
      _pickedFilename = null;
      _parsed = parseSessionsCsv(text);
    });
  }

  Future<void> _pickFile() async {
    if (!supportsNativeCsvPicker) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('此平台請直接貼上 CSV 內容，或於網頁版上傳 .csv 檔案')),
      );
      return;
    }
    final picked = await pickCsvTextFile();
    if (picked == null || !mounted) return;
    setState(() {
      _pickedFilename = picked.name;
      _csvCtrl.text = picked.content;
      _parsed = parseSessionsCsv(picked.content);
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('剪貼簿未有文字內容')),
      );
      return;
    }
    setState(() {
      _pickedFilename = null;
      _csvCtrl.text = text;
      _parsed = parseSessionsCsv(text);
    });
  }

  void _fillSample() {
    setState(() {
      _pickedFilename = '範本預覽.csv';
      _csvCtrl.text = csvImportTemplate;
      _parsed = parseSessionsCsv(csvImportTemplate);
    });
  }

  Future<void> _downloadTemplate() async {
    await exportCsvWithPreview(
      context,
      filename: '麻雀匯入範本.csv',
      csv: csvImportTemplate,
      toastLabel: '已下載匯入範本 CSV',
    );
  }

  String _modeLabel(GameMode m) => switch (m) {
        GameMode.hongKong => '清章',
        GameMode.paoma => '跑馬仔',
        GameMode.poker => '德州撲克',
      };

  String _dateLabel(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  Future<void> _importValidRows() async {
    final result = _parsed;
    if (_importing || result == null || result.validRows.isEmpty) return;

    setState(() => _importing = true);
    try {
      final valid = result.validRows;
      // 自己（目前登入帳號／mePlayerId）同名時直接重用自己身份，避免年度回顧與個人戰績分裂；
      // 其他玩家一律建立／重用「未連結帳號嘅同名本機牌友」，方便匯入後手動連結對應帳號。
      final existingPlayers = await widget.gameRepo.allPlayers();
      final existingLinks = await widget.gameRepo.accountLinks();
      final explicitMePlayerId = await widget.gameRepo.getKv('me_player_id');
      final myAccountId = widget.api?.me?.id;
      Player? mePlayer;
      for (final p in existingPlayers) {
        if ((explicitMePlayerId != null && p.id == explicitMePlayerId) ||
            (myAccountId != null && existingLinks[p.id] == myAccountId)) {
          mePlayer = p;
          break;
        }
      }
      if (mePlayer == null && widget.api?.me != null) {
        final mePid = await widget.gameRepo.ensureMePlayer(
          accountId: widget.api!.me!.id,
          displayName: widget.api!.me!.displayName,
        );
        mePlayer = Player(id: mePid, name: widget.api!.me!.displayName);
      }
      final meNames = <String>{
        if (mePlayer != null && mePlayer.name.trim().isNotEmpty)
          mePlayer.name.trim().toLowerCase(),
        if (widget.api?.me?.displayName.trim().isNotEmpty == true)
          widget.api!.me!.displayName.trim().toLowerCase(),
        if (widget.api?.me?.username.trim().isNotEmpty == true)
          widget.api!.me!.username.trim().toLowerCase(),
      };
      final linkedByAccountId = <String, Player>{};
      final linkedByName = <String, Player>{};
      final unlinkedByName = <String, Player>{};
      final accountByName = <String, ({String accountId, String displayName})>{};
      final nameIdentitySet = <String, Set<String>>{};
      String normKey(String raw) =>
          raw.trim().replaceFirst(RegExp(r'^@'), '').trim().toLowerCase();
      void trackNameIdentity(String key, String identity) {
        if (key.isEmpty) return;
        nameIdentitySet.putIfAbsent(key, () => <String>{}).add(identity);
      }

      for (final p in existingPlayers) {
        final k = normKey(p.name);
        final accId = existingLinks[p.id];
        trackNameIdentity(k, accId ?? 'local:${p.id}');
        if (accId != null) {
          linkedByAccountId.putIfAbsent(accId, () => p);
          if (k.isNotEmpty) linkedByName.putIfAbsent(k, () => p);
        } else {
          if (k.isNotEmpty) unlinkedByName.putIfAbsent(k, () => p);
        }
      }
      try {
        final roster = await _loader
            .loadAll(checkBusy: false)
            .timeout(const Duration(seconds: 3));
        for (final c in roster.candidates) {
          final accId = c.accountId;
          if (accId == null) continue;
          final linked = linkedByAccountId[accId];
          final nKey = normKey(c.name);
          final hKey = normKey(c.handle ?? '');
          trackNameIdentity(nKey, accId);
          trackNameIdentity(hKey, accId);
          if (linked != null) {
            if (nKey.isNotEmpty) linkedByName.putIfAbsent(nKey, () => linked);
            if (hKey.isNotEmpty) linkedByName.putIfAbsent(hKey, () => linked);
          } else {
            // 同名或同用戶名嘅好友及圈子成員（任何已知帳號）皆自動連結
            final info = (accountId: accId, displayName: c.name);
            if (nKey.isNotEmpty) accountByName.putIfAbsent(nKey, () => info);
            if (hKey.isNotEmpty) accountByName.putIfAbsent(hKey, () => info);
          }
        }
        if (widget.api?.me != null && widget.api!.hasServer) {
          final fl =
              await widget.api!.friends().timeout(const Duration(seconds: 3));
          for (final f in fl.friends) {
            final linked = linkedByAccountId[f.id];
            final dKey = normKey(f.displayName);
            final uKey = normKey(f.username);
            trackNameIdentity(dKey, f.id);
            trackNameIdentity(uKey, f.id);
            if (linked != null) {
              if (dKey.isNotEmpty) linkedByName.putIfAbsent(dKey, () => linked);
              if (uKey.isNotEmpty) linkedByName.putIfAbsent(uKey, () => linked);
            } else {
              final info = (accountId: f.id, displayName: f.displayName);
              if (dKey.isNotEmpty) accountByName.putIfAbsent(dKey, () => info);
              if (uKey.isNotEmpty) accountByName.putIfAbsent(uKey, () => info);
            }
          }
        }
      } on Object {
        // 離線或逾時時照舊用本機已連結玩家名配對
      }

      // 同名但對應多於一位唔同玩家／帳號時，唔自動靜默合併，改建獨立本機牌友留待手動連結。
      final ambiguousNames = <String>{
        for (final e in nameIdentitySet.entries)
          if (e.value.length > 1) e.key,
      };
      final csvAmbiguousLocalByName = <String, Player>{};

      // 建立現有牌局去重索引（場次 UUID + 正規內容指紋），防止重複匯入或 CSV 內重複行加倍計算。
      final existingRecords = await widget.gameRepo.settledRecords();
      final existingIds = <String>{
        for (final r in existingRecords) r.id,
      };
      final existingFingerprints = <String>{
        for (final r in existingRecords)
          () {
            final dt = r.startedAt.toLocal();
            final d =
                '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
            final sorted = [
              for (final e in r.nets.entries)
                '${(r.names[e.key] ?? e.key).trim().toLowerCase()}:${e.value}',
            ]..sort();
            final modeName = (r.mode ?? GameMode.hongKong).name;
            return '$d|${r.title.trim().toLowerCase()}|$modeName|${sorted.join(',')}';
          }(),
      };
      final seenCsvUuids = <String>{};
      final seenCsvFingerprints = <String>{};

      final touchedPlayers = <String, Player>{};
      // 先同步並去重雲端圈子（特別係作為成員加入嘅圈子），確保 B 端 CSV 同名圈子能正確匹配而唔重複建立。
      if (widget.api?.onlineAccount == true) {
        try {
          await SyncService(widget.gameRepo, widget.api!)
              .syncGroups()
              .timeout(const Duration(seconds: 3));
        } on Object {
          // 離線或逾時時改用本機現有圈子匹配
        }
      }
      await widget.gameRepo.deduplicateGroupsByName();
      final existingGroups = await widget.gameRepo.allGroups();
      final groupsByName = <String, SavedGroup>{
        for (final g in existingGroups) g.name.trim().toLowerCase(): g,
      };
      final createdGroupsByName = <String, SavedGroup>{};
      var imported = 0;
      var skippedDuplicates = 0;

      for (var i = 0; i < valid.length; i++) {
        final row = valid[i];
        final rowUuid = row.sessionUuid?.trim();
        final fp = row.dedupFingerprint;
        final isDupUuid = rowUuid != null &&
            rowUuid.isNotEmpty &&
            (existingIds.contains(rowUuid) || !seenCsvUuids.add(rowUuid));
        final isDupFp =
            existingFingerprints.contains(fp) || !seenCsvFingerprints.add(fp);
        if (isDupUuid || isDupFp) {
          skippedDuplicates += 1;
          continue;
        }

        final players = <Player>[];
        final nets = <String, int>{};

        for (final entry in row.players) {
          final key = normKey(entry.name);
          Player? player;
          if (mePlayer != null && meNames.contains(key)) {
            player = mePlayer;
          } else if (ambiguousNames.contains(key)) {
            player = csvAmbiguousLocalByName[key];
            if (player == null) {
              player = Player(id: widget.gameRepo.newId(), name: entry.name);
              await widget.gameRepo.upsertPlayer(player);
              csvAmbiguousLocalByName[key] = player;
              touchedPlayers[player.id] = player;
            }
          } else if (linkedByName.containsKey(key)) {
            // 同名或同用戶名嘅已連結牌友直接重用，避免別名分裂成新本機玩家
            player = linkedByName[key]!;
          } else if (accountByName.containsKey(key)) {
            // 同名或同用戶名嘅好友／圈子成員自動建立／重用並連結帳號，免手動合併
            final f = accountByName[key]!;
            player = linkedByAccountId[f.accountId];
            if (player == null) {
              final existingLocal = unlinkedByName.remove(key);
              player = existingLocal ??
                  Player(id: widget.gameRepo.newId(), name: f.displayName);
              await widget.gameRepo.upsertPlayer(player);
              await widget.gameRepo.linkAccount(
                player.id,
                f.accountId,
                displayName: f.displayName,
              );
              linkedByAccountId[f.accountId] = player;
            }
            linkedByName[key] = player;
          } else {
            player = unlinkedByName[key];
            if (player == null) {
              player = Player(id: widget.gameRepo.newId(), name: entry.name);
              await widget.gameRepo.upsertPlayer(player);
              unlinkedByName[key] = player;
              touchedPlayers[player.id] = player;
            }
          }
          players.add(player);
          nets[player.id] = entry.net;
        }

        String? rowGroupId = _defaultGroupId;
        final rawGroup = row.groupName?.trim();
        if (rawGroup != null && rawGroup.isNotEmpty) {
          final gKey = rawGroup.toLowerCase();
          var g = groupsByName[gKey];
          if (g == null) {
            g = await widget.gameRepo.createGroup(rawGroup);
            groupsByName[gKey] = g;
            createdGroupsByName[gKey] = g;
          }
          rowGroupId = g.id;
        }

        final rules = switch (row.mode) {
          GameMode.hongKong => RuleSet.hongKongFull,
          GameMode.paoma => RuleSet.paomaDefault,
          GameMode.poker => RuleSet.pokerDefault,
        };
        // 同日多場按 CSV 順序遞增秒數，確保主頁排序穩定。
        final sessionDate = row.date.add(Duration(seconds: i));
        await widget.gameRepo.createDirectSettledSession(
          title: row.title,
          players: players,
          nets: nets,
          mode: row.mode,
          date: sessionDate,
          groupId: rowGroupId,
          rulesOverride: rules,
        );
        imported += 1;
      }

      if (!mounted) return;
      SyncScope.read(context)?.kick().ignore();
      final skipped = result.invalidRows.length;
      final skipNotes = <String>[
        if (skippedDuplicates > 0) '已略過 $skippedDuplicates 筆重複牌局',
        if (skipped > 0) '已略過 $skipped 筆有誤資料',
      ];
      final api = widget.api;
      if (api != null &&
          api.me != null &&
          (touchedPlayers.isNotEmpty || createdGroupsByName.isNotEmpty)) {
        final playerNames = touchedPlayers.values.map((p) => p.name).join('、');
        final groupNames =
            createdGroupsByName.values.map((g) => g.name).join('、');
        final details = [
          if (createdGroupsByName.isNotEmpty) '已建立本機圈子：$groupNames',
          if (touchedPlayers.isNotEmpty) '已建立本機牌友：$playerNames',
        ].join('\n');
        final goLink = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('已匯入 $imported 場牌局'),
            content: Text(
              '$details\n\n'
              '你可以而家或之後喺「好友」頁：\n'
              '• 揀本機圈子 →「連結圈子」，將紀錄遷移合併到已有圈子並刪除匯入圈子\n'
              '• 喺「未連結帳號嘅本機牌友」將玩家手動連結到對應帳號，紀錄會自動同步俾對方'
              '${skipNotes.isNotEmpty ? '\n\n（${skipNotes.join('；')}）' : ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('稍後再連'),
              ),
              FilledButton(
                key: const Key('csv-goto-link-accounts'),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('立即前往連結'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        final nav = Navigator.of(context);
        if (goLink == true) {
          nav.pushReplacement(
            MaterialPageRoute(
              builder: (_) => FriendsScreen(
                api: api,
                repo: widget.gameRepo,
              ),
            ),
          );
        } else {
          nav.pop(true);
        }
        return;
      }

      final msg = skipNotes.isNotEmpty
          ? '已匯入 $imported 場牌局（${skipNotes.join('；')}）'
          : '已匯入 $imported 場牌局並建立本機圈子與牌友';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('匯入失敗：$e')),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: AppColors.paper,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final result = _parsed;
    final validCount = result?.validRows.length ?? 0;
    final invalidCount = result?.invalidRows.length ?? 0;
    final dupRowNumbers = <int>{};
    if (result != null) {
      final seenUuids = <String>{};
      final seenFps = <String>{};
      for (final row in result.validRows) {
        final rowUuid = row.sessionUuid?.trim();
        final fp = row.dedupFingerprint;
        final isDupUuid = rowUuid != null &&
            rowUuid.isNotEmpty &&
            (_existingIds.contains(rowUuid) || !seenUuids.add(rowUuid));
        final isDupFp = _existingFingerprints.contains(fp) || !seenFps.add(fp);
        if (isDupUuid || isDupFp) {
          dupRowNumbers.add(row.rowNumber);
        }
      }
    }
    final dupCount = dupRowNumbers.length;
    final newValidCount = validCount - dupCount;

    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(
        title: const Text('匯入 CSV 牌局'),
        actions: [
          TextButton.icon(
            key: const Key('csv-download-template'),
            onPressed: _downloadTemplate,
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('範本'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const LegalNoticeBanner(compact: true),
          const SizedBox(height: 10),
          PaperCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '支援格式',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                const Text(
                  '• 成對欄位：日期,牌局名稱,玩法,圈子,玩家1,淨額1,玩家2,淨額2,…（支援 2–12 人）\n'
                  '• 矩陣表：日期,牌局名稱,玩法,Tony,阿明,阿強,阿珍（欄名即玩家名）\n'
                  '• 玩法可填：清章／跑馬仔／德州撲克（留空預設清章）；每場淨額總和必須為 \$0',
                  style: TextStyle(fontSize: 12.5, height: 1.45),
                ),
                const SizedBox(height: 6),
                const Text(
                  '匯入會建立同名本機圈子與本機牌友（留空儲存格代表當日冇參加）；之後可於「好友」將圈子連結合併至已有圈子並將玩家連結到對應帳號以同步紀錄。',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.felt,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (supportsNativeCsvPicker)
                      FilledButton.icon(
                        key: const Key('csv-pick-file'),
                        onPressed: _importing ? null : _pickFile,
                        icon: const Icon(Icons.upload_file, size: 18),
                        label: const Text('上傳 CSV 檔案'),
                      ),
                    OutlinedButton.icon(
                      key: const Key('csv-paste-clipboard'),
                      onPressed: _importing ? null : _pasteFromClipboard,
                      icon: const Icon(Icons.content_paste, size: 18),
                      label: const Text('貼上剪貼簿'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('csv-fill-sample'),
                      onPressed: _importing ? null : _fillSample,
                      icon: const Icon(Icons.table_chart_outlined, size: 18),
                      label: const Text('填入範例'),
                    ),
                  ],
                ),
                if (_pickedFilename != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '已載入：$_pickedFilename',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.felt,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_groups.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: const Key('csv-default-group'),
              isExpanded: true,
              initialValue: _defaultGroupId,
              decoration: const InputDecoration(
                labelText: '預設圈子（當 CSV 未填圈子時套用，可選）',
                isDense: true,
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('唔入群')),
                for (final g in _groups)
                  DropdownMenuItem(value: g.id, child: Text(g.name)),
              ],
              onChanged: _importing
                  ? null
                  : (v) => setState(() => _defaultGroupId = v),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('csv-input-text'),
            controller: _csvCtrl,
            minLines: 5,
            maxLines: 10,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            decoration: InputDecoration(
              labelText: 'CSV 內容（可直接貼上或編輯）',
              hintText: '日期,牌局名稱,玩法,圈子,玩家1,淨額1,玩家2,淨額2,...',
              alignLabelWithHint: true,
              suffixIcon: _csvCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除',
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _csvCtrl.clear();
                        setState(() {
                          _pickedFilename = null;
                          _parsed = null;
                        });
                      },
                    ),
            ),
            onChanged: (_) => _parseCurrent(),
          ),
          if (result != null) ...[
            const SizedBox(height: 14),
            if (result.fatalError != null)
              Container(
                key: const Key('csv-fatal-error'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0x1AB42318),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFB42318)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      color: Color(0xFFB42318),
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        result.fatalError!,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFB42318),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              Container(
                key: const Key('csv-summary-banner'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: validCount > 0
                      ? const Color(0x1A1B7A4A)
                      : const Color(0x1AB42318),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: validCount > 0
                        ? const Color(0xFF1B7A4A)
                        : const Color(0xFFB42318),
                  ),
                ),
                child: Text(
                  () {
                    final parts = <String>[
                      '解析完成：共 ${result.rows.length} 場',
                      '可新增 $newValidCount 場',
                      if (dupCount > 0) '$dupCount 場重複（匯入時自動略過）',
                      if (invalidCount > 0) '$invalidCount 場有錯誤（匯入時會略過）',
                    ];
                    if (dupCount == 0 && invalidCount == 0) {
                      return '解析完成：共 $validCount 場全部通過驗證 ✓';
                    }
                    return parts.join(' · ');
                  }(),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: newValidCount > 0
                        ? const Color(0xFF1B7A4A)
                        : (dupCount > 0
                            ? const Color(0xFF9A6700)
                            : const Color(0xFFB42318)),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              for (final row in result.rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: PaperCard(
                    key: ValueKey('csv-preview-row-${row.rowNumber}'),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              row.isValid
                                  ? Icons.check_circle_outline
                                  : Icons.error_outline,
                              size: 18,
                              color: row.isValid
                                  ? const Color(0xFF1B7A4A)
                                  : const Color(0xFFB42318),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '#${row.rowNumber}  ${row.title}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            if (dupRowNumbers.contains(row.rowNumber)) ...[
                              Container(
                                key: ValueKey('csv-dup-badge-${row.rowNumber}'),
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0x1FD97706),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFF9A6700),
                                  ),
                                ),
                                child: const Text(
                                  '重複（將略過）',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF9A6700),
                                  ),
                                ),
                              ),
                            ],
                            GoldChip(label: _modeLabel(row.mode)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            _dateLabel(row.date),
                            '${row.players.length} 人',
                            if (row.groupName != null) '圈子：${row.groupName}',
                          ].join(' · '),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0x991C140E),
                          ),
                        ),
                        if (row.players.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final p in row.players)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.net > 0
                                        ? const Color(0x1A1B7A4A)
                                        : (p.net < 0
                                            ? const Color(0x1AB42318)
                                            : const Color(0x141C140E)),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${p.name} ${p.net > 0 ? '+\$${p.net}' : (p.net < 0 ? '-\$${p.net.abs()}' : '\$0')}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: p.net > 0
                                          ? const Color(0xFF1B7A4A)
                                          : (p.net < 0
                                              ? const Color(0xFFB42318)
                                              : AppColors.ink),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (!row.isValid) ...[
                          const SizedBox(height: 6),
                          for (final err in row.errors)
                            Text(
                              '• $err',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFB42318),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('csv-import-submit'),
            onPressed: (_importing || validCount == 0) ? null : _importValidRows,
            icon: const Icon(Icons.check),
            label: Text(
              _importing
                  ? '匯入中…'
                  : (newValidCount > 0
                      ? (dupCount > 0
                          ? '確認匯入 $newValidCount 場新牌局（略過 $dupCount 筆重複）'
                          : '確認匯入 $newValidCount 場牌局')
                      : (dupCount > 0
                          ? '全部 $dupCount 場皆已存在（無新牌局可匯入）'
                          : '請先上傳或貼上有效 CSV')),
            ),
          ),
        ],
      ),
    );
  }
}
