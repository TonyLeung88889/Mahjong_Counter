import 'package:flutter/material.dart';

import '../auth/auth_errors.dart';
import '../auth/social_sign_in.dart';
import '../net/api_client.dart';
import '../theme.dart';
import '../widgets/busy_button.dart';
import '../widgets/server_picker.dart';
import '../widgets/ui.dart';
import 'email_screens.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.api,
    required this.onDone,
    this.social,
  });
  final ApiClient api;
  final VoidCallback onDone;

  /// Google／Apple 登入（null = 用手機平台嘅）。
  final SocialSignIn? social;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _url = TextEditingController();
  bool _register = false;

  /// 記住我：剔咗就喺加密存放記低帳號密碼，登出後再開會自動填返。
  bool _remember = false;
  bool _busy = false;
  String? _error;
  late final SocialSignIn _social = widget.social ?? PlatformSocialSignIn();

  @override
  void initState() {
    super.initState();
    _url.text = widget.api.baseUrl;
    _loadRemembered();
  }

  Future<void> _loadRemembered() async {
    final r = await widget.api.rememberedLogin();
    if (!mounted) return;
    setState(() {
      _remember = r.remember;
      if (r.remember) {
        _user.text = r.username ?? '';
        _pass.text = r.password ?? '';
      }
    });
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _name.dispose();
    _email.dispose();
    _url.dispose();
    super.dispose();
  }

  /// Debug 先可以自訂伺服器；release 固定用內置網址。
  Future<void> _applyCustomServer() async {
    if (widget.api.server.allowCustom) {
      await widget.api.setBaseUrl(_url.text.trim());
    }
  }

  Future<void> _go() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _applyCustomServer();
      if (_register) {
        final user = await widget.api.register(
          username: _user.text,
          password: _pass.text,
          displayName: _name.text,
          email: _email.text,
        );
        await widget.api.setRemembered(
          _remember,
          username: _user.text,
          password: _pass.text,
        );
        if (!mounted) return;
        // 註冊完即刻入驗證碼（唔驗證都可以先用本機）
        await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => EmailCodeScreen(
              api: widget.api,
              email: user.pendingEmail ?? _email.text.trim(),
            ),
          ),
        );
      } else {
        await widget.api.login(
          identifier: _user.text,
          password: _pass.text,
          remember: _remember,
        );
        // 舊帳號未有電郵：先加電郵驗證（可以返回，本機照用）
        if (mounted && widget.api.needsEmailVerification) {
          await ensureVerifiedEmail(context, widget.api);
        }
      }
      widget.onDone();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = authErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() async {
    await _applyCustomServer();
    if (!mounted) return;
    final typed = _user.text.trim();
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ForgotPasswordScreen(
          api: widget.api,
          email: typed.contains('@') ? typed : '',
        ),
      ),
    );
    if (ok == true) widget.onDone();
  }

  /// 用 Google／Apple 登入：冇帳號會用供應商電郵開新帳號；電郵已經有帳號
  /// 就唔開（409），要先用密碼登入嗰個帳號，再喺「帳號」連結。
  Future<void> _goSocial(String provider) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _applyCustomServer();
      final cred = provider == 'google'
          ? await _social.google()
          : await _social.apple(widget.api.baseUrl);
      if (cred == null) return;
      await widget.api.loginWithProvider(cred);
      widget.onDone();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = socialConflictText(e));
    } catch (_) {
      if (mounted) setState(() => _error = '登入失敗');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url =
        widget.api.server.allowCustom ? _url.text.trim() : widget.api.baseUrl;
    final hasUrl = url.isNotEmpty;
    final google = hasUrl && _social.googleAvailable;
    final apple = hasUrl && _social.appleAvailable(url);
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: AppBar(title: Text(_register ? '註冊' : '登入')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          if (widget.api.server.allowCustom)
            PaperCard(
              child: ServerPicker(
                controller: _url,
                api: widget.api,
                onChanged: () => setState(() {}),
              ),
            ),
          if (widget.api.sessionExpired)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                '登入已過期（超過 90 日冇用），請重新登入。',
                style: TextStyle(color: AppColors.lacquer),
              ),
            ),
          const SizedBox(height: 12),
          PaperCard(
            child: Column(
              children: [
                TextField(
                  key: const Key('login-identifier'),
                  controller: _user,
                  keyboardType: _register
                      ? TextInputType.text
                      : TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: _register ? '用戶名（顯示用 @）' : 'Email',
                  ),
                  textInputAction: TextInputAction.next,
                ),
                if (_register) ...[
                  TextField(
                    key: const Key('register-email'),
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: '電郵'),
                    textInputAction: TextInputAction.next,
                  ),
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: '顯示名稱'),
                  ),
                ],
                TextField(
                  controller: _pass,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: '密碼'),
                  onSubmitted: (_) => _go(),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _remember,
                  title: const Text('記住我'),
                  onChanged: (v) async {
                    final on = v ?? false;
                    setState(() => _remember = on);
                    // 唔剔即刻清走已記低嘅資料
                    if (!on) await widget.api.setRemembered(false);
                  },
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: const TextStyle(color: AppColors.lacquer),
              ),
            ),
          const SizedBox(height: 16),
          BusyButton(
            key: const Key('login-submit'),
            busy: _busy,
            onPressed: _go,
            label: Text(_register ? '建立帳號' : '登入'),
          ),
          TextButton(
            onPressed: () => setState(() => _register = !_register),
            child: Text(_register ? '已有帳號？去登入' : '未有帳號？去註冊'),
          ),
          if (!_register && hasUrl)
            TextButton(
              key: const Key('forgot-password'),
              onPressed: _busy ? null : _forgot,
              child: const Text('忘記密碼'),
            ),
          if (google || apple) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(child: Divider()),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: Text('或者'),
                  ),
                  Expanded(child: Divider()),
                ],
              ),
            ),
            if (apple)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: BusyButton(
                  key: const Key('login-apple'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                  ),
                  busy: _busy,
                  onPressed: () => _goSocial('apple'),
                  icon: const Icon(Icons.apple),
                  label: const Text('用 Apple 登入'),
                ),
              ),
            if (google)
              BusyButton(
                key: const Key('login-google'),
                kind: BusyKind.outlined,
                haptic: true,
                busy: _busy,
                onPressed: () => _goSocial('google'),
                icon: const Icon(Icons.g_mobiledata, size: 28),
                label: const Text('用 Google 登入'),
              ),
          ],
        ],
      ),
    );
  }
}
