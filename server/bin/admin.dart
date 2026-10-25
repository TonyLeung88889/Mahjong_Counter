// 管理員 CLI（喺伺服器／container 入面跑）：
//   dart run bin/admin.dart grant <用戶名>
//   dart run bin/admin.dart revoke <用戶名>
//   dart run bin/admin.dart list
//   dart run bin/admin.dart hash-password     （輸入密碼，唔會顯示；印出 Argon2id hash）
// Docker：docker compose exec api dart run bin/admin.dart grant <用戶名>
import 'dart:io';

import 'package:mahjong_server/admin/admin_accounts.dart';
import 'package:mahjong_server/auth/passwords.dart';
import 'package:mahjong_server/db.dart';

const _usage =
    '用法：dart run bin/admin.dart grant|revoke <用戶名> ｜ list ｜ hash-password';

String _readSecret(String prompt) {
  stdout.write(prompt);
  final tty = stdin.hasTerminal;
  if (tty) stdin.echoMode = false;
  try {
    return stdin.readLineSync() ?? '';
  } finally {
    if (tty) {
      stdin.echoMode = true;
      stdout.writeln();
    }
  }
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln(_usage);
    exit(64);
  }
  const hasher = Argon2idHasher();
  if (args.first == 'hash-password') {
    final a = _readSecret('密碼：');
    final b = _readSecret('再輸入一次：');
    if (a != b) {
      stderr.writeln('兩次唔同');
      exit(1);
    }
    if (a.length < minAdminPasswordLength) {
      stderr.writeln('最少 $minAdminPasswordLength 字');
      exit(1);
    }
    // 放入 .env 時用單引號包住（$ 唔會俾 docker compose 展開）
    stdout.writeln("ADMIN_PASSWORD_HASH='${hasher.hash(a)}'");
    return;
  }
  final path = Platform.environment['DB_PATH'] ?? 'data/server.sqlite';
  final db = openServerDb(path);
  final admins = AdminAccounts(db, hasher);
  try {
    switch (args) {
      case ['list']:
        for (final a in admins.list()) {
          stdout.writeln('${a.username}${a.verified ? '' : '（未驗證電郵：用唔到後台）'}');
        }
      case ['grant', final u]:
        if (!admins.grant(u)) {
          stderr.writeln('冇呢個用戶：$u');
          exit(1);
        }
        stdout.writeln('$u 已經係管理員（重新登入 App 就見到「管理後台」）');
      case ['revoke', final u]:
        if (!admins.revoke(u)) {
          stderr.writeln('冇呢個用戶：$u');
          exit(1);
        }
        stdout.writeln('$u 已經唔係管理員');
      default:
        stderr.writeln(_usage);
        exit(64);
    }
  } finally {
    db.dispose();
  }
}
