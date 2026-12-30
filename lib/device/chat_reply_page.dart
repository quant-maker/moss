import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/tokens.dart';
import 'chat_reply.dart';
import 'reply_engine_preference.dart';
import 'soul_context_page.dart';
import 'soul_draft_panel.dart';

typedef ReplyEngineChanged = Future<void> Function(ReplyEngineKind kind);

/// 只留下可直接发送的正文，不留下「以下是回复」等元话。
String cleanReplyDraft(String raw) {
  var text = raw
      .trim()
      .replaceFirst(RegExp(r'^```(?:text|markdown)?\s*'), '')
      .replaceFirst(RegExp(r'\s*```$'), '')
      .trim();
  text = text.replaceFirst(RegExp(r'^(?:回复|草稿)(?:如下)?[：:]\s*'), '');
  if (text.startsWith('"') && text.endsWith('"') && text.length > 1) {
    text = text.substring(1, text.length - 1).trim();
  }
  return text.length > 4000 ? text.substring(0, 4000) : text;
}

typedef ChatDraftGenerator =
    Future<String> Function(ChatReplyMessage message, String instruction);

/// 主人自己选哪条、决定怎么回；模型只起草，不能自己发送。
class ChatReplyPage extends StatefulWidget {
  const ChatReplyPage({
    super.key,
    required this.gateway,
    required this.onDraft,
    this.initialEngine = ReplyEngineKind.online,
    this.onSoulDraft,
    this.onEngineChanged = ReplyEnginePreference.write,
  });

  final ChatReplyGateway gateway;
  final ChatDraftGenerator onDraft;
  final ReplyEngineKind initialEngine;
  final SoulLocalDraftGenerator? onSoulDraft;
  final ReplyEngineChanged onEngineChanged;

  @override
  State<ChatReplyPage> createState() => _ChatReplyPageState();
}

