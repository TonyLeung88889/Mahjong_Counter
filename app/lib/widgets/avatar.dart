import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../stats/session_stats.dart';
import '../theme.dart';

const _palette = [
  Color(0xFF9B1D2E),
  Color(0xFF123D32),
  Color(0xFF8A6A2F),
  Color(0xFF2F4F6E),
  Color(0xFF6B3A5C),
  Color(0xFF3F6B3A),
];

Color avatarColorFor(String name) {
  var h = 0;
  for (final r in name.runes) {
    h = (h * 31 + r) & 0x7fffffff;
  }
  return _palette[h % _palette.length];
}

/// 圓形頭像：有相顯示相，冇相（或臨時玩家）顯示名嘅縮寫。
class PlayerAvatar extends StatelessWidget {
  const PlayerAvatar({
    super.key,
    required this.name,
    this.bytes,
    this.size = 40,
    this.ring,
  });

  final String name;
  final Uint8List? bytes;
  final double size;
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final image = bytes;
    final initials = initialsFor(name);
    final child = image != null
        ? ClipOval(
            child: Image.memory(
              image,
              width: size,
              height: size,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => _Initials(
                initials: initials,
                size: size,
                color: avatarColorFor(name),
              ),
            ),
          )
        : _Initials(
            initials: initials,
            size: size,
            color: avatarColorFor(name),
          );
    return Semantics(
      label: '$name 頭像',
      image: true,
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: ring ?? AppColors.gold.withValues(alpha: 0.7),
            width: size >= 56 ? 2.5 : 1.5,
          ),
        ),
        child: child,
      ),
    );
  }
}

class _Initials extends StatelessWidget {
  const _Initials({
    required this.initials,
    required this.size,
    required this.color,
  });

  final String initials;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Text(
        initials,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: size * (initials.length > 1 ? 0.36 : 0.44),
          height: 1,
        ),
      ),
    );
  }
}
