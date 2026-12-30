import 'dealer_state.dart';
import 'models.dart';
import 'paoma.dart';
import 'poker.dart';

/// Hong Kong style faan curve. Index = faan.
/// 10番預設對應 128，用嚟按封頂金額等比放大。
const List<int> kDefaultFaanMultipliers = [
  1, // 0 雞糊
  2, // 1
  4, // 2
  8, // 3
  16, // 4
  24, // 5
  32, // 6
  48, // 7
  64, // 8
  96, // 9
  128, // 10
  192, // 11
  256, // 12
  384, // 13
  // 自訂封頂到 20番：照「半辣」節奏繼續（×1.5、×2 交替）
  512, // 14
  768, // 15
  1024, // 16
  1536, // 17
  2048, // 18
  3072, // 19
  4096, // 20
];

/// 港麻自摸倍數（出銃金額 × 呢個數）。1.0.5 起新牌局預設 1.5。
/// 1.0.41（zimoRuleVersion≥3）：共收 = round(出銃×倍數)，三家攤分。
/// 舊版（version 2）：每家 = round(出銃×倍數)，贏家收三家總和。
const defaultSelfDrawMultiplier = 1.5;

/// 自摸倍數快捷選項（開枱用）。
const selfDrawMultiplierPresets = [1.0, 1.5, 2.0];

/// 1 = 1.0.5 前（冇寫倍數＝1 倍）；2 = 每家×倍數；3 = 共收×倍數再攤三家。
const currentZimoRuleVersion = 3;

class RuleSet {
  const RuleSet({
    this.name = '香港麻雀',
    this.baseUnit = 1,
    this.chongMode = ChongMode.full,
    this.selfDrawMultiplier = defaultSelfDrawMultiplier,
    this.zimoRuleVersion = currentZimoRuleVersion,
    this.cap,
    this.faanMultipliers = kDefaultFaanMultipliers,
    this.minFaan = 0,
    this.capFaan = 10,
    this.capMoney = 128,
    this.capEnabled = false,
    this.mode = GameMode.hongKong,
    this.paoma = PaomaRules.defaults,
    this.poker = const PokerRules(),
    this.falseHuBao = false,
    this.jackpotEnabled = false,
    this.jackpotAntePerHand,
    this.startDealerSeat = 0,
    this.drawDealerRule = DrawDealerRule.pass,
  });

  /// 起始莊家座位（0=東, 1=南, 2=西, 3=北；預設東位起莊）。
  final int startDealerSeat;

  /// 流局時莊家規則（預設過莊；北圈北流局強制冧莊）。
  final DrawDealerRule drawDealerRule;

  /// 港麻（清章）炸糊包自摸：false（預設，同 1.0.5 前一樣）＝每位對手收一份
  /// 爆番「自摸每家」；true＝每位對手當自己爆番自摸、由炸糊者包晒（收三家份）。
  /// 跑馬仔用 [PaomaRules.falseHuBao]。
  final bool falseHuBao;

  /// 清章 Jackpot 獎池（G-P1-03）。缺欄／false＝關，計分同舊。
  /// 跑馬／德州唔用；開枱 UI 亦唔顯示。
  final bool jackpotEnabled;

  /// 每鋪每人注入獎池金額；null＝用 [baseUnit]（最少 1）。
  final int? jackpotAntePerHand;

  /// 實際每鋪每人 ante。
  int get effectiveJackpotAnte {
    final v = jackpotAntePerHand ?? baseUnit;
    return v < 1 ? 1 : v;
  }

  /// 港式番數定跑馬仔。
  final GameMode mode;

  /// 跑馬仔規則（[mode] 係 paoma 先用）。
  final PaomaRules paoma;

  /// 德州規則（[mode] 係 poker 先用）。
  final PokerRules poker;

  bool get isPaoma => mode == GameMode.paoma;
  bool get isPoker => mode == GameMode.poker;

  /// 跑馬仔預設模板。
  static const pokerDefault = RuleSet(
    name: '德州撲克',
    mode: GameMode.poker,
    poker: PokerRules(),
  );

  static const paomaDefault = RuleSet(
    name: '跑馬仔',
    mode: GameMode.paoma,
  );

  final String name;
  final int baseUnit;
  final ChongMode chongMode;

  /// 港麻自摸倍數（跑馬仔唔用）。跟牌局一齊存，舊牌局保留原本計法。
  final double selfDrawMultiplier;

  /// 自摸計法版本：1＝舊 1 倍；2＝每家×倍數；≥3＝共收×倍數再攤三家。
  final int zimoRuleVersion;
  final int? cap;
  final List<int> faanMultipliers;
  final int minFaan;

  /// 計價番，例如用 10番 = $256 去推其他番。
  final int capFaan;

  /// 計價金額。
  final int capMoney;

