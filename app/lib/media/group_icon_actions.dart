import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/game_repository.dart';
import '../net/api_client.dart';
import 'avatar_actions.dart';

/// 分類／圈子圖示：裁 256×256 存本機，登入咗就即刻／稍後上傳。
Future<bool> changeGroupIcon(
  BuildContext context, {
  required GameRepository repo,
  required ApiClient api,
  required String groupId,
  required bool hasIcon,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  Uint8List? bytes;
  var remove = false;

  if (kIsWeb) {
    final picked = await showModalBottomSheet<Object?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('由相簿／檔案揀圖示'),
              onTap: () async {
                final b = await pickSquareImageBytes(
                  messenger,
                  source: ImageSource.gallery,
                );
                if (ctx.mounted) Navigator.pop(ctx, b ?? false);
              },
            ),
            if (hasIcon)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('移除圖示'),
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (picked == null || picked == false) return false;
    if (picked == 'remove') {
      remove = true;
      bytes = null;
    } else if (picked is Uint8List) {
      bytes = picked;
    } else {
      return false;
    }
  } else {
    final choice = await showModalBottomSheet<AvatarChoice>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('由相簿揀圖示'),
              onTap: () => Navigator.pop(ctx, AvatarChoice.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('影相做圖示'),
              onTap: () => Navigator.pop(ctx, AvatarChoice.camera),
            ),
            if (hasIcon)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('移除圖示'),
                onTap: () => Navigator.pop(ctx, AvatarChoice.remove),
              ),
          ],
        ),
      ),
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

  await repo.setGroupIcon(groupId, bytes);

  if (api.me == null) {
    messenger.showSnackBar(
      const SnackBar(content: Text('已存本機；登入後會上傳圈子圖示')),
    );
    return true;
  }

  try {
    final groups = await repo.allGroups();
    String name = '分類';
    var updatedAt = DateTime.now().millisecondsSinceEpoch;
    for (final x in groups) {
      if (x.id == groupId) {
        name = x.name;
        updatedAt = x.updatedAt == 0 ? updatedAt : x.updatedAt;
        break;
      }
    }
    final members = await repo.groupMemberIds();
    final links = await repo.accountLinks();
    final memberAccounts = <String>{
      api.me!.id,
      for (final pid in members[groupId] ?? const <String>{})
        if (links[pid] != null) links[pid]!,
    };
    // 確保伺服器有呢個分類（圖示 API 要分類已存在）
    try {
      await api.putGroup(
        groupId,
        name: name,
        memberIds: memberAccounts.toList(),
        updatedAt: updatedAt,
      );
    } on ApiException catch (e) {
      // 已存在但較新／暫時失敗：仍然嘗試上傳圖示
      if (e.statusCode == 403) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
        return true; // 本機已存
      }
    }
    if (bytes == null) {
      await api.deleteGroupIcon(groupId);
      await repo.markGroupSynced(groupId, clearIconPending: true);
    } else {
      final up = await api.uploadGroupIcon(groupId, bytes);
      await repo.markGroupSynced(
        groupId,
        iconVersion: (up['iconVersion'] as num?)?.toInt(),
        clearIconPending: true,
      );
    }
    messenger.showSnackBar(
      SnackBar(content: Text(bytes == null ? '已移除圈子圖示' : '已更新圈子圖示')),
    );
  } on ApiException catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text('本機已存，上傳失敗：${e.message}')),
    );
  }
  return true;
}
