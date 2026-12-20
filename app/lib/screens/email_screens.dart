import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/auth_errors.dart';
import '../net/api_client.dart';
import '../theme.dart';
import '../widgets/busy_button.dart';
import '../widgets/ui.dart';

/// 重寄驗證碼要等幾耐（同伺服器一致）。
const resendCooldown = Duration(seconds: 60);

/// 驗證碼幾多位。
const emailCodeLength = 6;

/// 網上功能之前：未有電郵就加，有等緊驗證嘅就入驗證碼。回 true = 驗證咗。
Future<bool> ensureVerifiedEmail(BuildContext context, ApiClient api) async {
  final me = api.me;
  if (me == null || me.emailVerified) return me != null;
  final pending = me.pendingEmail ?? me.email;
  final ok = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => pending == null
          ? AddEmailScreen(api: api)
          : EmailCodeScreen(api: api, email: pending),
    ),
  );
  return ok == true;
}

Widget _errorText(String? error) => error == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(error, style: const TextStyle(color: AppColors.lacquer)),
      );

/// 重寄冷卻倒數（秒）。
class _Cooldown {
  _Cooldown(this.onTick);
  final VoidCallback onTick;
  Timer? _timer;
  int left = 0;

  void start([int seconds = 0]) {
    left = seconds > 0 ? seconds : resendCooldown.inSeconds;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      left -= 1;
      if (left <= 0) t.cancel();
      onTick();
    });
    onTick();
  }

  void dispose() => _timer?.cancel();
}

/// 入電郵驗證碼（註冊後、加／改電郵後）。驗證咗 pop(true)。
class EmailCodeScreen extends StatefulWidget {
  const EmailCodeScreen({super.key, required this.api, required this.email});
  final ApiClient api;
  final String email;

  @override
  State<EmailCodeScreen> createState() => _EmailCodeScreenState();
}

class _EmailCodeScreenState extends State<EmailCodeScreen> {
  final _code = TextEditingController();
  late final _cooldown = _Cooldown(() {
    if (mounted) setState(() {});
  });
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cooldown.start(); // 啱啱寄咗
  }

  @override
  void dispose() {
    _code.dispose();
    _cooldown.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_busy) return; // 防連撳（包括鍵盤 Enter）
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.verifyEmail(_code.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = authErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    setState(() => _error = null);
    try {
      await widget.api.resendEmailCode();
      _cooldown.start();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = authErrorText(e));
      final wait = e.retryAfterSeconds;
      if (wait != null) _cooldown.start(wait);
    }
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _cooldown.left > 0;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('驗證電郵')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          PaperCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.email,
                  key: const Key('code-email'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                TextField(
                  key: const Key('email-code'),
                  controller: _code,
                  keyboardType: TextInputType.number,
                  maxLength: emailCodeLength,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '驗證碼',
                    helperText: '6 位數字驗證碼（10 分鐘內有效）',
                    counterText: '',
                  ),
                  onSubmitted: (_) => _verify(),
                ),
              ],
            ),
          ),
          _errorText(_error),
          const SizedBox(height: 16),
          BusyButton(
            key: const Key('verify-email'),
            busy: _busy,
            onPressed: _verify,
            label: const Text('驗證'),
          ),
          BusyButton(
            key: const Key('resend-code'),
            kind: BusyKind.text,
            busy: _busy,
            onPressed: waiting ? null : _resend,
            label: Text(waiting ? '重寄（${_cooldown.left}）' : '重寄'),
          ),
        ],
      ),
    );
  }
}

/// 加／改電郵：寄驗證碼去新地址，再入碼。驗證咗 pop(true)。
class AddEmailScreen extends StatefulWidget {
  const AddEmailScreen({super.key, required this.api});
  final ApiClient api;

  @override
  State<AddEmailScreen> createState() => _AddEmailScreenState();
}

