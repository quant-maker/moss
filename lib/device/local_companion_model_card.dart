import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/tokens.dart';
import 'local_llm_models.dart';

typedef LocalCompanionInspect = Future<LocalLlmInspection> Function();
typedef LocalCompanionPrepare =
    Future<LocalLlmInspection> Function({LocalLlmProgressCallback? onProgress});

/// Only the user's explicit preparation button may download model weights.
class LocalCompanionModelCard extends StatefulWidget {
  const LocalCompanionModelCard({
    super.key,
    this.inspect = LocalLlmModels.inspect,
    this.prepare = LocalLlmModels.ensure,
  });

  final LocalCompanionInspect inspect;
  final LocalCompanionPrepare prepare;

  @override
  State<LocalCompanionModelCard> createState() =>
      _LocalCompanionModelCardState();
}

class _LocalCompanionModelCardState extends State<LocalCompanionModelCard> {
  LocalLlmInspection? _inspection;
  LocalLlmPreparationProgress? _progress;
  bool _busy = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    // An inspection reads existing files only. It is deliberately not "ensure".
    unawaited(_inspect());
  }

  Future<void> _inspect() async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    try {
      final value = await widget.inspect();
      if (mounted)
        setState(() {
          _inspection = value;
          _error = '';
        });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _prepare() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
      _progress = null;
    });
    try {
      final result = await widget.prepare(
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      if (mounted) setState(() => _inspection = result);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
          _progress = null;
        });
    }
  }

  String get _status {
    if (_busy && _progress == null) return '正在检查或补齐模型，只有你点击后才开始。';
    if (_progress != null) {
      final completed = formatLocalLlmMegabytes(_progress!.completedBytes);
      final total = formatLocalLlmMegabytes(_progress!.totalBytes);
      return '正在准备：$completed / $total';
    }
    if (_error.isNotEmpty) return '准备出现问题：$_error';
    final value = _inspection;
    if (value == null) return '尚未读取本机模型状态，不会自动下载。';
    if (!value.supported) return '本机主聊天只支持 Android：${value.supportReason}';
    if (!value.ready) return '还没有完整的 Qwen3 0.6B 文件。请先联网准备，之后才可离线聊天。';
    return '模型文件已经齐备；这只证明文件完整，实际断网回答效果仍要在你的手机上试。';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('settings-local-model-card'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(qwen3_06BMnn.displayName, style: AppType.body),
          const SizedBox(height: 6),
          Text(_status, style: AppType.caption),
          const SizedBox(height: 8),
          if (_progress != null)
            LinearProgressIndicator(
              value: _progress!.fraction > 0 ? _progress!.fraction : null,
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('settings-local-model-prepare'),
            onPressed: _busy ? null : _prepare,
            icon: const Icon(Icons.download_for_offline_outlined, size: 18),
            label: Text(_busy ? '正在准备' : '准备本机模型'),
          ),
        ],
      ),
    );
  }
}
