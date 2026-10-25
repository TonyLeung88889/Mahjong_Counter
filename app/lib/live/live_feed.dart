import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:scoring/scoring.dart';

import '../net/api_client.dart';
import '../state/game_controller.dart';

/// 主頁「進行中牌局」清單幾耐刷新一次。
const liveListPollInterval = Duration(seconds: 15);

/// 參與者睇緊一場牌局時幾耐拉一次。
const liveGamePollInterval = Duration(seconds: 10);

/// 第二個人記緊、我有份嘅一場牌局（清單用）。
class LiveGameSummary {
  const LiveGameSummary({
    required this.id,
    required this.title,
    required this.ownerName,
    required this.nets,
    this.ownerId,
  });

  factory LiveGameSummary.fromJson(Map<String, dynamic> j) => LiveGameSummary(
        id: j['id'] as String,
        title: j['title'] as String? ?? '牌局',
        ownerName: j['ownerName'] as String? ?? '',
        ownerId: j['ownerId'] as String?,
        nets: [
          for (final p in (j['players'] as List? ?? const [])
              .cast<Map<String, dynamic>>())
            (p['name'] as String? ?? '玩家', (p['net'] as num? ?? 0).toInt()),
        ],
      );

  final String id;

  /// 枱主帳號（轉讓之後會變）。
  final String? ownerId;
  final String title;
  final String ownerName;
  final List<(String, int)> nets;
}

/// 主頁進行中牌局：[setActive] true 先拉（登入 + Premium + 伺服器連到）。
/// 唔得就清空，畫面整個收埋。
class LiveGamesFeed extends ChangeNotifier {
  LiveGamesFeed(
    this.api, {
    this.interval = liveListPollInterval,
    this.localIds,
  });

  final ApiClient api;
  final Duration interval;

  /// 本機已經有嘅牌局（我記緊嗰啲）：唔使再喺清單出。
  final Future<Set<String>> Function()? localIds;
  List<LiveGameSummary> items = const [];
  Timer? _timer;
  bool _active = false;
  bool _disposed = false;

  bool get active => _active;

  void setActive(bool on) {
    if (on == _active) return;
    _active = on;
    _timer?.cancel();
    _timer = null;
    if (on) {
      refresh();
      _timer = Timer.periodic(interval, (_) => refresh());
    } else if (items.isNotEmpty) {
      items = const [];
      _notify();
    }
  }

  Future<void> refresh() async {
    if (!_active) return;
    try {
      final list = await api.liveSessions();
      final local = await localIds?.call() ?? const <String>{};
      if (!_active) return;
      final me = api.me?.id;
      items = [
        for (final s in list)
          if (!local.contains(s['id']) &&
              // 自己做枱主但本機冇（例如啱啱轉咗俾我）先列；有就喺本機開
              (s['ownerId'] == null || s['ownerId'] != me || localIds != null))
            LiveGameSummary.fromJson(s),
      ];
    } on ApiException catch (e) {
      // 未訂閱／過期：收埋；斷線：保留上次（同步器會轉本機再收埋）
      if (!e.isOffline) items = const [];
    } catch (_) {
      // 格式唔啱：唔郁
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// 參與者唯讀睇一場牌局：輪詢 `GET /sessions/<id>`，找數之後停。
class LiveGameFeed extends ChangeNotifier {
  LiveGameFeed(
    this.api,
    this.sessionId, {
    this.interval = liveGamePollInterval,
  });

  final ApiClient api;
  final String sessionId;
  final Duration interval;

  /// 最新一份（唯讀）；未拉到或者主持部機太舊冇逐鋪資料就係 null。
  GameController? game;
  String ownerName = '';

  /// 枱主帳號（轉讓之後會變；係我就由我接手記分）。
  String? ownerId;

  /// 我係咪枱主（例如啱啱轉咗俾我）。
  bool get iAmHost => ownerId != null && ownerId == api.me?.id;
  String title = '';
  List<(String, int)> nets = const [];

  /// 最新一份逐鋪資料（原始 JSON）同玩家連結：接手做枱主時匯入本機用。
  Map<String, dynamic>? rawGame;
  List<Map<String, dynamic>> rawPlayers = const [];

  /// 已找數（或者唔再直播）：唔再輪詢。
  bool finished = false;

  /// 冇權睇／已刪除。
  bool gone = false;

  /// 上次拉唔到（斷線）：照顯示上次資料。
  bool stale = false;
  bool loading = true;

  Timer? _timer;
  int? _version;
  bool _disposed = false;

  void start() {
    refresh();
    _timer ??= Timer.periodic(interval, (_) => refresh());
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refresh() async {
    try {
      final j = await api.session(sessionId);
      stale = false;
      apply(j);
    } on ApiException catch (e) {
      if (e.isOffline) {
        stale = true;
      } else {
        gone = true;
        _stop();
      }
    } catch (_) {
      stale = true; // 回應格式唔啱：當拉唔到，下次再試
    }
    loading = false;
    _notify();
  }

  /// 套用伺服器回應（有改先換 [game]）。
  @visibleForTesting
  void apply(Map<String, dynamic> j) {
    final summary = LiveGameSummary.fromJson(j);
    title = summary.title;
    ownerName = summary.ownerName;
    ownerId = summary.ownerId;
    nets = summary.nets;
    final version = (j['updatedAt'] as num?)?.toInt();
    final raw = j['game'];
    if (raw is Map && (version == null || version != _version)) {
      try {
        game = GameController.readOnly(
          decodeSession(raw.cast<String, dynamic>()),
          hostName: summary.ownerName,
        );
        rawGame = raw.cast<String, dynamic>();
        rawPlayers = [
          for (final p in (j['players'] as List? ?? const []))
            if (p is Map) p.cast<String, dynamic>(),
        ];
        _version = version;
      } on FormatException {
        // 保留上一份
      }
    }
    final settled = game?.session.isSettled ?? false;
    if (j['live'] != true || settled) {
      finished = true;
      _stop();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    super.dispose();
  }
}
