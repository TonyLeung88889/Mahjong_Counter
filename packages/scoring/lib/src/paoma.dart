import 'models.dart';

/// 計分玩法。
enum GameMode {
  /// 港式番數（番值曲線）／清章。
  hongKong,

  /// 跑馬仔：每鋪一個底，中馬加錢；另計槓同追豬。
  paoma,

  /// 德州撲克（有籌碼／無籌碼流程）。
  poker,
}

/// 中馬點計錢。
enum HorseMode {
  /// 每中一隻馬，每個付錢嘅人多付 [PaomaRules.perHorse]（預設 = 底）。
  add,

  /// 每中一隻馬，每個付錢嘅人多付一份（即係一份變兩份、三份…）。
  multiply,
}

/// 「10/20」兩個數點讀。每枱唔同，開枱揀。
enum StakeReading {
  /// 出銃者付大數（2×底），自摸三家各付細數（底）。最常見。
  discardHigh,

  /// 出銃、自摸每家都付大數（2×底）。
  allHigh,

  /// 出銃者付細數（底），自摸三家各付大數（2×底）。
  selfDrawHigh,
}

String stakeReadingLabel(StakeReading r) => switch (r) {
      StakeReading.discardHigh => '出銃俾大，自摸每家俾細',
      StakeReading.allHigh => '出銃、自摸每家都俾大',
      StakeReading.selfDrawHigh => '出銃俾細，自摸每家俾大',
    };

/// 唔關食糊嘅即場找錢：槓同追豬。喺流水入面獨立一行，唔算一鋪。
enum ExtraKind {
  /// 放槓（大明槓）：出牌者俾槓嘅人。
  kongDiscard,

  /// 明槓（碰後自己摸到加槓）：其餘三家各俾。
  kongExposed,

  /// 暗槓：其餘三家各俾。
  kongConcealed,

  /// 追豬：被追嗰個（[ExtraPayment.actorId]）俾其餘三家各一份。
  chasePig,

  /// 找數時調整金額倍率／上限（場淨額調整，唔改單鋪流水明細）。
  settleAdjust,

  /// 德州：買入／再買入（金額為正數＝玩家投放嘅金額）。
  pokerBuyIn,

  /// 清章 Jackpot：場結算前將剩餘獎池退回在座玩家（零和結清）。
  jackpotRefund,
}

String extraKindLabel(ExtraKind k) => switch (k) {
      ExtraKind.kongDiscard => '放槓',
      ExtraKind.kongExposed => '明槓',
      ExtraKind.kongConcealed => '暗槓',
      ExtraKind.chasePig => '追豬',
      ExtraKind.settleAdjust => '找數調整',
      ExtraKind.pokerBuyIn => '德州買入',
      ExtraKind.jackpotRefund => '獎池退回',
    };

/// 跑馬仔規則。每場開枱時抄一份落牌局（rules_json），所以每場可以唔同。
///
/// 注碼係一對 1:2 嘅數：細數 = [stake]（底），大數永遠 = 2 × 底
/// （例如 \$10/\$20、\$20/\$40、\$50/\$100），唔可以另外設。
///
/// 預設（注碼 \$10/\$20）：出銃同自摸每家都俾大數（\$20），
/// 翻 4 隻馬、每中一馬每個付錢嘅人多俾一個大（\$20）；放槓 \$30（出牌者俾）、
/// 明槓三家各 \$10、暗槓三家各 \$20、追豬每家 \$10。
/// 開枱唔再揀點讀／馬模式／詐糊選項——固定呢套；只揀注碼同翻幾多隻馬。
class PaomaRules {
  const PaomaRules({
    this.stake = 10,
    this.reading = StakeReading.allHigh,
    this.horses = 4,
    this.perHorse = 20,
    this.horseMode = HorseMode.add,
    this.discarderPaysAll = false,
    this.falseHuAllHorses = true,
    this.falseHuBao = false,
    this.kongDiscard = 30,
    this.kongExposedEach = 10,
    this.kongConcealedEach = 20,
    this.pigEach = 10,
  });

  /// 按注碼出預設：出銃／自摸都俾大；每馬 = 大數；放槓 = 3×底、
  /// 明槓每家 = 底、暗槓每家 = 2×底、追豬每家 = 底。
  factory PaomaRules.forStake(
    int stake, {
    StakeReading reading = StakeReading.allHigh,
    int horses = 4,
    HorseMode horseMode = HorseMode.add,
    bool discarderPaysAll = false,
    bool falseHuAllHorses = true,
    bool falseHuBao = false,
  }) =>
      PaomaRules(
        stake: stake,
        reading: reading,
        horses: horses,
        horseMode: horseMode,
        discarderPaysAll: discarderPaysAll,
        falseHuAllHorses: falseHuAllHorses,
        falseHuBao: falseHuBao,
        perHorse: stake * 2,
        kongDiscard: stake * 3,
        kongExposedEach: stake,
        kongConcealedEach: stake * 2,
        pigEach: stake,
      );

