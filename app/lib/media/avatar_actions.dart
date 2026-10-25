import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import 'avatar_image.dart';

enum AvatarChoice { gallery, camera, remove }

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
  final choice = await showModalBottomSheet<AvatarChoice>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('由相簿揀'),
            onTap: () => Navigator.pop(ctx, AvatarChoice.gallery),
          ),
          if (!kIsWeb)
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('影相'),
              onTap: () => Navigator.pop(ctx, AvatarChoice.camera),
            ),
          if (hasAvatar)
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('移除頭像'),
              onTap: () => Navigator.pop(ctx, AvatarChoice.remove),
            ),
        ],
      ),
    ),
  );
  if (choice == null) return false;

  Uint8List? bytes;
  if (choice != AvatarChoice.remove) {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: choice == AvatarChoice.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
      );
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('開唔到相簿／相機')));
      return false;
    }
    if (file == null) return false;
    final raw = await file.readAsBytes();
    bytes = await compute(squareAvatar, raw);
    if (bytes == null) {
      messenger.showSnackBar(const SnackBar(content: Text('讀唔到呢張相')));
      return false;
    }
  }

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
