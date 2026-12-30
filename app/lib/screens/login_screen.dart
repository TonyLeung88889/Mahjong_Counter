import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  final _userFocus = FocusNode();
  bool _register = false;

  /// 記住我：預設開啟，支援系統密碼管理員（Google／Apple／Samsung Pass）自動儲存同生物辨識填入。
  bool _remember = true;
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
      if (r.remember) {
        _remember = true;
        if (_user.text.isEmpty && (r.username?.isNotEmpty ?? false)) {
          _user.text = r.username!;
        }
        if (_pass.text.isEmpty && (r.password?.isNotEmpty ?? false)) {
          _pass.text = r.password!;
        }
      }
    });
    // 進入登入頁時如帳號同密碼都未填，自動聚焦帳號欄以即刻觸發 Samsung Pass／系統密碼自動填入。
    if (!_register && _user.text.isEmpty && _pass.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_register && _user.text.isEmpty) {
          _userFocus.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _userFocus.dispose();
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

  static final _usernamePattern = RegExp(r'^[a-zA-Z0-9_]+$');
  static final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  String? _validateInput() {
    final id = _user.text.trim();
    final pass = _pass.text;
    if (_register) {
      if (id.length < 3) return '用戶名至少 3 字';
      if (!_usernamePattern.hasMatch(id)) return '用戶名只可以用英數同底線';
      final email = _email.text.trim();
      if (email.isEmpty) return '要填電郵';
      if (!_emailPattern.hasMatch(email)) return '電郵格式唔啱';
      if (pass.length < 4) return '密碼至少 4 字';
    } else {
      if (id.isEmpty) return '請輸入 Email 或用戶名';
      if (pass.isEmpty) return '請輸入密碼';
    }
    return null;
  }

  void _clearError(String _) {
    if (_error != null) setState(() => _error = null);
  }

  void _toggleMode() {
    setState(() {
      _register = !_register;
      _error = null;
      _pass.clear();
      // 由登入轉去註冊時，如果原本記住咗 Email 填喺第一格，自動搬去電郵格，
      // 避免誤將 Email 當用戶名提交（會觸發「用戶名只可以用英數同底線」）。
      if (_register && _user.text.contains('@')) {
        if (_email.text.trim().isEmpty) {
          _email.text = _user.text.trim();
        }
        _user.clear();
      }
    });
  }

  Future<void> _go() async {
    if (_busy) return;
    final validationError = _validateInput();
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _applyCustomServer();
      if (_register) {
        final username = _user.text.trim();
        final user = await widget.api.register(
          username: username,
          password: _pass.text,
          displayName: _name.text.trim(),
          email: _email.text.trim(),
        );
        await widget.api.setRemembered(
          _remember,
          username: username,
          password: _pass.text,
        );
        TextInput.finishAutofillContext(shouldSave: _remember);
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
          identifier: _user.text.trim(),
          password: _pass.text,
          remember: _remember,
        );
        TextInput.finishAutofillContext(shouldSave: _remember);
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
                '登入已過期或已在其他裝置登出，請重新登入。',
                style: TextStyle(color: AppColors.lacquer),
              ),
            ),
          const SizedBox(height: 12),
          PaperCard(
            child: AutofillGroup(
              key: ValueKey('autofill-$_register'),
              onDisposeAction: AutofillContextAction.cancel,
              child: Column(
                children: [
                  TextField(
                    key: const Key('login-identifier'),
                    controller: _user,
                    focusNode: _userFocus,
                    onChanged: _clearError,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: _register
                        ? TextInputType.text
                        : TextInputType.emailAddress,
                    autofillHints: _register
                        ? const [AutofillHints.newUsername]
                        : const [AutofillHints.username, AutofillHints.email],
                    decoration: InputDecoration(
                      labelText: _register ? '用戶名（顯示用 @）' : 'Email 或用戶名',
                      hintText: null,
                      helperText: _register ? '3 字以上，只限英文、數字同底線' : null,
                    ),
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  if (_register) ...[
                    TextField(
                      key: const Key('register-email'),
                      controller: _email,
                      onChanged: _clearError,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: '電郵'),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('register-display-name'),
                      controller: _name,
                      onChanged: _clearError,
                      autofillHints: const [AutofillHints.name],
                      decoration: const InputDecoration(labelText: '顯示名稱'),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    key: const Key('login-password'),
                    controller: _pass,
                    onChanged: _clearError,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: TextInputAction.done,
                    autofillHints: _register
                        ? const [AutofillHints.newPassword]
                        : const [AutofillHints.password],
                    decoration: const InputDecoration(labelText: '密碼'),
                    onSubmitted: (_) => _go(),
                  ),
                  const SizedBox(height: 4),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _remember,
                    title: const Text('記住我'),
                    subtitle: const Text(
                      '支援 Google 密碼管理員／Apple 密碼儲存，登入可用 Face ID／Touch ID／指紋自動填入',
                      style: TextStyle(fontSize: 12),
                    ),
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
          ),
          if (_error != null)
            Padding(
              key: const Key('login-error'),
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
            key: const Key('login-toggle-mode'),
            onPressed: _toggleMode,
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