  /// 細數（底）。
  final int stake;

  /// 大數：永遠係 2 × 底。
  int get stakeHigh => stake * 2;

  /// 「\$10/\$20」。
  String get stakeLabel => '\$$stake/\$$stakeHigh';

  final StakeReading reading;

  /// 每鋪翻幾多隻馬（0–8）。
  final int horses;

  /// 每中一隻馬，每個付錢嘅人多付幾多（預設 = 大數；[HorseMode.add] 先用）。
  final int perHorse;
  final HorseMode horseMode;

  /// 出銃包三家：出銃者照自摸三家數俾。
  final bool discarderPaysAll;

  /// 炸糊計唔計全中馬：true（預設，同 1.0.5 前一樣）＝每份當全部馬都中；
  /// false＝當冇中馬。
  final bool falseHuAllHorses;

  /// 炸糊包自摸：false（預設）＝每位對手收一份「自摸每家」；
  /// true＝每位對手當自己自摸、由炸糊者一個包晒（收足三家份）。
  final bool falseHuBao;

  /// 炸糊每一份（未計包自摸）。
  int get falseHuUnit => selfDrawEach(falseHuAllHorses ? horses : 0);

  final int kongDiscard;
  final int kongExposedEach;
  final int kongConcealedEach;
  final int pigEach;

  static const maxHorses = 8;

  /// 常用注碼（底）：\$5/\$10、\$10/\$20、\$20/\$40、\$50/\$100。
  static const stakePresets = [5, 10, 20, 50];

  static const defaults = PaomaRules();

  /// 檢查一對注碼係咪 1:2；啱就回 null。
  static String? checkStakePair(int low, int high) {
    if (low <= 0) return '底要大過 0';
    if (high != low * 2) return '注碼要 1:2，例如 \$$low/\$${low * 2}';
    return null;
  }

  /// 出銃（每個食糊者）嘅基本份。
  int get discardShare =>
      reading == StakeReading.selfDrawHigh ? stake : stakeHigh;

  /// 自摸每家嘅基本份。
  int get selfDrawShare =>
      reading == StakeReading.discardHigh ? stake : stakeHigh;

  int _withHorses(int share, int horsesHit) {
    final h = horsesHit.clamp(0, horses);
    return switch (horseMode) {
      HorseMode.add => share + perHorse * h,
      HorseMode.multiply => share * (1 + h),
    };
  }

  /// 自摸：每家俾幾多。
  int selfDrawEach(int horsesHit) => _withHorses(selfDrawShare, horsesHit);

  /// 出銃：出銃者俾幾多（單一食糊者，預設四人枱 3 位對手）。跑馬仔自摸先有馬，出銃唔計馬。
  int discardPayout([int horsesHit = 0]) =>
      discardPayoutFor(horsesHit, opponents: 3);

  /// 出銃：按實際對手人數 [opponents] 計算出銃者俾幾多（三人枱 = 2、四人枱 = 3）。
  /// 跑馬仔自摸先有馬，出銃永遠唔計中馬。
  int discardPayoutFor(int horsesHit, {int opponents = 3}) {
    final opp = opponents < 1 ? 1 : opponents;
    return discarderPaysAll ? selfDrawEach(0) * opp : discardShare;
  }

  PaomaRules copyWith({
    int? stake,
    StakeReading? reading,
    int? horses,
    int? perHorse,
    HorseMode? horseMode,
    bool? discarderPaysAll,
    bool? falseHuAllHorses,
    bool? falseHuBao,
    int? kongDiscard,
    int? kongExposedEach,
    int? kongConcealedEach,
    int? pigEach,
  }) =>
      PaomaRules(
        stake: stake ?? this.stake,
        reading: reading ?? this.reading,
        horses: horses ?? this.horses,
        perHorse: perHorse ?? this.perHorse,
        horseMode: horseMode ?? this.horseMode,
        discarderPaysAll: discarderPaysAll ?? this.discarderPaysAll,
        falseHuAllHorses: falseHuAllHorses ?? this.falseHuAllHorses,
        falseHuBao: falseHuBao ?? this.falseHuBao,
        kongDiscard: kongDiscard ?? this.kongDiscard,
        kongExposedEach: kongExposedEach ?? this.kongExposedEach,
        kongConcealedEach: kongConcealedEach ?? this.kongConcealedEach,
        pigEach: pigEach ?? this.pigEach,
      );

