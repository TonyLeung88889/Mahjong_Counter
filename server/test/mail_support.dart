import 'package:mahjong_server/mail/mailer.dart';

/// 測試用：記低寄出嘅信，攞返驗證碼。
class CapturingMailer implements Mailer {
  CapturingMailer({this.configured = true, this.fail = false});
  @override
  final bool configured;

  /// true = 模擬寄唔到。
  bool fail;
  final sent = <OutgoingEmail>[];

  @override
  Future<void> send(OutgoingEmail email) async {
    if (fail) throw const MailerException('fail');
    sent.add(email);
  }

  /// 最近一封寄去 [to] 嘅驗證碼。
  String codeFor(String to) {
    final mail = sent.lastWhere((m) => m.to == to);
    return RegExp(r'\d{6}').firstMatch(mail.text)!.group(0)!;
  }

  int countTo(String to) => sent.where((m) => m.to == to).length;
}

/// 測試帳號嘅電郵。
String testEmail(String username) => '$username@example.com';