class _AddEmailScreenState extends State<AddEmailScreen> {
  final _email = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final user = await widget.api.requestEmail(_email.text);
      if (!mounted) return;
      if (user.emailVerified &&
          user.pendingEmail == null &&
          user.email == _email.text.trim().toLowerCase()) {
        Navigator.of(context).pop(true);
        return;
      }
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => EmailCodeScreen(
            api: widget.api,
            email: user.pendingEmail ?? _email.text.trim(),
          ),
        ),
      );
      if (ok == true && mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = authErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.api.me?.email;
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text(current == null ? '加電郵' : '改電郵')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          PaperCard(
            child: TextField(
              key: const Key('new-email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofocus: true,
              decoration: const InputDecoration(labelText: '電郵'),
              onSubmitted: (_) => _send(),
            ),
          ),
          _errorText(_error),
          const SizedBox(height: 16),
          BusyButton(
            key: const Key('send-code'),
            busy: _busy,
            onPressed: _send,
            label: const Text('寄驗證碼'),
          ),
        ],
      ),
    );
  }
}

/// 忘記密碼：電郵 → 驗證碼 → 新密碼。完成就已登入，pop(true)。
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, required this.api, this.email = ''});
  final ApiClient api;
  final String email;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

enum _ResetStep { email, code, password }

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  late final _cooldown = _Cooldown(() {
    if (mounted) setState(() {});
  });
  _ResetStep _step = _ResetStep.email;
  String? _resetToken;
  bool _busy = false;
  String? _error;

  /// 同伺服器一致。
  static const minPasswordLength = 4;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _pass.dispose();
    _pass2.dispose();
    _cooldown.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = authErrorText(e));
      final wait = e.retryAfterSeconds;
      if (wait != null) _cooldown.start(wait);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() => _run(() async {
        await widget.api.forgotPassword(_email.text);
        _cooldown.start();
        if (mounted) setState(() => _step = _ResetStep.code);
      });

  Future<void> _checkCode() => _run(() async {
        _resetToken = await widget.api.verifyResetCode(_email.text, _code.text);
        if (mounted) setState(() => _step = _ResetStep.password);
      });

  Future<void> _setPassword() async {
    if (_pass.text.length < minPasswordLength) {
      setState(() => _error = '密碼至少 $minPasswordLength 字');
      return;
    }
    if (_pass.text != _pass2.text) {
      setState(() => _error = '兩次密碼唔一樣');
      return;
    }
    await _run(() async {
      await widget.api.resetPassword(
        email: _email.text,
        resetToken: _resetToken!,
        password: _pass.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _cooldown.left > 0;
    final fields = switch (_step) {
      _ResetStep.email => [
          TextField(
            key: const Key('reset-email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofocus: true,
            decoration: const InputDecoration(labelText: '電郵'),
            onSubmitted: (_) => _sendCode(),
          ),
        ],
      _ResetStep.code => [
          Text(_email.text.trim(),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          TextField(
            key: const Key('reset-code'),
            controller: _code,
            keyboardType: TextInputType.number,
            maxLength: emailCodeLength,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '驗證碼',
              helperText: '6 位數字驗證碼（10 分鐘內有效）',
              counterText: '',
            ),
            onSubmitted: (_) => _checkCode(),
          ),
        ],
      _ResetStep.password => [
          TextField(
            key: const Key('reset-pass'),
            controller: _pass,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: '新密碼'),
          ),
          TextField(
            key: const Key('reset-pass2'),
            controller: _pass2,
            obscureText: true,
            decoration: const InputDecoration(labelText: '再入一次'),
            onSubmitted: (_) => _setPassword(),
          ),
        ],
    };
    final (label, action) = switch (_step) {
      _ResetStep.email => ('寄驗證碼', _sendCode),
      _ResetStep.code => ('下一步', _checkCode),
      _ResetStep.password => ('設定新密碼', _setPassword),
    };
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: const Text('重設密碼')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          PaperCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: fields,
            ),
          ),
          _errorText(_error),
          const SizedBox(height: 16),
          BusyButton(
            key: const Key('reset-next'),
            busy: _busy,
            onPressed: action,
            label: Text(label),
          ),
          if (_step == _ResetStep.code)
            BusyButton(
              key: const Key('reset-resend'),
              kind: BusyKind.text,
              busy: _busy,
              onPressed: waiting ? null : _sendCode,
              label: Text(waiting ? '重寄（${_cooldown.left}）' : '重寄'),
            ),
        ],
      ),
    );
  }
}