  /// 開咗先會令高過計價番嘅糊都只收 capMoney。
  final bool capEnabled;

  static const hongKongFull = RuleSet(
    name: '香港麻雀 · 全銃',
    chongMode: ChongMode.full,
  );

  static const hongKongHalf = RuleSet(
    name: '香港麻雀 · 半銃',
    chongMode: ChongMode.half,
  );

  int multiplierFor(int faan) {
    if (faan < 0) return faanMultipliers.first;
    if (faan >= faanMultipliers.length) return faanMultipliers.last;
    return faanMultipliers[faan];
  }

  int get maxPayout => capMoney < 1 ? 1 : capMoney;

  /// 爆番／封頂單份（出銃一份或自摸每家一份嘅基數）。
  int get baoFaanPayout => maxPayout;

  int payoutForFaan(int faan) {
    final ref = multiplierFor(capFaan);
    if (ref <= 0) return maxPayout;
    if (capEnabled && faan >= capFaan) return maxPayout;
    final raw = (multiplierFor(faan) * maxPayout) / ref;
    var value = raw.round();
    if (value < 1 && multiplierFor(faan) > 0) value = 1;
    final extraCap = cap;
    if (extraCap != null && value > extraCap) value = extraCap;
    return value;
  }

  /// 自摸共收（贏家總共收到幾多）。
  /// version≥3：round(出銃 × 倍數)；若出銃 > 0 則最少 \$3（三家各至少付 \$1，避免有人付 \$0）。
  /// 例：出銃 \$256 → 共收 \$384；雞糊 \$1 → 共收 \$3（三家各 \$1）。
  int selfDrawTotal(int faan) {
    if (zimoRuleVersion >= 3) {
      final base = payoutForFaan(faan);
      final total = (base * selfDrawMultiplier).round();
      if (base > 0 && total < 3) return 3;
      return total;
    }
    return selfDrawShare(faan) * 3;
  }

  /// 自摸每家要付（顯示／炸糊一份）。
  /// version≥3：round(自摸共收 / 3)＝「256×1.5/3」；引擎以共收摊输家保零和。
  /// 例：出銃 \$256 → 每家 \$128；雞糊 \$1 → 每家 \$1。舊版：round(出銃 × 倍數)。
  int selfDrawShare(int faan) {
    if (zimoRuleVersion >= 3) {
      return (selfDrawTotal(faan) / 3).round();
    }
    return (payoutForFaan(faan) * selfDrawMultiplier).round();
  }

  /// 炸糊一份：港麻 = 爆番自摸每家（跟自摸倍數）；跑馬仔 = 自摸每家
  /// （全中馬或者冇馬，跑馬仔唔用自摸倍數）。
  int get falseHuUnit => isPaoma ? paoma.falseHuUnit : selfDrawShare(capFaan);

  /// 炸糊包唔包自摸（跟玩法）。
  bool get falseHuPaysBao => isPaoma ? paoma.falseHuBao : falseHuBao;

  /// 炸糊：每位對手收幾多。包自摸 = 一份 × 對手人數（當佢自摸、你包晒）。
  int falseHuEachFor(int opponents) =>
      falseHuPaysBao ? falseHuUnit * opponents : falseHuUnit;

  /// 四人枱：每位對手收幾多。
  int get falseHuEach => falseHuEachFor(3);

  int get falseHuTotal => falseHuEach * 3;

  List<int> previewTable({int maxFaan = 13}) {
    return [for (var i = 0; i <= maxFaan; i++) payoutForFaan(i)];
  }

  static const minSelfDrawMultiplier = 1.0;
  static const maxSelfDrawMultiplier = 5.0;

  /// 封頂番數可以揀嘅範圍。
  static const minCapFaan = 3;
  static const maxCapFaan = 20;

  /// 記鋪可以揀嘅番數：由起糊番到封頂番（唔會出高過封頂嘅番）。
  List<int> faanOptions() => [
        for (var n = minFaan < 0 ? 0 : minFaan; n <= capFaan; n++) n,
      ];

  /// 開枱顯示嘅番數表：0番（雞糊）到封頂番，每行（番、出銃、自摸每家、自摸共收）。
  List<({int faan, int discard, int selfDrawEach, int selfDrawTotal})>
      payoutTable() => [
        for (var n = 0; n <= capFaan; n++)
          (
            faan: n,
            discard: payoutForFaan(n),
            selfDrawEach: selfDrawShare(n),
            selfDrawTotal: selfDrawTotal(n),
          ),
      ];

