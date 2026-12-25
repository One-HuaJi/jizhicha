import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'auth/auth_shared.dart';
import 'teaching_plan_store.dart';

String? _loginKey(String studentId) => studentId.trim().isEmpty
    ? null
    : 'jizhicha.teaching.login.v1.${sha256.convert(utf8.encode(studentId.trim()))}';

// 账号预览与凭据分开读取。旧版只有一条含密码的 JSON，首次仍可一键使用，
// 但在用户点「继续验证」前只检查它是否存在，不打开原记录。
typedef _SavedAccount = ({String? username});
const _secure = FlutterSecureStorage();
const _storageWait = Duration(seconds: 5);

Future<_SavedAccount?> _preview(String key) =>
    TeachingStorageQueue.run(() async {
      if (!await _secure.containsKey(key: key)) return null;
      final raw = await _secure.read(key: '$key.name');
      if (raw == null) return (username: null);
      final data = jsonDecode(raw);
      if (data is Map && data.length == 1 && data['username'] is String) {
        final username = data['username'] as String;
        if (username.trim().isNotEmpty) return (username: username);
      }
      throw const FormatException();
    });

// 仅在已有凭据写入成功或用户明确授权读取之后调用，始终与凭据操作同队列。
Future<void> _writePreview(String key, String username) async {
  try {
    await _secure.write(
      key: '$key.name',
      value: jsonEncode({'username': username}),
    );
  } catch (_) {
    // 预览不可用时下次使用旧版入口，不能因此重复提交或丢弃已保存的凭据。
  }
}

String? _sessionHintKey(String studentId) => studentId.trim().isEmpty
    ? null
    : 'jizhicha.teaching.session.v1.${sha256.convert(utf8.encode(studentId.trim()))}';

/// 读取本地记录的登录态复用标记（仅作为开机/重进时的预判提示，实际会话仍以 WebView Cookie/Session 为准）。
Future<bool> hasTeachingSessionHint(String studentId) async {
  final key = _sessionHintKey(studentId);
  if (key == null) return false;
  try {
    final raw = await TeachingStorageQueue.run(
      () => const FlutterSecureStorage().read(key: key),
    );
    return raw == '1';
  } catch (_) {
    return false;
  }
}

/// 在登录成功离开登录页或登出/失效时更新会话复用标记。
Future<void> saveTeachingSessionHint(
  String studentId, {
  required bool active,
}) async {
  final key = _sessionHintKey(studentId);
  if (key == null) return;
  try {
    await TeachingStorageQueue.run(() {
      const storage = FlutterSecureStorage();
      return active
          ? storage.write(key: key, value: '1')
          : storage.delete(key: key);
    });
  } catch (_) {
    // 提示标记失败不阻塞主流程。
  }
}

/// 由用户点击「填入账号」触发；仅在已有明确保存的账号时跳过编辑弹层。
Future<bool> fillSavedTeachingLogin(
  String studentId,
  Future<void> Function(String username, String password) fill,
) async {
  final key = _loginKey(studentId);
  if (key == null) return false;
  final login = await _readLogin(key);
  if (login == null) return false;
  await fill(login.username, login.password);
  return true;
}

Future<_Login?> _readLogin(
  String? key, {
  String? displayedName,
  bool Function()? canRead,
}) async {
  if (key == null) return null;
  return TeachingStorageQueue.run(() async {
    if (canRead != null && !canRead()) throw StateError('授权已过期');
    final raw = await _secure.read(key: key);
    if (raw == null) return null;
    if (jsonDecode(raw) case {
      'username': String name,
      'password': String pass,
    } when name.trim().isNotEmpty && pass.isNotEmpty) {
      if (displayedName != name && (canRead == null || canRead())) {
        await _writePreview(key, name);
      }
      return (username: name, password: pass);
    }
    throw const FormatException();
  });
}

Future<void> showTeachingLogin(
  BuildContext context, {
  required String studentId,
  required Future<String?> Function(String username, String password) fill,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  enableDrag: false,
  showDragHandle: false,
  constraints: const BoxConstraints(maxWidth: 480),
  builder: (_) => _TeachingLogin(studentId.trim(), fill),
);

typedef _Login = ({String username, String password});

/// 自动展示当前学号对应的账号预览；点「继续验证」才读取密码。
class TeachingLoginPanel extends StatelessWidget {
  const TeachingLoginPanel({
    super.key,
    required this.studentId,
    required this.fill,
  });

  final String studentId;
  final Future<String?> Function(String, String) fill;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: _TeachingLogin(
        studentId.trim(),
        fill,
        panel: true,
        key: ValueKey(studentId.trim()),
      ),
    ),
  );
}

