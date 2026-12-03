import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf_io.dart' as io;

import 'package:mahjong_server/admin/admin_accounts.dart';
import 'package:mahjong_server/api.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/config.dart';
import 'package:mahjong_server/db.dart';
import 'package:mahjong_server/env_file.dart';

const _pruneEvery = Duration(hours: 6);

void _attachSignal(HttpServer server) {
  ProcessSignal.sigint.watch().listen((_) async {
    await server.close(force: true);
    exit(0);
  });
}

/// 讀 ENV_FILE（預設 server/.env）：密鑰只放伺服器，唔好入 App、唔好入 git。
Map<String, String> _loadEnv() {
  final path = Platform.environment['ENV_FILE'] ?? '.env';
  final f = File(path);
  if (!f.existsSync()) return Platform.environment;
  final mode = f.statSync().mode;
  if (mode & 0x3F != 0) {
    stderr.writeln('警告：$path 其他人讀得到，請 chmod 600 $path');
  }
  return mergeEnv(Platform.environment, parseEnvFile(f.readAsStringSync()));
}

Future<void> main(List<String> args) async {
  final env = _loadEnv();
  final port = int.tryParse(env['PORT'] ?? '') ?? 8787;
  final dbPath = env['DB_PATH'] ?? 'data/server.sqlite';
  final db = openServerDb(dbPath);
  final avatarDir = env['AVATAR_DIR'] ?? '${File(dbPath).parent.path}/avatars';
  final config = ServerConfig.fromEnv(env);
  for (final m in config.missing) {
    stdout.writeln('未設定：$m');
  }
  if (config.production) {
    for (final w in config.productionWarnings) {
      stdout.writeln('提示：$w');
    }
  }
  stdout.writeln(config.requirePremium
      ? 'REQUIRE_PREMIUM=true：記分、牌局、流水、找數、統計全部免費；'
          '好友、雲端同步、即時睇牌局、頭像同步先要 Premium（管理員開通或者 Android 訂閱）'
      : 'REQUIRE_PREMIUM=false：全部功能免費（所有人當 Premium）');
  if (config.production && config.productionProblems.isNotEmpty) {
    for (final p in config.productionProblems) {
      stderr.writeln('正式環境缺：$p');
    }
    stderr.writeln('APP_ENV=production：設定唔齊，唔啟動。');
    exit(78); // EX_CONFIG
  }
  // 管理員：按 .env 確保帳號存在（唔會印密碼）
  try {
    for (final n in AdminAccounts(db, const Argon2idHasher())
        .ensureFromEnv(config.admin, production: config.production)) {
      stdout.writeln(n);
    }
  } on AdminConfigError catch (e) {
    stderr.writeln('管理員設定：${e.message}');
    exit(78); // EX_CONFIG
  }
  // 網頁版：WEB_DIR，預設 server/web（Docker 入面 /app/server/web）
  final webDir = Directory(env['WEB_DIR'] ?? 'web');
  stdout.writeln(webDir.existsSync()
      ? '網頁版：/app（${webDir.path}）'
      : '網頁版未裝（冇 ${webDir.path}）');
  final api = Api(
    db,
    webDir: webDir,
    dbPath: dbPath,
    avatarDir: avatarDir,
    googleIds: config.googleIds,
    appleIds: config.appleIds,
    playStore: config.playStore,
    appStore: config.appStore,
    requirePremium: config.requirePremium,
    premiumTestUsers: config.premiumTestUsers,
    rtdnPushToken: config.rtdnPushToken,
    androidPackage: config.androidPackage,
    mailer: config.mailer,
    rtdnAuth: config.rtdnAuth,
    pushSender: config.pushSender,
  );
  // 清走舊嘅防濫用紀錄同過期驗證碼
  Timer.periodic(_pruneEvery, (_) {
    api.rateLimiter.prune();
    api.emailCodes.prune();
  });
  final server = await io.serve(api.handler, InternetAddress.anyIPv4, port);
  stdout.writeln('麻雀伺服器 http://${server.address.address}:${server.port}');
  _attachSignal(server);
}
