import 'package:flutter/material.dart';

/// 港麻牌種花色（數牌＋番子共 34 種 × 4 張 = 136 張；加花牌 8 張共 144 張）。
enum TileSuit {
  wan, // 0..8  萬子
  tong, // 9..17 筒子
  suo, // 18..26 索子
  honor, // 27..33 番子（東南西北中發白）
  flower, // 34..41 花牌（春夏秋冬、梅蘭菊竹）
}

/// 單張牌種（0..33 為數牌與番子；34..41 為 8 隻花牌）。
class MahjongTile {
  const MahjongTile._();

  static const int totalKinds = 34;
  static const int firstFlower = 34;
  static const int totalWithFlowers = 42;

  static const List<String> _cnNums = [
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '七',
    '八',
    '九',
  ];

  static const List<String> _honorNames = [
    '東',
    '南',
    '西',
    '北',
    '中',
    '發',
    '白',
  ];

  static const List<String> _flowerNames = [
    '春',
    '夏',
    '秋',
    '冬',
    '梅',
    '蘭',
    '菊',
    '竹',
  ];

  static bool isFlower(int t) => t >= firstFlower && t < totalWithFlowers;

  /// 四季花：34=春(1), 35=夏(2), 36=秋(3), 37=冬(4)
  static bool isSeasonFlower(int t) => t >= 34 && t <= 37;

  /// 四君子：38=梅(1), 39=蘭(2), 40=菊(3), 41=竹(4)
  static bool isPlantFlower(int t) => t >= 38 && t <= 41;

  /// 花牌號碼 1..4（對應東=1、南=2、西=3、北=4）；非花牌回傳 0。
  static int flowerNumber(int t) {
    if (!isFlower(t)) return 0;
    return ((t - firstFlower) % 4) + 1;
  }

  static TileSuit suitOf(int t) {
    if (t < 9) return TileSuit.wan;
    if (t < 18) return TileSuit.tong;
    if (t < 27) return TileSuit.suo;
    if (t < 34) return TileSuit.honor;
    return TileSuit.flower;
  }

  /// 數牌 1..9；番子與花牌回傳 0。
  static int rankOf(int t) {
    if (t >= 27) return 0;
    return (t % 9) + 1;
  }

  static bool isHonor(int t) => t >= 27 && t < 34;

  static bool isTerminal(int t) {
    if (t >= 27) return false;
    final r = t % 9;
    return r == 0 || r == 8;
  }

  static bool isTerminalOrHonor(int t) => isHonor(t) || isTerminal(t);

  static bool isDragon(int t) => t >= 31 && t <= 33;

  static bool isWind(int t) => t >= 27 && t <= 30;

  static String suitLabel(TileSuit s) => switch (s) {
        TileSuit.wan => '萬子',
        TileSuit.tong => '筒子',
        TileSuit.suo => '索子',
        TileSuit.honor => '番子',
        TileSuit.flower => '花牌',
      };

  static String suitChar(TileSuit s) => switch (s) {
        TileSuit.wan => '萬',
        TileSuit.tong => '筒',
        TileSuit.suo => '索',
        TileSuit.honor => '字',
        TileSuit.flower => '花',
      };

  /// 中文全名，例如「五萬」、「八筒」、「東」、「白」、「春」、「梅」。
  static String nameOf(int t) {
    if (t < 0 || t >= totalWithFlowers) return '?';
    if (t < 9) return '${_cnNums[t]}萬';
    if (t < 18) return '${_cnNums[t - 9]}筒';
    if (t < 27) return '${_cnNums[t - 18]}索';
    if (t < 34) return _honorNames[t - 27];
    return _flowerNames[t - firstFlower];
  }

  /// 牌面頂部字（數牌為一..九，番子為東南西北中發白，花牌為春夏秋冬梅蘭菊竹）。
  static String topGlyph(int t) {
    if (t < 27) return _cnNums[t % 9];
    if (t < 34) return _honorNames[t - 27];
    if (t < totalWithFlowers) return _flowerNames[t - firstFlower];
    return '?';
  }

  /// 牌面底部花色字（番子與花牌為空字串）。
  static String bottomGlyph(int t) {
    if (t < 9) return '萬';
    if (t < 18) return '筒';
    if (t < 27) return '索';
    return '';
  }

  /// 牌面主色（方便視覺一眼分辨萬／筒／索／中發白／花牌）。
  static Color colorOf(int t) {
    if (t < 9) return const Color(0xFFB3261E); // 萬：紅
    if (t < 18) return const Color(0xFF1D4E89); // 筒：藍
    if (t < 27) return const Color(0xFF1B7A4A); // 索：綠
    if (t == 31) return const Color(0xFFB3261E); // 中：紅
    if (t == 32) return const Color(0xFF1B7A4A); // 發：綠
    if (t == 33) return const Color(0xFF395B8A); // 白：藍框
    if (t < 34) return const Color(0xFF1C140E); // 風：墨黑
    if (isSeasonFlower(t)) return const Color(0xFFC0211F); // 春夏秋冬：紅
    return const Color(0xFF147A43); // 梅蘭菊竹：綠
  }

  /// 建立一副完整的牌牆（預設 136 張；[withFlowers] 為 true 時加入 8 隻花牌共 144 張）。
  static List<int> fullWall({bool withFlowers = false}) {
    final wall = <int>[];
    for (var t = 0; t < totalKinds; t++) {
      for (var c = 0; c < 4; c++) {
        wall.add(t);
      }
    }
    if (withFlowers) {
      for (var f = firstFlower; f < totalWithFlowers; f++) {
        wall.add(f);
      }
    }
    return wall;
  }

  /// 將手牌陣列轉為長度 34 的計數表（自動忽略花牌）。
  static List<int> toCounts(Iterable<int> tiles) {
    final counts = List<int>.filled(totalKinds, 0);
    for (final t in tiles) {
      if (t >= 0 && t < totalKinds) counts[t]++;
    }
    return counts;
  }
}

enum MeldType {
  chow, // 上（順子）
  pong, // 碰（刻子）
  kong, // 明槓／加槓
  concealedKong, // 暗槓（保留門前清）
}

/// 副露（明面已上／碰／明槓，或暗槓的牌組）。
class Meld {
  const Meld({
    required this.type,
    required this.tiles,
    this.fromSeat,
  });

  final MeldType type;
  final List<int> tiles;
  final int? fromSeat;

  bool get isKong => type == MeldType.kong || type == MeldType.concealedKong;

  bool get isConcealed => type == MeldType.concealedKong;

  String get label => switch (type) {
        MeldType.chow => '上',
        MeldType.pong => '碰',
        MeldType.kong => '明槓',
        MeldType.concealedKong => '暗槓',
      };

  TileSuit get suit => MahjongTile.suitOf(tiles.first);
}
