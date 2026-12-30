/// 管理後台嘅 client。權限全部喺伺服器查；呢度只係包住 /admin/* 請求，
/// 遇到 REAUTH_REQUIRED 就問密碼、再驗證、再試一次。
library;

import 'dart:typed_data';

import '../net/api_client.dart';

/// 寫入 SQL 要打嘅確認字（同伺服器一樣）。
const adminSqlConfirmText = '執行';

/// 傳送層（方便測試換假嘅）。
abstract interface class AdminBackend {
  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
  });
  Future<Uint8List> download(String path);
}

class ApiAdminBackend implements AdminBackend {
  ApiAdminBackend(this.api);
  final ApiClient api;

  @override
  Future<Map<String, dynamic>> request(String method, String path,
          {Map<String, dynamic>? body, Map<String, String>? query}) =>
      api.admin(method, path, body: body, query: query);

  @override
  Future<Uint8List> download(String path) => api.adminDownload(path);
}

/// 問管理員密碼；null = 取消。
typedef AskPassword = Future<String?> Function();

class AdminReauthCanceled implements Exception {
  const AdminReauthCanceled();
}

class AdminService {
  AdminService(this.backend, {required this.askPassword});
  final AdminBackend backend;

  /// 由畫面提供（彈密碼框）。
  AskPassword askPassword;

  static bool _needsReauth(Object e) =>
      e is ApiException && e.code == 'REAUTH_REQUIRED';

  Future<T> _withReauth<T>(Future<T> Function() run) async {
    try {
      return await run();
    } catch (e) {
      if (!_needsReauth(e)) rethrow;
    }
    while (true) {
      final pw = await askPassword();
      if (pw == null) throw const AdminReauthCanceled();
      try {
        await backend.request('POST', '/admin/reauth', body: {'password': pw});
        break;
      } on ApiException catch (e) {
        if (e.statusCode != 401) rethrow;
      }
    }
    return run();
  }

  Future<Map<String, dynamic>> _get(String path, [Map<String, String>? q]) =>
      backend.request('GET', path, query: q);

  Future<Map<String, dynamic>> _do(String method, String path,
          {Map<String, dynamic>? body, Map<String, String>? query}) =>
      _withReauth(
          () => backend.request(method, path, body: body, query: query));

  String _e(String s) => Uri.encodeComponent(s);

  // 總覽與系統設定
  Future<Map<String, dynamic>> overview() => _get('/admin/overview');
  Future<bool> setPremiumRequired(bool required) async =>
      (await _do('POST', '/admin/settings/premium-required',
              body: {'required': required}))['premiumRequired'] ==
          true;

  // 用戶
  Future<List<Map<String, dynamic>>> users(
          {String q = '', int offset = 0}) async =>
      _list(await _get('/admin/users', {'q': q, 'offset': '$offset'}), 'users');
  Future<Map<String, dynamic>> user(String id) =>
      _get('/admin/users/${_e(id)}');
  Future<Map<String, dynamic>> setPremium(String id,
          {required bool grant, DateTime? expiresAt}) =>
      _do('POST', '/admin/users/${_e(id)}/premium', body: {
        'grant': grant,
        if (expiresAt != null) 'expiresAt': expiresAt.millisecondsSinceEpoch,
      });
  Future<void> verifyEmail(String id) =>
      _do('POST', '/admin/users/${_e(id)}/verify-email');
  Future<void> logoutAll(String id) =>
      _do('POST', '/admin/users/${_e(id)}/logout-all');
  Future<void> sendPasswordReset(String id) =>
      _do('POST', '/admin/users/${_e(id)}/reset-password');
  Future<void> setDisabled(String id, bool disabled) =>
      _do('POST', '/admin/users/${_e(id)}/disable',
          body: {'disabled': disabled});
  Future<void> deleteUser(String id) => _do('DELETE', '/admin/users/${_e(id)}');

  // 牌局
  Future<List<Map<String, dynamic>>> sessions(
          {String? status, String q = '', int offset = 0}) async =>
      _list(
          await _get('/admin/sessions', {
            if (status != null) 'status': status,
            'q': q,
            'offset': '$offset',
          }),
          'sessions');
  Future<Map<String, dynamic>> session(String id) =>
      _get('/admin/sessions/${_e(id)}');
  Future<void> deleteSession(String id) =>
      _do('DELETE', '/admin/sessions/${_e(id)}');
  Future<void> releaseLock(String id) =>
      _do('POST', '/admin/sessions/${_e(id)}/release-lock');

