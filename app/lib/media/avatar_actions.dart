import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import 'avatar_image.dart';

enum AvatarChoice { gallery, camera, remove }

/// Web：必須喺同一個 click handler 入面開 file picker（唔可以等 bottom sheet
/// 關閉之後先 pick，唔然瀏覽器會當冇 user gesture → 揀相無效）。
/// 非 Web：照舊 sheet 先揀來源，之後再開系統相簿／相機。
Future<Uint8List?> pickSquareImageBytes(
  ScaffoldMessengerState messenger, {
  required ImageSource source,
}) async {
  final XFile? file;
  try {
    file = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1024,
      maxHeight: 1024,
    );
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text(kIsWeb ? '開唔到檔案選擇：$e' : '開唔到相簿／相機')),
    );
    return null;
  }
  if (file == null) return null;
  final raw = await file.readAsBytes();
  // Web 嘅 compute／Worker 對 package:image 不穩；主線程裁圖即可。
  final bytes = kIsWeb ? squareAvatar(raw) : await compute(squareAvatar, raw);
  if (bytes == null) {
    messenger.showSnackBar(const SnackBar(content: Text('讀唔到呢張相')));
  }
  return bytes;
}

Future<AvatarChoice?> _chooseSource(
  BuildContext context, {
  required bool hasAvatar,
  required String galleryLabel,
  required String cameraLabel,
  required String removeLabel,
}) {
  return showModalBottomSheet<AvatarChoice>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(galleryLabel),
            onTap: () => Navigator.pop(ctx, AvatarChoice.gallery),
          ),
          if (!kIsWeb)
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(cameraLabel),
              onTap: () => Navigator.pop(ctx, AvatarChoice.camera),
            ),
          if (hasAvatar)
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(removeLabel),
              onTap: () => Navigator.pop(ctx, AvatarChoice.remove),
            ),
        ],
      ),
    ),
  );
}

/// Web 專用 sheet：相簿撳掣即刻 pick（保留 user gesture）。
Future<Uint8List?> _webPickOrRemove(
  BuildContext context, {
  required bool hasAvatar,
  required String galleryLabel,
  required String removeLabel,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  return showModalBottomSheet<Uint8List?>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(galleryLabel),
            onTap: () async {
              final bytes = await pickSquareImageBytes(
                messenger,
                source: ImageSource.gallery,
              );
              if (ctx.mounted) Navigator.pop(ctx, bytes);
            },
          ),
          if (hasAvatar)
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(removeLabel),
              // 用非 null 空 list 代表「移除」——外層用 sentinel 處理唔方便，
              // 改為 pop 特殊：用 false 唔得。改用第二個 sheet 回傳 Object。
              onTap: () => Navigator.pop(ctx, Uint8List(0)),
            ),
        ],
      ),
    ),
  );
}

/// 揀相 → 裁 256×256 → 存本機；如果係「我」又已登入就上傳 Mac Mini。
/// 上傳失敗唔緊要，標記 pending，下次同步再送。回傳有冇改動。
Future<bool> changeAvatar(
  BuildContext context, {
  required GameRepository repo,
  required ApiClient api,
  required String playerId,
  required bool isMe,
  required bool hasAvatar,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  Uint8List? bytes;
  var remove = false;

  if (kIsWeb) {
    final picked = await _webPickOrRemove(
      context,
      hasAvatar: hasAvatar,
      galleryLabel: '由相簿／檔案揀',
      removeLabel: '移除頭像',
    );
    // null = 取消；空 Uint8List = 移除；其餘 = 新圖
    if (picked == null) return false;
    if (picked.isEmpty) {
      remove = true;
      bytes = null;
    } else {
      bytes = picked;
    }
  } else {
    final choice = await _chooseSource(
      context,
      hasAvatar: hasAvatar,
      galleryLabel: '由相簿揀',
      cameraLabel: '影相',
      removeLabel: '移除頭像',
    );
    if (choice == null) return false;
    if (choice == AvatarChoice.remove) {
      remove = true;
      bytes = null;
    } else {
      bytes = await pickSquareImageBytes(
        messenger,
        source: choice == AvatarChoice.camera
            ? ImageSource.camera
            : ImageSource.gallery,
      );
      if (bytes == null) return false;
    }
  }

  if (!remove && bytes == null) return false;

  await repo.setAvatar(playerId, bytes);
  if (isMe) {
    if (api.me == null) {
      await repo.setKv('avatar_pending', '1');
    } else {
      try {
        if (bytes == null) {
          await api.deleteAvatar();
        } else {
          await api.uploadAvatar(bytes);
        }
        await repo.setKv('avatar_pending', null);
      } on ApiException {
        await repo.setKv('avatar_pending', '1');
        repo.notifyChanged();
        messenger.showSnackBar(const SnackBar(content: Text('已存喺本機，連到伺服器再上傳')));
      }
    }
  }
  return true;
}