class _ChatReplyPageState extends State<ChatReplyPage>
    with WidgetsBindingObserver {
  ChatReplySnapshot? _snapshot;
  ChatReplyMessage? _selected;
  final TextEditingController _instruction = TextEditingController();
  final TextEditingController _draft = TextEditingController();
  int? _compositionAt;
  String _compositionBody = '';
  bool _refreshing = false;
  bool _drafting = false;
  bool _sending = false;
  String _error = '';
  String _notice = '';
  late ReplyEngineKind _engine;
  // MNN no longer contributes model, preparation or native-library state.
  Timer? _timer;
  int _draftGenerationSerial = 0;
  @override
  void initState() {
    super.initState();
    _engine = widget.initialEngine;
    // legacyMnnRemoved is inert: opening this page triggers no prepare or HTTP.
    WidgetsBinding.instance.addObserver(this);
    _draft.addListener(_draftContentChanged);
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!_refreshing && !_drafting && !_sending) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _draftGenerationSerial++;
    WidgetsBinding.instance.removeObserver(this);
    _draft.removeListener(_draftContentChanged);
    _instruction.dispose();
    _draft.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final ChatReplySnapshot snap = await widget.gateway.snapshot();
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        if (_selected != null) {
          for (final ChatReplyMessage m in snap.messages) {
            if (m.id == _selected!.id) {
              _selected = m;
              break;
            }
          }
        }
        if (_selected != null &&
            !snap.messages.any((m) => m.id == _selected!.id)) {
          _selected = null;
          _compositionAt = null;
          _notice = '那条通知已处理或撤回，重新选一条；草稿还留在下面，没有发出去。';
        }
        if (snap.error.isNotEmpty) _error = snap.error;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '读取聊天通知失败：$e');
    } finally {
      _refreshing = false;
    }
  }

  void _select(ChatReplyMessage message) {
    if (_selected?.id == message.id) return;
    setState(() {
      _draftGenerationSerial++;
      _selected = message;
      _compositionAt = null;
      _compositionBody = '';
      _draft.clear();
      _error = '';
      _notice = '';
    });
  }

  void _draftContentChanged() {
    _compositionStarted();
    if (mounted) setState(() {});
  }

  Future<void> _chooseEngine(ReplyEngineKind? kind) async {
    if (kind != ReplyEngineKind.online ||
        kind == _engine ||
        _drafting ||
        _sending) {
      return;
    }
    try {
      // Only this explicit button converts local_mnn -> online.
      await widget.onEngineChanged(ReplyEngineKind.online);
      if (mounted) {
        setState(() {
          _engine = ReplyEngineKind.online;
          _error = '';
          _notice = '已明确恢复使用当前在线配置；通知仍要点起草后才会进入请求。';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  // No downloader/native preparation branch exists after MNN removal.

  void _compositionStarted() {
    final ChatReplyMessage? selected = _selected;
    if (selected != null &&
        _compositionAt == null &&
        _draft.text.trim().isNotEmpty) {
      _compositionAt = selected.at;
      _compositionBody = selected.body;
    }
  }

  bool get _stale =>
      _selected != null &&
      _compositionAt != null &&
      (_compositionAt != _selected!.at || _compositionBody != _selected!.body);

  bool _draftIsCurrent(
    ChatReplyMessage target,
    int revision,
    String instruction,
  ) {
    final ChatReplyMessage? selected = _selected;
    return mounted &&
        revision == _draftGenerationSerial &&
        selected?.id == target.id &&
        selected?.at == target.at &&
        selected?.body == target.body &&
        _instruction.text.trim() == instruction;
  }

  Future<void> _draftReply() async {
    final ChatReplyMessage? target = _selected;
    if (target == null || _drafting || _sending) return;
    if (_engine != ReplyEngineKind.online) {
      setState(() => _error = kMnnRemovedMessage);
      return;
    }
    final int revision = ++_draftGenerationSerial;
    final String instruction = _instruction.text.trim();
    setState(() {
      _drafting = true;
      _error = '';
      _notice = '';
    });
    try {
      final String text = cleanReplyDraft(
        await widget.onDraft(target, instruction),
      );
      if (!mounted || text.isEmpty) throw StateError('这轮没有起草出可发送的正文');
      if (!_draftIsCurrent(target, revision, instruction)) {
        if (mounted) {
          setState(() => _notice = '通知或起草要求已经变化，旧结果没有覆盖你当前的草稿。');
        }
        return;
      }
      setState(() {
        _compositionAt = target.at;
        _compositionBody = target.body;
        _draft.text = text;
        _notice = _selected?.at == target.at
            ? '草稿在下方，可以改；最后发送仍由你决定。'
            : '这条对话又有新消息了，先读最新内容，再重新起草。';
      });
    } catch (e) {
      if (_draftIsCurrent(target, revision, instruction)) {
        setState(() => _error = '$e');
      }
    } finally {
      if (mounted) setState(() => _drafting = false);
    }
  }

  Future<void> _confirmSend() async {
    final ChatReplyMessage? target = _selected;
    final String text = _draft.text.trim();
    if (target == null ||
        text.isEmpty ||
        _stale ||
        _drafting ||
        _sending ||
        !target.canReply) {
      return;
    }
    setState(() => _sending = true);
    try {
      final sent = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey<String>('reply-send-dialog'),
          title: Text('发到${target.label}？'),
          content: SingleChildScrollView(child: Text(text)),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('reply-send-cancel'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('再看看'),
            ),
            FilledButton(
              key: const ValueKey<String>('reply-send-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('确认发送'),
            ),
          ],
        ),
      );
      if (sent != true || !mounted) return;
      final String error = await widget.gateway.sendReply(target, text);
      if (!mounted) return;
      setState(() {
        _error = error;
        _notice = error.isEmpty
            ? '已交给${target.appName}的回复接口。实际有没有发出，到聊天里核对。'
            : '';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openThread([ChatReplyMessage? origin]) async {
    final ChatReplyMessage? target = origin ?? _selected;
    if (target == null) return;
    _sending = true;
    final String error = await widget.gateway.openThread(target);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error;
      if (error.isEmpty) _notice = '由聊天软件自己打开；在里面核对或按发送。';
    });
  }

  Future<void> _copyAndOpen() async {
    if (_selected == null || _draft.text.trim().isEmpty || _sending) return;
    final ChatReplyMessage target = _selected!;
    try {
      await Clipboard.setData(ClipboardData(text: _draft.text.trim()));
    } catch (e) {
      if (mounted) setState(() => _error = '草稿复制失败：$e');
      return;
    }
    await _openThread(target);
  }

  Widget _body() {
    final ChatReplySnapshot? snapshot = _snapshot;
    if (snapshot == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!snapshot.granted) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('要由你在系统里开一次「通知使用权」，Moss 才能读到聊天消息里的回复入口。', style: AppType.body),
          const SizedBox(height: AppSpacing.s),
          Text(
            '不读屏幕、不记录按键、不接收其它 App 的通知。'
            '模型只在你选中一条并点「起草」后，才看那一条原文。',
            style: AppType.caption.copyWith(color: AppPalette.text2),
          ),
          const SizedBox(height: AppSpacing.m),
          if (!kIsWeb)
            FilledButton.icon(
              key: const ValueKey<String>('reply-open-settings'),
              onPressed: () async {
                final String error = await widget.gateway
                    .openPermissionSettings();
                if (error.isNotEmpty && mounted) setState(() => _error = error);
              },
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: const Text('去系统开通知使用权'),
            ),
          if (snapshot.error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.m),
              child: Text(
                snapshot.error,
                style: AppType.caption.copyWith(color: AppPalette.danger),
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: [
            Expanded(
              child: Text(
                snapshot.connected
                    ? '只接收微信、QQ、TIM、SOUL 的聊天通知'
                    : '权限开了，系统还没接上服务；可以点刷新',
                key: const ValueKey<String>('reply-status'),
                style: AppType.caption.copyWith(color: AppPalette.text2),
              ),
            ),
            IconButton(
              key: const ValueKey<String>('reply-refresh'),
              onPressed: _refreshing ? null : _load,
              icon: const Icon(Icons.refresh, size: 20),
              tooltip: '刷新通知',
            ),
          ],
        ),
        if (_selected == null && snapshot.messages.isEmpty)
          Card(
            color: AppPalette.surfaceAlt,
            child: const Padding(
              padding: EdgeInsets.all(AppSpacing.m),
              child: Text(
                '还没有可回复的聊天通知。让微信或 SOUL 来一条消息，保留它在通知栏，再回来选。',
                key: ValueKey<String>('reply-empty'),
              ),
            ),
          )
        else
          for (final ChatReplyMessage message in snapshot.messages)
            Card(
              key: ValueKey<String>('reply-message-${message.id}'),
              color: _selected?.id == message.id
                  ? AppPalette.surfaceHi
                  : AppPalette.surfaceAlt,
              child: ListTile(
                selected: _selected?.id == message.id,
                onTap: () => _select(message),
                leading: Icon(
                  message.canReply
                      ? Icons.quickreply_outlined
                      : Icons.open_in_new_outlined,
                  color: AppPalette.primary,
                ),
                title: Text(
                  message.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  message.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        if (_selected != null)
          _editor(_selected!)
        else if (_draft.text.trim().isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('草稿还在，尚未发送；重新选一条通知后再发。'),
                  const SizedBox(height: AppSpacing.s),
                  SelectableText(_draft.text),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _editor(ChatReplyMessage message) {
    return Card(
      color: AppPalette.surfaceAlt,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('回复：${message.label}', style: AppType.body),
            if (_engine == ReplyEngineKind.legacyMnnRemoved) ...[
              const SizedBox(height: AppSpacing.s),
              Text(
                kMnnRemovedMessage,
                key: const ValueKey('reply-mnn-removed'),
              ),
              const SizedBox(height: AppSpacing.s),
              FilledButton.icon(
                key: const ValueKey('reply-use-online-after-mnn'),
                onPressed: _drafting || _sending
                    ? null
                    : () => _chooseEngine(ReplyEngineKind.online),
                icon: const Icon(Icons.cloud_done_outlined, size: 18),
                label: const Text('明确改用当前在线配置'),
              ),
            ] else if (!kIsWeb) ...[
              const SizedBox(height: AppSpacing.s),
              const Text(
                '使用当前在线或轻语 API；只有你点击起草后，所选通知才会进入该请求。',
                key: ValueKey('reply-engine-online'),
              ),
            ],
            const SizedBox(height: AppSpacing.s),
            SelectableText(
              message.body,
              style: AppType.caption.copyWith(color: AppPalette.text2),
            ),
            const SizedBox(height: AppSpacing.m),
            TextField(
              key: const ValueKey<String>('reply-instruction'),
              controller: _instruction,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: '跟 Moss 说想怎么回（可不填）',
                hintText: '例如：告诉他我六点到，语气放松点',
              ),
            ),
            const SizedBox(height: AppSpacing.s),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                key: const ValueKey<String>('reply-draft'),
                onPressed: _drafting || _sending ? null : _draftReply,
                icon: _drafting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      )
                    : const Icon(Icons.edit_note, size: 18),
                label: Text(_drafting ? '正在起草…' : '起草'),
              ),
            ),
            TextField(
              key: const ValueKey<String>('reply-draft-text'),
              controller: _draft,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: '草稿 / 你可以自己改'),
            ),
            if (_stale)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.s),
                child: Text(
                  '这条对话已有新消息。请读最新内容、重新起草后再发。',
                  key: const ValueKey<String>('reply-stale'),
                  style: AppType.caption.copyWith(color: AppPalette.danger),
                ),
              ),
            const SizedBox(height: AppSpacing.m),
            Wrap(
              spacing: AppSpacing.s,
              runSpacing: AppSpacing.s,
              children: [
                if (message.canReply)
                  FilledButton.icon(
                    key: const ValueKey<String>('reply-send'),
                    onPressed:
                        _draft.text.trim().isEmpty ||
                            _stale ||
                            _drafting ||
                            _sending
                        ? null
                        : _confirmSend,
                    icon: const Icon(Icons.send_outlined, size: 17),
                    label: Text(_stale ? '先重新起草' : '发送'),
                  )
                else
                  FilledButton.icon(
                    key: const ValueKey<String>('reply-copy-open'),
                    onPressed: _draft.text.trim().isEmpty || _sending
                        ? null
                        : _copyAndOpen,
                    icon: const Icon(Icons.copy_outlined, size: 17),
                    label: const Text('复制并打开聊天'),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey<String>('reply-open-thread'),
                  onPressed: _sending ? null : _openThread,
                  icon: const Icon(Icons.open_in_new_outlined, size: 17),
                  label: const Text('到聊天里核对'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('手机行动 · 回复聊天'),
        actions: <Widget>[
          if (!kIsWeb)
            IconButton(
              key: const ValueKey<String>('soul-context-open'),
              tooltip: 'SOUL 会话上下文（试用）',
              icon: const Icon(Icons.forum_outlined),
              onPressed: () => unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        SoulContextPage(onSoulDraft: widget.onSoulDraft),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _body(),
              if (_error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.m),
                  child: Text(
                    _error,
                    key: const ValueKey<String>('reply-error'),
                    style: AppType.bodySmall.copyWith(color: AppPalette.danger),
                  ),
                ),
              if (_notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.m),
                  child: Text(
                    _notice,
                    key: const ValueKey<String>('reply-notice'),
                    style: AppType.caption.copyWith(color: AppPalette.primary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