  /// 改注碼：重設為固定規則（出銃／自摸俾大、每馬加一個大），保留翻馬數。
  PaomaRules withStake(int newStake) => PaomaRules.forStake(
        newStake,
        horses: horses,
      );

  Map<String, dynamic> toJson() => {
        'stake': stake,
        'stakeHigh': stakeHigh,
        'reading': reading.name,
        'horses': horses,
        'perHorse': perHorse,
        'horseMode': horseMode.name,
        'discarderPaysAll': discarderPaysAll,
        'falseHuAllHorses': falseHuAllHorses,
        'falseHuBao': falseHuBao,
        'kongDiscard': kongDiscard,
        'kongExposedEach': kongExposedEach,
        'kongConcealedEach': kongConcealedEach,
        'pigEach': pigEach,
      };

  /// 讀返規則。大數一定跟返 2 × 底；傳入唔夾嘅 stakeHigh 會被忽略。
  factory PaomaRules.fromJson(Map<String, dynamic> j) {
    const d = PaomaRules.defaults;
    final stake = j['stake'] as int? ?? d.stake;
    final base = PaomaRules.forStake(stake < 1 ? 1 : stake);
    return PaomaRules(
      stake: base.stake,
      reading: StakeReading.values.firstWhere(
        (e) => e.name == j['reading'],
        orElse: () => d.reading,
      ),
      horses: j['horses'] as int? ?? d.horses,
      perHorse: j['perHorse'] as int? ?? base.perHorse,
      horseMode: HorseMode.values.firstWhere(
        (e) => e.name == j['horseMode'],
        orElse: () => d.horseMode,
      ),
      discarderPaysAll: j['discarderPaysAll'] as bool? ?? false,
      // 1.0.6 前冇呢兩個欄：照舊（全中馬、唔包）
      falseHuAllHorses: j['falseHuAllHorses'] as bool? ?? true,
      falseHuBao: j['falseHuBao'] as bool? ?? false,
      kongDiscard: j['kongDiscard'] as int? ?? base.kongDiscard,
      kongExposedEach: j['kongExposedEach'] as int? ?? base.kongExposedEach,
      kongConcealedEach:
          j['kongConcealedEach'] as int? ?? base.kongConcealedEach,
      pigEach: j['pigEach'] as int? ?? base.pigEach,
    );
  }

  /// 規則有冇問題；冇就回 null。
  String? validate() {
    if (stake <= 0) return '底要大過 0';
    if (horses < 0 || horses > maxHorses) return '馬數要 0–$maxHorses';
    if (perHorse < 0) return '每馬唔可以負數';
    if ([kongDiscard, kongExposedEach, kongConcealedEach, pigEach]
        .any((v) => v < 0)) {
      return '槓／追豬金額唔可以負數';
    }
    return null;
  }
}

/// 一次槓或者追豬。喺第 [afterHand] 鋪之後記低（即係打緊第 afterHand+1 鋪）。
class ExtraPayment {
  const ExtraPayment({
    required this.afterHand,
    required this.seq,
    required this.kind,
    required this.actorId,
    required this.deltas,
    this.fromId,
  });

  final int afterHand;

  /// 同換人共用嘅次序號，用嚟排流水同 Undo。
  final int seq;
  final ExtraKind kind;

  /// 槓：開槓嘅人（收錢）；追豬：被追嘅人（俾錢）。
  final String actorId;

  /// 放槓：出牌嗰個。
  final String? fromId;
  final List<PlayerDelta> deltas;

  int amountOf(String id) {
    for (final d in deltas) {
      if (d.playerId == id) return d.amount;
    }
    return 0;
  }

  Map<String, dynamic> toJson() => {
        'afterHand': afterHand,
        'seq': seq,
        'kind': kind.name,
        'actorId': actorId,
        'fromId': fromId,
        'deltas': [
          for (final d in deltas) {'playerId': d.playerId, 'amount': d.amount},
        ],
      };

  factory ExtraPayment.fromJson(Map<String, dynamic> j) => ExtraPayment(
        afterHand: j['afterHand'] as int,
        seq: j['seq'] as int? ?? 0,
        kind: ExtraKind.values.firstWhere((e) => e.name == j['kind']),
        actorId: j['actorId'] as String,
        fromId: j['fromId'] as String?,
        deltas: [
          for (final d in (j['deltas'] as List).cast<Map<String, dynamic>>())
            PlayerDelta(
              playerId: d['playerId'] as String,
              amount: d['amount'] as int,
            ),
        ],
      );
}
