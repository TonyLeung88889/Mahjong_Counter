import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mahjong_counter/media/avatar_image.dart';
import 'package:mahjong_counter/widgets/avatar.dart';

void main() {
  test('長方形相置中裁成 256×256 JPEG', () {
    final src = img.Image(width: 600, height: 300);
    img.fill(src, color: img.ColorRgb8(200, 30, 40));
    final out = squareAvatar(Uint8List.fromList(img.encodePng(src)))!;
    expect(out.sublist(0, 3), [0xFF, 0xD8, 0xFF]);
    final decoded = img.decodeJpg(out)!;
    expect(decoded.width, avatarSize);
    expect(decoded.height, avatarSize);
    expect(out.length, lessThan(512 * 1024));
  });

  test('唔係圖片回 null', () {
    expect(squareAvatar(Uint8List.fromList([1, 2, 3])), isNull);
  });

  testWidgets('冇相就顯示縮寫', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PlayerAvatar(name: '阿強', size: 40)),
      ),
    );
    expect(find.text('阿'), findsOneWidget);
    expect(find.bySemanticsLabel('阿強 頭像'), findsOneWidget);
  });
}