  /// 港式番數設定有冇問題；冇就回 null。
  String? validateHongKong() {
    if (capFaan < minCapFaan || capFaan > maxCapFaan) {
      return '封頂番數要 $minCapFaan–$maxCapFaan 番';
    }
    if (capMoney < 1) return '封頂金額要大過 0';
    if (minFaan > capFaan) return '起糊番數唔可以高過封頂番數';
    if (selfDrawMultiplier < minSelfDrawMultiplier ||
        selfDrawMultiplier > maxSelfDrawMultiplier) {
      return '自摸倍數要 1–5 倍';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'baseUnit': baseUnit,
        'chongMode': chongMode.name,
        'selfDrawMultiplier': selfDrawMultiplier,
        'zimoRuleVersion': zimoRuleVersion,
        'cap': cap,
        'faanMultipliers': faanMultipliers,
        'minFaan': minFaan,
        'capFaan': capFaan,
        'capMoney': capMoney,
        'capEnabled': capEnabled,
        'mode': mode.name,
        if (isPaoma) 'paoma': paoma.toJson(),
        if (isPoker) 'poker': poker.toJson(),
        if (!isPaoma && !isPoker) 'falseHuBao': falseHuBao,
        if (!isPaoma && !isPoker) 'jackpotEnabled': jackpotEnabled,
        if (!isPaoma && !isPoker && jackpotAntePerHand != null)
          'jackpotAntePerHand': jackpotAntePerHand,
        if (!isPoker) 'startDealerSeat': startDealerSeat,
        if (!isPoker) 'drawDealerRule': drawDealerRule.name,
      };

  factory RuleSet.fromJson(Map<String, dynamic> json) {
    final mode = GameMode.values.firstWhere(
      (e) => e.name == json['mode'],
      orElse: () => GameMode.hongKong,
    );
    final hkOnly = mode == GameMode.hongKong;
    return RuleSet(
      name: json['name'] as String? ?? '香港麻雀',
      baseUnit: json['baseUnit'] as int? ?? 1,
      chongMode: ChongMode.values.firstWhere(
        (e) => e.name == json['chongMode'],
        orElse: () => ChongMode.full,
      ),
      // 舊牌局冇寫倍數 = 1 倍（唔會追溯改已記嘅數）
      selfDrawMultiplier:
          (json['selfDrawMultiplier'] as num?)?.toDouble() ?? 1.0,
      zimoRuleVersion: (json['zimoRuleVersion'] as num?)?.toInt() ?? 1,
      cap: json['cap'] as int?,
      faanMultipliers:
          (json['faanMultipliers'] as List?)?.map((e) => e as int).toList() ??
              kDefaultFaanMultipliers,
      minFaan: json['minFaan'] as int? ?? 0,
      capFaan: json['capFaan'] as int? ?? 10,
      capMoney: json['capMoney'] as int? ??
          (json['baseUnit'] == null ? 128 : (json['baseUnit'] as int) * 128),
      capEnabled: json['capEnabled'] as bool? ?? false,
      mode: mode,
      paoma: json['paoma'] is Map<String, dynamic>
          ? PaomaRules.fromJson(json['paoma'] as Map<String, dynamic>)
          : PaomaRules.defaults,
      poker: PokerRules.fromJson(
        json['poker'] is Map<String, dynamic>
            ? json['poker'] as Map<String, dynamic>
            : null,
      ),
      // 1.0.6 前冇呢個欄：照舊唔包
      falseHuBao: json['falseHuBao'] as bool? ?? false,
      // G-P1-03：舊場缺欄＝關；跑馬／德州忽略 jackpot*
      jackpotEnabled:
          hkOnly && (json['jackpotEnabled'] as bool? ?? false),
      jackpotAntePerHand:
          hkOnly ? json['jackpotAntePerHand'] as int? : null,
      startDealerSeat:
          ((json['startDealerSeat'] as num?)?.toInt() ?? 0).clamp(0, 3),
      drawDealerRule: DrawDealerRule.values.firstWhere(
        (e) => e.name == json['drawDealerRule'],
        orElse: () => DrawDealerRule.pass,
      ),
    );
  }

  /// Jackpot 欄位同 [other] 一不一致（開場後必須一致）。
  bool sameJackpotLock(RuleSet other) =>
      jackpotEnabled == other.jackpotEnabled &&
      jackpotAntePerHand == other.jackpotAntePerHand;

  /// 開場後鎖 Jackpot：用 [prior] 嘅獎池欄位覆蓋 [incoming]。
  static RuleSet lockJackpotAfterStart(RuleSet prior, RuleSet incoming) {
    if (prior.sameJackpotLock(incoming)) return incoming;
    final j = Map<String, dynamic>.from(incoming.toJson());
    j['jackpotEnabled'] = prior.jackpotEnabled;
    if (prior.jackpotAntePerHand != null) {
      j['jackpotAntePerHand'] = prior.jackpotAntePerHand;
    } else {
      j.remove('jackpotAntePerHand');
    }
    return RuleSet.fromJson(j);
  }
}
