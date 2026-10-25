import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 頭像邊長（px）。
const avatarSize = 256;

/// 將任何相（JPEG／PNG／HEIC 以外常見格式）置中裁成正方形，縮到
/// [size]×[size]，再出 JPEG。讀唔到就回 null。純 Dart，Web 都用得。
Uint8List? squareAvatar(Uint8List input, {int size = avatarSize}) {
  final decoded = img.decodeImage(input);
  if (decoded == null) return null;
  final oriented = img.bakeOrientation(decoded);
  final side =
      oriented.width < oriented.height ? oriented.width : oriented.height;
  final cropped = img.copyCrop(
    oriented,
    x: (oriented.width - side) ~/ 2,
    y: (oriented.height - side) ~/ 2,
    width: side,
    height: side,
  );
  final resized = side == size
      ? cropped
      : img.copyResize(
          cropped,
          width: size,
          height: size,
          interpolation: img.Interpolation.average,
        );
  return Uint8List.fromList(img.encodeJpg(resized, quality: 85));
}
