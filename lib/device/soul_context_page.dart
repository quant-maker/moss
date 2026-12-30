import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../settings/kv_store.dart';
import '../ui/tokens.dart';
import 'soul_context_gateway.dart';
import 'soul_context_models.dart';
import 'soul_draft_panel.dart';

const String soulConversationArchiveKey = 'moss.soul.session.v1';

class SoulContextPage extends StatefulWidget {
  const SoulContextPage({super.key, this.gateway, this.onSoulDraft});

  final SoulContextGateway? gateway;
  final SoulLocalDraftGenerator? onSoulDraft;

  @override
  State<SoulContextPage> createState() => _SoulContextPageState();
}

class _SoulContextPageState extends State<SoulContextPage>
    with WidgetsBindingObserver {
  late final SoulContextGateway _gateway;
  final TextEditingController _name = TextEditingController();
  bool _supported = true;
  bool _granted = false;
  bool _consent = false;
  bool _busy = false;
  bool _capturing = false;
  int _remainingMillis = 0;
  int _latestNodes = 0;
  SoulContextSnapshot? _snapshot;
  SoulContextSnapshot? _stored;
  String _error = '';
  String _notice = '';
  int _draftClearRevision = 0;

  @override
  void initState() {
    super.initState();
    _gateway = widget.gateway ?? const SoulContextGateway();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshStatus());
    unawaited(_loadStored());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _name.dispose();
    // 关闭这个页面就结束当前采集。已由主人明确授权保存的内容仍可清空。
    unawaited(_service('stop').catchError((Object _) => <String, Object?>{}));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshStatus());
  }

  Future<Map<String, Object?>> _service(
    String method, {
    Map<String, Object?> arguments = const <String, Object?>{},
  }) async {
    try {
      return await _gateway.call(method, arguments: arguments);
    } catch (e) {
      return <String, Object?>{
        'ok': false,
        'error': '读取 SOUL 会话失败：$e',
        'nodes': <Object>[],
      };
    }
  }

  void _setBusy(bool value) {
    if (!mounted) return;
    setState(() => _busy = value);
  }

  bool _isCurrentCapture(SoulContextSnapshot snapshot) {
    final String requested = _name.text.trim();
    return snapshot.isReadable &&
        snapshot.nodes.isNotEmpty &&
        (requested.isEmpty || snapshot.expectedSession == requested);
  }

  Future<void> _refreshStatus() async {
    if (_busy) return;
    _setBusy(true);
    var readAfter = false;
    try {
      final Map<String, Object?> status = await _service('status');
      if (!mounted) return;
      final bool supported = status['supported'] != false;
      final bool granted = status['granted'] == true;
      readAfter = supported && granted && status['hasSnapshot'] == true;
      setState(() {
        _supported = supported;
        _granted = granted;
        _capturing = supported && granted && status['capturing'] == true;
        _remainingMillis = status['remainingMillis'] is num
            ? (status['remainingMillis'] as num).toInt()
            : 0;
        _latestNodes = readAfter && status['nodeCount'] is num
            ? (status['nodeCount'] as num).toInt()
            : 0;
        // 权限、会话活动状态或快照丢失时，不得把上一批节点留作当前可读。
        if (!readAfter) _snapshot = null;
        _error = (status['error'] ?? '').toString();
      });
    } finally {
      if (mounted) _setBusy(false);
    }
    if (mounted && readAfter) unawaited(_readSnapshot());
  }

  Future<void> _readSnapshot() async {
    if (!mounted || _busy) return;
    _setBusy(true);
    try {
      final Map<String, Object?> data = await _service('snapshot');
      if (!mounted) return;
      final SoulContextSnapshot snapshot = SoulContextSnapshot.fromMap(data);
      final bool current = _isCurrentCapture(snapshot);
      setState(() {
        _snapshot = current ? snapshot : null;
        _granted = snapshot.granted;
        _capturing = snapshot.capturing;
        _latestNodes = current ? snapshot.nodes.length : 0;
        _error = snapshot.error.isNotEmpty
            ? snapshot.error
            : (current ? '' : '这次读取没有匹配且仍可读的当前会话内容。');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _snapshot = null;
        _latestNodes = 0;
        _error = '$e';
      });
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<void> _loadStored() async {
    final String? raw = await KvStore.getString(soulConversationArchiveKey);
    if (!mounted || raw == null) return;
    try {
      final SoulContextSnapshot saved = SoulContextSnapshot.fromJson(
        jsonDecode(raw),
      );
      if (!mounted) return;
      // 存档可以展示，但必须与当前真实可读快照分开标识。
      setState(() => _stored = saved);
    } catch (e) {
      if (mounted) setState(() => _error = '之前保存的会话已损坏：$e');
    }
  }

  Future<void> _openSettings() async {
    if (_busy) return;
    _setBusy(true);
    try {
      final Map<String, Object?> result = await _service('settings');
      if (mounted && result['ok'] != true) {
        setState(() => _error = (result['error'] ?? '没能打开系统无障碍设置').toString());
      }
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<void> _arm() async {
    final String session = _name.text.trim();
    if (session.isEmpty) {
      setState(() => _error = '先填上这段会话在 SOUL 中显示的名字，避免读错对话。');
      return;
    }
    if (!_consent) {
      setState(() => _error = '请先确认只读取你选择的这段会话。');
      return;
    }
    if (_busy) return;
    setState(() {
      _busy = true;
      _snapshot = null;
      _latestNodes = 0;
      _error = '';
      _notice = '';
    });
    final Map<String, Object?> result = await _service(
      'arm',
      arguments: <String, Object?>{'session': session, 'consent': _consent},
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _granted = result['granted'] == true;
      _capturing = result['capturing'] == true;
      _remainingMillis = result['remainingMillis'] is num
          ? (result['remainingMillis'] as num).toInt()
          : 0;
      _error = (result['error'] ?? '').toString();
      _notice = (result['message'] ?? '').toString();
    });
  }

  Future<void> _save() async {
    if (_busy || !_granted) return;
    _setBusy(true);
    SoulContextSnapshot snapshot;
    try {
      snapshot = SoulContextSnapshot.fromMap(await _service('snapshot'));
    } catch (e) {
      if (mounted) {
        setState(() => _error = '$e');
        _setBusy(false);
      }
      return;
    }
    if (!mounted) return;
    if (!_isCurrentCapture(snapshot)) {
      setState(() {
        _snapshot = null;
        _latestNodes = 0;
        _error = '目前没有已经读到、可以保留的可见内容。';
      });
      _setBusy(false);
      return;
    }
    final SoulContextSnapshot? previous = _stored;
    if (mounted &&
        previous != null &&
        previous.expectedSession != snapshot.expectedSession) {
      final bool replace =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('替换本机保存的上一段会话？'),
              content: Text(
                '已保留的是「${previous.expectedSession}」。'
                '这次要保留的是「${snapshot.expectedSession}」。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('先留着上一段'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('替换本段'),
                ),
              ],
            ),
          ) ??
          false;
      if (!replace) {
        _setBusy(false);
        return;
      }
    }
    if (!mounted) return;
    final bool saved = await KvStore.setString(
      soulConversationArchiveKey,
      jsonEncode(snapshot.toMap()),
    );
    if (!mounted) return;
    _setBusy(false);
    if (!saved) {
      setState(() => _error = '这段会话没存进本机，只有当前页还能查看；不会假装存好了。');
      return;
    }
    setState(() {
      _stored = snapshot;
      _snapshot = snapshot;
      _latestNodes = snapshot.nodes.length;
      _notice = '已经把这批可见文字留在本机。可以用它继续起草；它不是全部聊天历史。';
    });
  }

  Future<void> _stopCapture() async {
    if (_busy) return;
    _setBusy(true);
    try {
      final Map<String, Object?> result = await _service('stop');
      if (!mounted) return;
      setState(() {
        if (result['ok'] == true) {
          _capturing = result['capturing'] == true;
          if (!_capturing) {
            _snapshot = null;
            _latestNodes = 0;
          }
          _notice = _capturing ? '' : '这次采集已停止。想读新的内容时请重新指定会话。';
        }
        _error = (result['error'] ?? '').toString();
      });
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  Future<void> _clear() async {
    if (_busy) return;
    _setBusy(true);
    // 点击当下就使旧生成失效；不要让慢原生清理给迟到结果留下写入窗口。
    setState(() => _draftClearRevision++);
    try {
      // 原生停止与原生快照清理是两步；本机 KvStore 也只删除 SOUL 专用键。
      final Map<String, Object?> stopped = await _service('stop');
      final Map<String, Object?> cleared = await _service('clear');
      await KvStore.remove(soulConversationArchiveKey);
      if (!mounted) return;
      final bool confirmed = stopped['ok'] == true && cleared['ok'] == true;
      setState(() {
        _snapshot = null;
        _stored = null;
        _latestNodes = 0;
        if (stopped['ok'] == true) _capturing = stopped['capturing'] == true;
        _name.clear();
        _notice = confirmed ? '已清掉这次读取与本机保存的这段会话。' : '';
        _error = confirmed
            ? ''
            : '${stopped['error'] ?? ''} ${cleared['error'] ?? ''}'.trim();
        if (!confirmed && _error.isEmpty) _error = '原生停止或清理没有得到确认。';
      });
    } finally {
      if (mounted) _setBusy(false);
    }
  }

  String _timeLabel(SoulContextSnapshot snapshot) {
    final int? at = snapshot.capturedAt;
    if (at == null) return '读取时间未知';
    return '读取时间：${DateTime.fromMillisecondsSinceEpoch(at).toLocal()}';
  }

  @override
  Widget build(BuildContext context) {
    final SoulContextSnapshot? current = _snapshot;
    final SoulContextSnapshot? display = current ?? _stored;
    final bool showingArchive = current == null && display != null;
    final List<SoulVisibleNode> nodes =
        display?.nodes ?? const <SoulVisibleNode>[];
    return Scaffold(
      appBar: AppBar(title: const Text('SOUL 会话上下文 · 试用')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '不是把整段历史交出来，而是你在 SOUL 里选好一段会话，'
                '再允许这一次读取真实可见内容。',
                style: AppType.body,
              ),
              const SizedBox(height: AppSpacing.s),
              Text(
                '这需要 SOUL 的无障碍权限，和普通通知读取不同。'
                '仅限 cn.soulapp.android，读取最多持续 60 秒，不自动点击或发送。'
                '先打开目标会话，再点其中一条消息或可见内容才开始读取；'
                '不是会话名匹配就整页都读。',
                style: AppType.caption.copyWith(color: AppPalette.text2),
              ),
              const SizedBox(height: AppSpacing.s),
              Text(
                _supported
                    ? (_granted ? '已允许 SOUL 会话读取' : '还没有开启 SOUL 的无障碍读取权限')
                    : '当前平台不支持安卓 SOUL 界面读取',
                key: const ValueKey('soul-permission'),
                style: AppType.caption.copyWith(color: AppPalette.text2),
              ),
              if (!_granted) ...[
                const SizedBox(height: AppSpacing.s),
                OutlinedButton.icon(
                  key: const ValueKey('soul-open-settings'),
                  onPressed: _busy ? null : _openSettings,
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('去系统开启 SOUL 会话读取'),
                ),
              ],
              const SizedBox(height: AppSpacing.m),
              TextField(
                key: const ValueKey('soul-session-name'),
                controller: _name,
                enabled: !_busy,
                onChanged: (_) {
                  if (_snapshot != null &&
                      _snapshot!.expectedSession != _name.text.trim()) {
                    setState(() {
                      _snapshot = null;
                      _latestNodes = 0;
                    });
                  }
                },
                maxLength: 160,
                decoration: const InputDecoration(
                  labelText: '这段会话在 SOUL 里显示的名字',
                  hintText: '例如：小周（不是整段聊天记录）',
                ),
              ),
              CheckboxListTile(
                key: const ValueKey('soul-consent'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  '我确认只授权读取这一段；知道屏幕看不到的历史和附件内容仍未知。',
                  style: AppType.caption,
                ),
                value: _consent,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _consent = value ?? false),
              ),
              Wrap(
                spacing: AppSpacing.s,
                runSpacing: AppSpacing.s,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('soul-arm'),
                    onPressed: _busy || !_granted ? null : _arm,
                    icon: const Icon(Icons.chat_outlined),
                    label: const Text('打开 SOUL，点一条内容'),
                  ),
                  if (_capturing)
                    OutlinedButton(
                      key: const ValueKey('soul-stop'),
                      onPressed: _busy ? null : _stopCapture,
                      child: const Text('停止这次读取'),
                    ),
                  OutlinedButton(
                    key: const ValueKey('soul-read'),
                    onPressed: _busy ? null : _readSnapshot,
                    child: const Text('看看读到了什么'),
                  ),
                ],
              ),
              if (_capturing) ...[
                const SizedBox(height: AppSpacing.s),
                Text(
                  '本次读取剩余 ${_remainingMillis ~/ 1000} 秒；到期自动停止，不扫整台手机。',
                  style: AppType.caption.copyWith(color: AppPalette.text2),
                ),
              ],
              if (_latestNodes > 0) ...[
                const SizedBox(height: AppSpacing.s),
                Text(
                  '有 $_latestNodes 个可见界面节点；这不等于有这么多条消息。',
                  style: AppType.caption.copyWith(color: AppPalette.text2),
                ),
              ],
              if (display != null) ...[
                const SizedBox(height: AppSpacing.m),
                SelectableText(_timeLabel(display), style: AppType.caption),
                const SizedBox(height: AppSpacing.s),
                Text(
                  showingArchive
                      ? '这是主人之前明确保存的本机旧存档，不是当前 SOUL 可见内容；不能据此宣称仍在读取。'
                      : '这只是当前可见部分。发言身份保留未知；附件只记录提示，不冒充读取了原图或录音。',
                  key: ValueKey(
                    showingArchive
                        ? 'soul-archive-warning'
                        : 'soul-source-warning',
                  ),
                  style: AppType.caption.copyWith(color: AppPalette.text2),
                ),
                const SizedBox(height: AppSpacing.s),
                SizedBox(
                  height: 310,
                  child: ListView.builder(
                    key: const ValueKey('soul-preview-list'),
                    itemCount: nodes.length,
                    itemBuilder: (context, index) {
                      final SoulVisibleNode node = nodes[index];
                      return Card(
                        color: node.kind == SoulVisibleNode.kindAttachmentHint
                            ? AppPalette.surfaceHi
                            : AppPalette.surfaceAlt,
                        child: ListTile(
                          dense: true,
                          title: SelectableText(node.text),
                          subtitle: Text('${node.kind} · ${node.target}'),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.s),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: [
                    if (!showingArchive)
                      OutlinedButton.icon(
                        key: const ValueKey('soul-save'),
                        onPressed: _busy ? null : _save,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('把可见内容保留在本机'),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('soul-clear'),
                      onPressed: _busy ? null : _clear,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('清掉这段读取'),
                    ),
                  ],
                ),
              ],
              SoulDraftPanel(
                key: const ValueKey('soul-draft-panel'),
                snapshot: display,
                isArchivedOwnerSaved: showingArchive,
                clearRevision: _draftClearRevision,
                interactionEnabled: !_busy,
                generate: widget.onSoulDraft ?? defaultSoulLocalDraftGenerator,
              ),
              if (_notice.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.s),
                Text(
                  _notice,
                  style: AppType.caption.copyWith(color: AppPalette.primary),
                ),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.s),
                Text(
                  _error,
                  key: const ValueKey('soul-error'),
                  style: AppType.caption.copyWith(color: AppPalette.danger),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
