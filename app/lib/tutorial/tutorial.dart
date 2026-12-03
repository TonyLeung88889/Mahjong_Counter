import 'package:flutter/material.dart';

import '../data/game_repository.dart';
import 'tutorial_screen.dart';

/// 見過呢版完整教學就唔會自動再彈；「教學」掣仍可重開。
/// 大改內容時可改 key（例如 v2）令舊用戶再睇一次。
const tutorialSeenKey = 'tutorial_seen_v1';

/// 測試用：停自動彈（避免 widget test 卡喺 post-frame sqflite）。
bool suppressAutoTutorial = false;

Future<bool> hasSeenTutorial(GameRepository repo) async =>
    (await repo.getKv(tutorialSeenKey)) == '1';

Future<void> markTutorialSeen(GameRepository repo) =>
    repo.setKv(tutorialSeenKey, '1');

Future<void> openTutorial(
  BuildContext context, {
  required GameRepository repo,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => TutorialScreen(
        onFinished: () async {
          await markTutorialSeen(repo);
          if (context.mounted) Navigator.of(context).pop();
        },
      ),
    ),
  );
  // 任何方式離開（完成／跳過／系統返回）都當睇過，避免每次返主頁再彈。
  await markTutorialSeen(repo);
}

Future<void> maybeShowTutorialOnFirstRun(
  BuildContext context, {
  required GameRepository repo,
}) async {
  if (suppressAutoTutorial) return;
  if (!context.mounted) return;
  if (await hasSeenTutorial(repo)) return;
  if (!context.mounted) return;
  // 一決定要自動彈就先寫 seen——就算中途 refresh／殺 App，都唔會每次再開。
  await markTutorialSeen(repo);
  if (!context.mounted) return;
  await openTutorial(context, repo: repo);
}
