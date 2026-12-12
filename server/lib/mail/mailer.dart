/// 寄信：一個 interface，正式用 Resend API 或 SMTP；開發／測試用 log。
/// 冇設定就係 [UnconfiguredMailer]：伺服器唔會開未驗證嘅帳號（fail safe）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mailer/mailer.dart' as smtp;
import 'package:mailer/smtp_server.dart' as smtp;

import '../security/sanitizer.dart';

class OutgoingEmail {
  OutgoingEmail({
    required String to,
    required String subject,
    required this.text,
  })  : to = sanitizeEmailHeader(to),
        subject = sanitizeEmailHeader(subject);
  final String to;
  final String subject;
  final String text;
}

class MailerException implements Exception {
  const MailerException(this.message);
  final String message;
  @override
  String toString() => 'MailerException: $message';
}

abstract interface class Mailer {
  /// false = 未設定：唔可以寄驗證碼，註冊會回 503。
  bool get configured;

  /// 寄唔到就 throw [MailerException]。
  Future<void> send(OutgoingEmail email);
}

class UnconfiguredMailer implements Mailer {
  const UnconfiguredMailer();
  @override
  bool get configured => false;
  @override
  Future<void> send(OutgoingEmail email) async =>
      throw const MailerException('未設定寄信');
}

/// 開發用：將信（包括驗證碼）印出嚟，唔會真係寄。只可以用 MAIL_PROVIDER=log 開。
class LogMailer implements Mailer {
  LogMailer([this.out]);
  final IOSink? out;
  @override
  bool get configured => true;
  @override
  Future<void> send(OutgoingEmail email) async {
    (out ?? stdout).writeln('[mail] to=${email.to} ${email.subject}\n'
        '${email.text}');
  }
}

/// Resend（https://resend.com）HTTP API。
class ResendMailer implements Mailer {
  ResendMailer({required this.apiKey, required this.from, http.Client? client})
      : _client = client ?? http.Client();
  final String apiKey;
  final String from;
  final http.Client _client;

  static final _endpoint = Uri.parse('https://api.resend.com/emails');
  static const _timeout = Duration(seconds: 10);

  @override
  bool get configured => true;

  @override
  Future<void> send(OutgoingEmail email) async {
    final http.Response res;
    try {
      res = await _client
          .post(
            _endpoint,
            headers: {
              'authorization': 'Bearer $apiKey',
              'content-type': 'application/json',
            },
            body: jsonEncode({
              'from': from,
              'to': [email.to],
              'subject': email.subject,
              'text': email.text,
            }),
          )
          .timeout(_timeout);
    } catch (e) {
      throw MailerException('Resend 連唔到：${e.runtimeType}');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final snippet = res.body.length > 300
          ? '${res.body.substring(0, 300)}…'
          : res.body;
      throw MailerException(
        snippet.isEmpty
            ? 'Resend 回 ${res.statusCode}'
            : 'Resend 回 ${res.statusCode}: $snippet',
      );
    }
  }
}

/// SMTP（例如 Gmail App 密碼、Brevo、Resend SMTP）。
class SmtpMailer implements Mailer {
  SmtpMailer({
    required this.host,
    required this.port,
    required this.username,
    required this.password,
    required this.from,
    this.ssl = false,
  });
  final String host;
  final int port;
  final String username;
  final String password;
  final String from;

  /// true = 一連上就 TLS（465）；false = STARTTLS（587）。
  final bool ssl;

  @override
  bool get configured => true;

  @override
  Future<void> send(OutgoingEmail email) async {
    final server = smtp.SmtpServer(
      host,
      port: port,
      ssl: ssl,
      username: username,
      password: password,
    );
    final (name, address) = _splitFrom(from);
    final msg = smtp.Message()
      ..from = smtp.Address(address, name)
      ..recipients.add(email.to)
      ..subject = email.subject
      ..text = email.text;
    try {
      await smtp.send(msg, server, timeout: const Duration(seconds: 15));
    } on Exception catch (e) {
      throw MailerException('SMTP 寄唔到：${e.runtimeType}');
    }
  }

  /// `名 <a@b.com>` → (名, a@b.com)。
  static (String?, String) _splitFrom(String from) {
    final m = RegExp(r'^\s*(.*?)\s*<([^>]+)>\s*$').firstMatch(from);
    if (m == null) return (null, from.trim());
    final name = m.group(1)!;
    return (name.isEmpty ? null : name, m.group(2)!.trim());
  }
}

/// 驗證碼用途。
enum CodePurpose {
  verify('驗證電郵'),
  reset('重設密碼'),

  /// 驗證碼啱咗之後換到嘅一次性「設定新密碼」憑證（唔會寄出）。
  resetTicket('重設密碼');

  const CodePurpose(this.label);
  final String label;
}

/// 驗證碼信（純文字，冇連結，唔怕被當釣魚）。
OutgoingEmail codeEmail(
        String to, String code, CodePurpose purpose, Duration ttl) =>
    OutgoingEmail(
      to: to,
      subject: '麻雀發燒友 ${purpose.label}：$code',
      text: '你嘅${purpose.label}驗證碼：$code\n'
          '${ttl.inMinutes} 分鐘內有效。唔係你申請嘅話唔使理。',
    );