  // 圈子
  Future<List<Map<String, dynamic>>> groups(
          {String? status, String q = '', int offset = 0}) async =>
      _list(
          await _get('/admin/groups', {
            if (status != null) 'status': status,
            'q': q,
            'offset': '$offset',
          }),
          'groups');
  Future<Map<String, dynamic>> group(String id) =>
      _get('/admin/groups/${_e(id)}');
  Future<Map<String, dynamic>> updateGroup(
    String id, {
    String? name,
    String? ownerId,
    List<String>? memberIds,
    Object? rulesJson,
    bool clearRules = false,
  }) {
    final body = <String, dynamic>{
      if (name != null) 'name': name,
      if (ownerId != null) 'ownerId': ownerId,
      if (memberIds != null) 'memberIds': memberIds,
      if (clearRules) 'rulesJson': null,
      if (!clearRules && rulesJson != null) 'rulesJson': rulesJson,
    };
    return _do('PATCH', '/admin/groups/${_e(id)}', body: body);
  }

  Future<void> deleteGroup(String id) =>
      _do('DELETE', '/admin/groups/${_e(id)}');

  // Premium／訂閱
  Future<List<Map<String, dynamic>>> entitlements(
          {String? source, int? expiringDays}) async =>
      _list(
          await _get('/admin/entitlements', {
            if (source != null) 'source': source,
            if (expiringDays != null) 'expiringDays': '$expiringDays',
          }),
          'entitlements');

  Future<({bool? premiumRequired, List<Map<String, dynamic>> items})>
      entitlementsWithSettings({String? source, int? expiringDays}) async {
    final j = await _get('/admin/entitlements', {
      if (source != null) 'source': source,
      if (expiringDays != null) 'expiringDays': '$expiringDays',
    });
    return (
      premiumRequired: j['premiumRequired'] as bool?,
      items: _list(j, 'entitlements'),
    );
  }

  // 資料庫
  Future<List<Map<String, dynamic>>> tables() async =>
      _list(await _get('/admin/db/tables'), 'tables');
  Future<Map<String, dynamic>> rows(String table,
          {int offset = 0, String q = ''}) =>
      _get('/admin/db/tables/${_e(table)}/rows',
          {'offset': '$offset', if (q.isNotEmpty) 'q': q});
  Future<Map<String, dynamic>> row(String table, int rowid) async =>
      (await _get('/admin/db/tables/${_e(table)}/rows/$rowid'))['row']
          as Map<String, dynamic>;
  Future<Map<String, dynamic>> updateRow(
          String table, int rowid, Map<String, Object?> values) async =>
      (await _do('PATCH', '/admin/db/tables/${_e(table)}/rows/$rowid',
              body: {'confirm': true, 'values': values}))['row']
          as Map<String, dynamic>;
  Future<void> deleteRow(String table, int rowid) =>
      _do('DELETE', '/admin/db/tables/${_e(table)}/rows/$rowid',
          query: {'confirm': 'true'});
  Future<Map<String, dynamic>> query(String sql) =>
      backend.request('POST', '/admin/db/query', body: {'sql': sql});
  Future<Map<String, dynamic>> execute(String sql, String confirm) =>
      _do('POST', '/admin/db/execute', body: {'sql': sql, 'confirm': confirm});
  Future<List<Map<String, dynamic>>> backups() async =>
      _list(await _get('/admin/backups'), 'backups');
  Future<String> createBackup() async =>
      (await backend.request('POST', '/admin/backups'))['backup'] as String;
  Future<Uint8List> downloadBackup(String name) =>
      _withReauth(() => backend.download('/admin/backups/${_e(name)}'));

  // 紀錄
  Future<List<Map<String, dynamic>>> audit(
          {int offset = 0, String q = ''}) async =>
      _list(
          await _get(
              '/admin/audit', {'offset': '$offset', if (q.isNotEmpty) 'q': q}),
          'entries');

  static List<Map<String, dynamic>> _list(Map<String, dynamic> j, String k) =>
      [for (final x in (j[k] as List? ?? const [])) x as Map<String, dynamic>];
}