class _TeachingLogin extends StatefulWidget {
  const _TeachingLogin(
    this.studentId,
    this.fill, {
    super.key,
    this.panel = false,
  });

  final String studentId;
  final Future<String?> Function(String, String) fill;
  final bool panel;

  @override
  State<_TeachingLogin> createState() => _TeachingLoginState();
}

class _TeachingLoginState extends State<_TeachingLogin>
    with AuthVisibilityGuard<_TeachingLogin> {
  late final _key = _loginKey(widget.studentId);
  late final _username = TextEditingController(text: widget.studentId);
  final _password = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _remember = false;
  bool _editing = false;
  _SavedAccount? _saved;
  bool _loadFailed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loading = _key != null;
    if (_loading) _load();
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final key = _key;
    if (key == null) return;
    try {
      final saved = await _preview(key).timeout(_storageWait);
      if (!mounted) return;
      _saved = saved;
      if (saved != null) _password.clear();
      _editing = _remember = _loadFailed = false;
    } catch (_) {
      if (!mounted) return;
      _loadFailed = true;
      _error = '未能读取本机账号，请重新输入';
    }
    setState(() => _loading = false);
  }

  void _retryLoad() {
    if (_busy || _loading) return;
    FocusScope.of(context).unfocus();
    conceal();
    setState(() {
      _loading = true;
      _error = null;
    });
    _load();
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  // 超时只解除 UI 等待，不提前释放串行队列。操作尚未出队或尚未发给系统时，
  // 页面退出、账号切换、超时都必须撤销授权；已经交给系统的一步只能重新读取确认。
  Future<bool> _changeSaved(String key, {_Login? login}) async {
    var authorized = true;
    final deleting = login == null;
    void check() {
      if (!authorized || !_canFill) throw StateError('操作已过期');
    }

    try {
      await TeachingStorageQueue.run(() async {
        check();
        // 先撤下旧显示名，中断时宁可不显示，也不能误示其他账号。
        await _secure.delete(key: '$key.name');
        check();
        final value = login;
        if (value == null) {
          await _secure.delete(key: key);
        } else {
          await _secure.write(
            key: key,
            value: jsonEncode({
              'username': value.username,
              'password': value.password,
            }),
          );
          if (authorized && _canFill) await _writePreview(key, value.username);
        }
      }).timeout(_storageWait);
      return mounted;
    } on TimeoutException {
      if (mounted) {
        _loadFailed = true;
        _fail('${deleting ? '删除' : '保存'}超时，结果待核对，请重新读取');
      }
    } catch (_) {
      _fail(deleting ? '删除失败，请重试' : '保存失败，请重试或取消勾选');
    } finally {
      authorized = false;
      login = null;
    }
    return false;
  }

  Future<void> _delete() async {
    final key = _key;
    if (_busy || key == null) return;
    setState(() => _busy = true);
    if (!await _changeSaved(key) || !mounted) return;
    setState(() {
      _username.text = widget.studentId;
      _password.clear();
      _saved = null;
      _error = null;
      _busy = _editing = _remember = _loadFailed = false;
    });
  }

  Future<void> _fill() async {
    if (_busy || _loading) return;
    FocusScope.of(context).unfocus();
    conceal();
    setState(() {
      _busy = true;
      _error = null;
    });
    final _Login login;
    final preview = _saved;
    if (preview != null && !_editing) {
      var authorized = true;
      try {
        final current = await _readLogin(
          _key,
          displayedName: preview.username,
          canRead: () => authorized && _canFill,
        ).timeout(_storageWait);
        if (!mounted) return;
        _saved = current == null ? null : (username: current.username);
        if (current == null ||
            (preview.username != null &&
                current.username != preview.username)) {
          _fail('本机账号已变更，请重新确认');
          return;
        }
        login = current;
      } on FormatException {
        _saved = null;
        _fail('未能读取本机账号，请重新输入');
        return;
      } catch (_) {
        _fail('未能读取本机账号，请重试');
        return;
      } finally {
        // Future.timeout 不会取消排队任务。超时后不能凭上一次点击再取密码。
        authorized = false;
      }
    } else {
      login = (username: _username.text.trim(), password: _password.text);
      if (login.username.isEmpty || login.password.isEmpty) {
        _fail(login.username.isEmpty ? '请输入平台账号' : '请输入密码');
        return;
      }
      final key = _key;
      if (_remember && key != null) {
        if (!await _changeSaved(key, login: login) || !mounted) return;
        _password.clear();
        _saved = (username: login.username);
        _editing = _remember = _loadFailed = false;
      }
    }
    if (!mounted) return;
    if (!_canFill) {
      _fail('请返回登录页后重试');
      return;
    }
    try {
      final message = await widget.fill(login.username, login.password);
      if (message != null) {
        _fail(message);
      } else if (mounted && widget.panel) {
        _password.clear();
        setState(() => _busy = false);
      } else if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context);
      } else if (mounted) {
        setState(() => _busy = false);
      }
    } catch (_) {
      _fail('未能填入，请重试');
    }
  }

  bool get _canFill =>
      mounted &&
      ModalRoute.isCurrentOf(context) == true &&
      (WidgetsBinding.instance.lifecycleState == null ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final saved = _saved != null && !_editing;
    final panel = widget.panel;
    return PopScope<void>(
      canPop: !_busy,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            20 + (panel ? 0 : MediaQuery.viewInsetsOf(context).bottom),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (panel) ...[
                Center(
                  child: CircleAvatar(
                    radius: 32,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    child: const Icon(Icons.school_outlined, size: 32),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '湖南科技学院',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '教学质量管理平台',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
              ] else
                Row(
                  children: [
                    Expanded(
                      child: Text('湖南科技学院', style: theme.textTheme.titleLarge),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              const SizedBox(height: 12),
              if (_loading)
                const LinearProgressIndicator()
              else ...[
                if (saved) ...[
                  Text('平台账号', style: theme.textTheme.labelLarge),
                  Text(
                    _saved?.username ?? '已保存在本机',
                    style: theme.textTheme.titleMedium,
                  ),
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _username.text =
                                    _saved?.username ?? widget.studentId;
                                _password.clear();
                                _editing = true;
                                _remember = false;
                                _error = null;
                              }),
                        child: const Text('编辑'),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _delete,
                        child: const Text('删除'),
                      ),
                    ],
                  ),
                ] else ...[
                  AuthTextField(
                    controller: _username,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      labelText: '平台账号',
                      prefixIcon: panel
                          ? const Icon(Icons.badge_outlined)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  AuthTextField(
                    controller: _password,
                    enabled: !_busy,
                    obscureText: !panel || !showSensitiveValue,
                    keyboardType: TextInputType.visiblePassword,
                    decoration: InputDecoration(
                      labelText: '密码',
                      prefixIcon: panel ? const Icon(Icons.lock_outline) : null,
                      suffixIcon: panel
                          ? AuthPasswordVisibilityButton(
                              visible: showSensitiveValue,
                              onPressed: () {
                                if (!_busy) {
                                  setState(
                                    () => showSensitiveValue =
                                        !showSensitiveValue,
                                  );
                                }
                              },
                            )
                          : null,
                    ),
                  ),
                  if (_key != null)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('保存在本机'),
                      subtitle: _editing && !_remember
                          ? const Text('仅本次使用，原账号保留')
                          : null,
                      value: _remember,
                      onChanged: _busy
                          ? null
                          : (v) => setState(() {
                              _remember = v == true;
                              _error = null;
                            }),
                    ),
                ],
                if (_error != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy ? null : _fill,
                  child: Text(
                    _busy
                        ? '填入中…'
                        : panel
                        ? '继续验证'
                        : '填入登录页',
                  ),
                ),
                if (_editing)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            FocusScope.of(context).unfocus();
                            conceal();
                            setState(() {
                              _password.clear();
                              _editing = _remember = false;
                              _error = null;
                            });
                          },
                    child: const Text('取消编辑'),
                  ),
                if (_loadFailed)
                  TextButton(
                    onPressed: _busy ? null : _retryLoad,
                    child: const Text('重新读取'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
